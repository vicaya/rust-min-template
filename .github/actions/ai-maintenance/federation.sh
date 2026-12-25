#!/usr/bin/env bash
# Short-lived provider credentials from GitHub's OIDC ID tokens (workload
# identity federation), for the pool entries that say how to get one
# ("federation") instead of listing keys. Sourced by run.sh, after lib.sh;
# needs curl and jq.
#
# All of it runs on the runner. What can request ID tokens
# (ACTIONS_ID_TOKEN_REQUEST_*, present in jobs with "id-token: write")
# never enters a container: an attempt gets only its own provider's
# credential, in a file that the runner replaces before it expires.
#
# An adapter names its kind of federation in PROVIDER_FEDERATION:
#
#   anthropic   RFC 7523 JWT bearer grant -> Claude API access token
#   openai      RFC 8693 token exchange   -> OpenAI API access token
#   openrouter  RFC 8693 token exchange   -> OpenRouter access token (at most
#               15 minutes, and no longer than the ID token lives)
#   google      no exchange here: the attempt gets the ID token, made out to
#               one workload identity provider, and Google's client library
#               in the CLI exchanges it (RFC 8693)
#
# Tokens reach curl and jq on standard input, never as arguments.

# ai_fed_settings KIND -> what the kind's settings are, as JSON:
# {required, optional, audience (the ID token's, unless "audience" is set)}.
ai_fed_settings() {
    case "$1" in
        anthropic) echo '{"required": ["federation_rule_id", "organization_id"],
            "optional": ["service_account_id", "workspace_id"], "audience": "https://api.anthropic.com"}' ;;
        openai) echo '{"required": ["identity_provider_id", "service_account_id"],
            "optional": [], "audience": "https://api.openai.com/v1"}' ;;
        openrouter) echo '{"required": ["federation_policy_id"],
            "optional": [], "audience": "https://openrouter.ai"}' ;;
        google) echo '{"required": ["workload_identity_provider", "project"],
            "optional": ["service_account", "location"], "audience": null}' ;;
        *) return 1 ;;
    esac
}

# ai_fed_config KIND FEDERATION_JSON -> the settings, checked, with the
# audience filled in; status 1 and a message (names only, no values) when
# they are not valid.
ai_fed_config() {
    local settings out
    settings=$(ai_fed_settings "$1") || { ai_log "unknown kind of federation '$1'"; return 1; }
    out=$(jq -r --argjson s "$settings" '
        . as $f | ($s.required + $s.optional + ["audience"]) as $known
        | [($s.required - keys)[] | "\"\(.)\" is missing"]
          + [(keys - $known)[] | "unknown setting \"\(gsub("[^A-Za-z0-9_-]"; "?")[:40])\""]
          + [to_entries[] | select(.key as $k | any($known[]; . == $k))
             | select((.value | type) != "string" or (.value | test("^[A-Za-z0-9._:/@-]+$") | not))
             | "\"\(.key)\" must be a non-empty string of letters, digits and ._:/@-"]
          + (if ($f.workload_identity_provider | type) == "string" and
                ($f.workload_identity_provider | test("^projects/[0-9]+/locations/global/workloadIdentityPools/[^/]+/providers/[^/]+$") | not)
             then ["\"workload_identity_provider\" must be projects/<number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>"]
             else [] end)
        | if length > 0 then "bad " + join("; ") else
            $f + {audience: ($f.audience // $s.audience // "https://iam.googleapis.com/\($f.workload_identity_provider)")}
            | "ok \(tojson)" end' <<<"$2") || { ai_log "federation settings must be an object"; return 1; }
    case "$out" in
        "ok "*) printf '%s\n' "${out#ok }" ;;
        *) ai_log "${out#bad }"; return 1 ;;
    esac
}

# ai_fed_request ARG... < body: runs curl, leaving $ai_fed_status and
# $ai_fed_body. Fails, with $ai_fed_error, unless the answer is a 200.
# Redirects are not followed.
ai_fed_request() {
    local out
    ai_fed_status=0 ai_fed_body=''
    if ! out=$(curl -sS --connect-timeout 10 --max-time 30 -w '\n%{http_code}' "$@" 2>/dev/null); then
        ai_fed_error="no answer"
        return 1
    fi
    ai_fed_status=${out##*$'\n'} ai_fed_body=${out%$'\n'*}
    [ "$ai_fed_status" != 200 ] || return 0
    # {"error": {"type", "message"}} or, OAuth, {"error", "error_description"}.
    ai_fed_error="HTTP $ai_fed_status $(jq -r '[(.error | if type == "object" then .type, .message else . end), .error_description]
        | map(strings) | join(": ")' <<<"$ai_fed_body" 2>/dev/null)"
    return 1
}

# ai_fed_exchange KIND CONFIG: exchanges $ai_fed_id_token, leaving the
# credential and its lifetime in $ai_fed_token and $ai_fed_expires.
ai_fed_exchange() {
    local body url type='application/json'
    case "$1" in
        google) # valid as long as the ID token (ai_fed_mint)
            ai_fed_token=$ai_fed_id_token
            return 0
            ;;
        anthropic)
            url=https://api.anthropic.com/v1/oauth/token
            body=$(printf '%s' "$ai_fed_id_token" | jq -Rsc --argjson f "$2" \
                '{grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: .} + ($f | del(.audience))')
            ;;
        openai)
            url=https://auth.openai.com/oauth/token
            body=$(printf '%s' "$ai_fed_id_token" | jq -Rsc --argjson f "$2" \
                '{grant_type: "urn:ietf:params:oauth:grant-type:token-exchange", subject_token: .,
                  subject_token_type: "urn:ietf:params:oauth:token-type:jwt"} + ($f | del(.audience))')
            ;;
        openrouter)
            url=https://openrouter.ai/api/v1/oauth/token type='application/x-www-form-urlencoded'
            body=$(printf '%s' "$ai_fed_id_token" | jq -Rsr --argjson f "$2" \
                '{grant_type: "urn:ietf:params:oauth:grant-type:token-exchange", subject_token: .,
                  subject_token_type: "urn:ietf:params:oauth:token-type:jwt"} + ($f | del(.audience))
                 | to_entries | map("\(.key)=\(.value | @uri)") | join("&")')
            ;;
    esac
    # Not <<<, which adds a line end: in a form, part of the last value.
    ai_fed_request -H "Content-Type: $type" -H 'Accept: application/json' --data-binary @- "$url" < <(printf '%s' "$body") || {
        case "$ai_fed_status" in
            0 | 429 | 5??) ai_fed_error="$1 could not exchange the ID token: $ai_fed_error" ;;
            *) ai_fed_error="$1 refused the ID token: $ai_fed_error" ;;
        esac
        return 1
    }
    ai_fed_token=$(jq -r '.access_token | strings' <<<"$ai_fed_body" 2>/dev/null)
    ai_fed_expires=$(jq -r '.expires_in | numbers | floor' <<<"$ai_fed_body" 2>/dev/null)
    [[ $ai_fed_expires =~ ^[1-9][0-9]*$ ]] || { ai_fed_error="$1 did not say how long its token lasts"; return 1; }
}

# ai_fed_mint KIND CONFIG TOKENS_FILE: a fresh ID token (each may be good
# for one exchange only) and the credential it is exchanged for, in
# $ai_fed_token, valid for $ai_fed_expires seconds. Every token is added to
# TOKENS_FILE, one per line, before it is used anywhere. Tried three times
# when there is no answer, or a 429 or 5xx. $ai_fed_error says why it failed.
ai_fed_mint() {
    local try audience
    audience=$(jq -r '.audience | @uri' <<<"$2") || return 1
    for try in 1 2 3; do
        [ "$try" -eq 1 ] || sleep $((try * 2))
        ai_fed_token='' ai_fed_id_token='' ai_fed_expires='' ai_fed_error=''
        # shellcheck disable=SC2154 # set by run.sh
        if ai_fed_request -K - <<<"header = \"Authorization: Bearer $ai_fed_request_token\"
url = \"$ai_fed_request_url&audience=$audience\""; then
            ai_fed_id_token=$(jq -r '.value | strings' <<<"$ai_fed_body" 2>/dev/null)
            [[ $ai_fed_id_token =~ ^[A-Za-z0-9._-]+$ ]] || { ai_fed_error="GitHub sent no ID token"; return 1; }
            printf '%s\n' "$ai_fed_id_token" >>"$3" || return 1
            ai_fed_expires=$(printf '%s' "$ai_fed_id_token" | jq -Rrs 'split(".")[1] | gsub("-"; "+") | gsub("_"; "/")
                | @base64d | fromjson | (.exp - .iat) | select(. > 0) | floor' 2>/dev/null)
            [ -n "$ai_fed_expires" ] || ai_fed_expires=300
            if ai_fed_exchange "$1" "$2"; then
                # One line of printable characters: anything else is not a token.
                [[ $ai_fed_token =~ ^[^[:space:][:cntrl:]]{8,}$ ]] || { ai_fed_error="$1 sent no usable token"; return 1; }
                printf '%s\n' "$ai_fed_token" >>"$3" || return 1
                return 0
            fi
        else
            ai_fed_error="GitHub issued no ID token: $ai_fed_error"
        fi
        # An error is shown: never with a token a provider may quote.
        [ -z "$ai_fed_id_token" ] || ai_fed_error=${ai_fed_error//"$ai_fed_id_token"/***}
        ai_fed_error=$(ai_printable "$ai_fed_error")
        case "$ai_fed_status" in 0 | 429 | 5??) ;; *) return 1 ;; esac
    done
    return 1
}

# ai_fed_refresh_after EXPIRES -> how long to use a credential before
# replacing it: half its life, so that a failed refresh has time for more.
ai_fed_refresh_after() {
    local s=$(($1 / 2)) min=${AI_FEDERATION_MIN_REFRESH:-20}
    [ "$s" -le 1500 ] || s=1500
    [ "$s" -ge "$min" ] || s=$min
    echo "$s"
}

# ai_duration_seconds DURATION -> a timeout(1) duration in whole seconds.
ai_duration_seconds() {
    awk -v d="$1" 'BEGIN { u = substr(d, length(d)); n = d + 0
        print int(n * (u == "d" ? 86400 : u == "h" ? 3600 : u == "m" ? 60 : 1)) }'
}

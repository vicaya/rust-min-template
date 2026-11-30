#!/usr/bin/env bash
# Verifies the AI maintenance action and workflows in this repository:
# 1. .github/actions/ai-maintenance/ and template/.github/actions/ai-maintenance/
#    match file for file (contents and executable bit).
# 2. The action's offline self-test passes with 0 failures.
# 3. Both .github/workflows/ai-maintenance.yml and
#    template/.github/workflows/ai-maintenance.yml satisfy the workflow
#    isolation invariants (minimal permissions, key pool only in the
#    read-only agent job with no cache, write jobs without keys or agent,
#    persist-credentials: false on every checkout, action scripts loaded
#    from the workflow's own commit, no ${{ }} interpolated into run:).
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"

failures=0
passes=0
ok() { passes=$((passes + 1)); printf 'ok   %s\n' "$1"; }
fail() { failures=$((failures + 1)); printf 'FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '     %s\n' "$2"; }

# --- 1. Root and template action trees match ---------------------------------
check_action_sync() {
    local root_list tpl_list rel
    root_list=$(cd .github/actions/ai-maintenance && find . -type f | sort)
    tpl_list=$(cd template/.github/actions/ai-maintenance && find . -type f | sort)
    if [ "$root_list" != "$tpl_list" ]; then
        fail "sync: action file lists match" "root and template/.github/actions/ai-maintenance/ differ"
        return
    fi
    while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        local a=".github/actions/ai-maintenance/${rel#./}"
        local b="template/.github/actions/ai-maintenance/${rel#./}"
        if ! cmp -s "$a" "$b"; then
            fail "sync: $rel contents match" "$a != $b"
            return
        fi
        if { [ -x "$a" ] && [ ! -x "$b" ]; } || { [ ! -x "$a" ] && [ -x "$b" ]; }; then
            fail "sync: $rel executable bit matches" "$a vs $b"
            return
        fi
    done <<<"$root_list"
    ok "sync: .github/actions/ai-maintenance/ and template/ match"
}

# --- 2. Workflow isolation checks --------------------------------------------
# job_body FILE JOB_NAME -> prints the job's YAML block under jobs:.
job_body() {
    awk -v target="$2" '
        /^jobs:[[:space:]]*$/ { in_jobs = 1; next }
        in_jobs && /^[^[:space:]]/ { exit }
        in_jobs && $0 == "  " target ":" { found = 1; print; next }
        found && /^  [^[:space:]#][^:]*:[[:space:]]*$/ { exit }
        found { print }
    ' "$1"
}

check_workflow() {
    local wf=$1 kind=$2
    local jobs=(watch maintain publish follow-up)
    local name body

    if grep -qx 'permissions: {}' "$wf"; then
        ok "$wf: top-level permissions are empty"
    else
        fail "$wf: top-level permissions are empty"
    fi

    local all_perms=true
    for name in "${jobs[@]}"; do
        body=$(job_body "$wf" "$name")
        if [ -z "$body" ] || ! grep -qx '    permissions:' <<<"$body"; then
            fail "$wf: job $name declares permissions"
            all_perms=false
        fi
    done
    [ "$all_perms" != true ] || ok "$wf: every job declares its permissions"

    local watch follow
    watch=$(job_body "$wf" watch)
    follow=$(job_body "$wf" follow-up)
    # shellcheck disable=SC2016 # literal GitHub Actions expression
    if grep -qx '      actions: read' <<<"$watch" &&
        grep -qF 'run-id: ${{ inputs.state-run }}' <<<"$watch" &&
        grep -qF 'state-run=' <<<"$follow" &&
        ! grep -qF 'outputs.until' "$wf"; then
        ok "$wf: review state travels as an artifact named by its run"
    else
        fail "$wf: review state travels as an artifact named by its run"
    fi

    # shellcheck disable=SC2016 # literal GitHub Actions expression
    if grep -qF 'trusted-users: ${{ vars.AI_MAINTENANCE_TRUSTED_USERS }}' <<<"$watch" &&
        grep -qF "trusted-roles: \${{ vars.AI_MAINTENANCE_TRUSTED_ROLES || 'admin,maintain' }}" <<<"$watch" &&
        ! grep -qF 'trusted-associations' "$wf"; then
        ok "$wf: watch configures explicit trusted-users/trusted-roles without author_association"
    else
        fail "$wf: watch configures explicit trusted-users/trusted-roles without author_association"
    fi

    local maintain pool_count
    maintain=$(job_body "$wf" maintain)
    pool_count=$(grep -cF 'secrets.AI_KEY_POOL' "$wf" || true)
    if [ "$pool_count" -eq 1 ] &&
        grep -qF 'secrets.AI_KEY_POOL' <<<"$maintain" &&
        ! grep -qF ': write' <<<"$maintain" &&
        ! grep -qF 'AI_MAINTENANCE_TOKEN' <<<"$maintain" &&
        ! grep -qE 'rust-cache|actions/cache|cache:' <<<"$maintain" &&
        grep -qF 'container-setup: |' <<<"$maintain"; then
        ok "$wf: only maintain sees AI_KEY_POOL, has no write permission or cache, and uses container-setup"
    else
        fail "$wf: only maintain sees AI_KEY_POOL, has no write permission or cache, and uses container-setup"
    fi

    if grep -qF "(github.event_name != 'schedule' || vars.AI_MAINTENANCE_SCHEDULE == 'true')" <<<"$maintain"; then
        ok "$wf: scheduled runs are opt-in via AI_MAINTENANCE_SCHEDULE"
    else
        fail "$wf: scheduled runs are opt-in via AI_MAINTENANCE_SCHEDULE"
    fi

    local setup
    setup=$(awk '/container-setup: \|/{f=1} f' <<<"$maintain")
    if grep -qF 'rustup' <<<"$setup" &&
        grep -qF 'cargo-llvm-cov' <<<"$setup" &&
        { [ "$kind" != root ] || grep -qF 'cargo-generate' <<<"$setup"; }; then
        ok "$wf: container-setup installs required repository tools"
    else
        fail "$wf: container-setup installs required repository tools"
    fi

    local write_clean=true
    for name in publish follow-up; do
        body=$(job_body "$wf" "$name")
        if grep -qF 'AI_KEY_POOL' <<<"$body" ||
            grep -qF 'AI_MAINTENANCE_PROMPT' <<<"$body" ||
            grep -qxE '[[:space:]]*uses: \./_ai-maintenance/\.github/actions/ai-maintenance' <<<"$body"; then
            fail "$wf: $name never sees keys or runs the agent"
            write_clean=false
        fi
    done
    [ "$write_clean" != true ] || ok "$wf: write jobs never see keys or run the agent"

    if [ "$kind" = root ]; then
        local publish_body extra_val
        publish_body=$(job_body "$wf" publish)
        extra_val=$(sed -n 's/^  EXTRA_PROTECTED_PATHS:[[:space:]]*//p' "$wf" | head -n 1)
        # shellcheck disable=SC2016 # literal GitHub Actions expression
        if grep -qF 'template/.github/workflows/' <<<"$extra_val" &&
            grep -qF 'extra-protected-paths: ${{ env.EXTRA_PROTECTED_PATHS }}' <<<"$maintain" &&
            grep -qF 'extra-protected-paths: ${{ env.EXTRA_PROTECTED_PATHS }}' <<<"$publish_body" &&
            bash -c '. "$1"; AI_EXTRA_PROTECTED_PATHS=$2; ai_protected_path ".github/workflows/ci.yml" && ai_protected_path "template/.github/workflows/ci.yml"' \
                _ .github/actions/ai-maintenance/lib.sh "$extra_val"; then
            ok "$wf: protects template/.github/workflows/ in maintain and publish"
        else
            fail "$wf: protects template/.github/workflows/ in maintain and publish"
        fi
    fi

    local checkout_ok=true
    for name in "${jobs[@]}"; do
        body=$(job_body "$wf" "$name")
        local checkouts persists
        checkouts=$(grep -cF 'uses: actions/checkout@' <<<"$body" || true)
        persists=$(grep -cF 'persist-credentials: false' <<<"$body" || true)
        if [ "$checkouts" -ne "$persists" ]; then
            fail "$wf: every checkout in $name uses persist-credentials: false" "checkouts=$checkouts persists=$persists"
            checkout_ok=false
        fi
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            if [[ "$line" != *'uses: ./_ai-maintenance/'* ]]; then
                fail "$wf: local action in $name comes from _ai-maintenance" "$line"
                checkout_ok=false
            fi
        done < <(grep -E '^[[:space:]]*uses: \./' <<<"$body" || true)
    done
    if [ "$checkout_ok" = true ] && grep -qF 'ACTION_DIR: _ai-maintenance' "$wf"; then
        ok "$wf: no checkout keeps credentials and local actions come from the workflow commit"
    elif [ "$checkout_ok" = true ]; then
        fail "$wf: ACTION_DIR is set to _ai-maintenance"
    fi

    # No ${{ }} interpolated directly into any run: script.
    local bad_interp
    bad_interp=$(awk '
        {
            match($0, /^ */)
            indent = RLENGTH
            trimmed = substr($0, indent + 1)
            if (in_run && trimmed != "" && indent <= run_indent) {
                in_run = 0
            }
            if (trimmed ~ /^run:/) {
                in_run = 1
                run_indent = indent
                scripts++
            }
            if (in_run && index($0, "${{") > 0) {
                print NR ": " $0
            }
        }
        END {
            if (scripts == 0) print "NO_SCRIPTS"
        }
    ' "$wf")
    if [ -z "$bad_interp" ]; then
        ok "$wf: no \${{ }} interpolated into run: scripts"
    else
        fail "$wf: no \${{ }} interpolated into run: scripts" "$bad_interp"
    fi
}

# --- 2b. No deprecated Node 20 GitHub Actions --------------------------------
check_node24_actions() {
    local files=(
        .github/workflows/ai-maintenance.yml
        template/.github/workflows/ai-maintenance.yml
        .github/actions/ai-maintenance/action.yml
        .github/actions/ai-maintenance/publish/action.yml
        .github/actions/ai-maintenance/watch/action.yml
    )
    local stale
    stale=$(grep -nE 'uses:[[:space:]]+actions/(checkout|setup-node|upload-artifact|download-artifact)@v[0-6]([^0-9]|$)' "${files[@]}" || true)
    if [ -z "$stale" ]; then
        ok "node24: no workflow or action uses Node 20 actions/* majors"
    else
        fail "node24: no workflow or action uses Node 20 actions/* majors" "$stale"
    fi

    # actions/setup-node@v7 defaults package-manager-cache to true; the agent
    # job must neither restore nor save any cache.
    if grep -qE 'uses:[[:space:]]+actions/setup-node@v7' .github/actions/ai-maintenance/action.yml &&
        grep -qE 'package-manager-cache:[[:space:]]*false' .github/actions/ai-maintenance/action.yml; then
        ok "node24: setup-node@v7 disables package-manager-cache in action.yml"
    else
        fail "node24: setup-node@v7 disables package-manager-cache in action.yml"
    fi
}

check_action_sync
check_workflow .github/workflows/ai-maintenance.yml root
check_workflow template/.github/workflows/ai-maintenance.yml template
check_node24_actions

# --- 3. Action offline self-test ---------------------------------------------
selftest_out=$(mktemp)
trap 'rm -f "$selftest_out"' EXIT
if bash .github/actions/ai-maintenance/test/selftest.sh >"$selftest_out" 2>&1 &&
    grep -qF ' passed, 0 failed' "$selftest_out"; then
    summary_line=$(grep -F ' passed, 0 failed' "$selftest_out" | tail -n 1)
    ok "selftest: offline action self-test ($summary_line)"
else
    fail "selftest: offline action self-test"
    tail -n 60 "$selftest_out" | sed 's/^/     | /'
fi

echo
echo "$passes passed, $failures failed"
[ "$failures" -eq 0 ]

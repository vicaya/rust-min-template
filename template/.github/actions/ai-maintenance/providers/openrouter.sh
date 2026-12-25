# shellcheck shell=bash
# Provider "openrouter": Pi coding agent (see gpt.sh, whose options and
# version it shares) with an OpenRouter API key or, with "federation"
# (../federation.sh), a short-lived access token. "model" is an OpenRouter
# model ID with its vendor prefix, optionally with an effort:
# "anthropic/claude-sonnet-5 high".

# shellcheck source=.github/actions/ai-maintenance/providers/gpt.sh
. "$(dirname "${BASH_SOURCE[0]}")/gpt.sh"
# shellcheck disable=SC2034 # read by gpt.sh
PI_PROVIDER=openrouter
# shellcheck disable=SC2034 # read by run.sh
PROVIDER_FEDERATION=openrouter
# shellcheck disable=SC2034 # read by run.sh
PROVIDER_EXHAUSTED_REGEX='insufficient credits|key limit exceeded|(^|[^0-9])402([^0-9]|$)'

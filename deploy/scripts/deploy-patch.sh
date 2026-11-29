#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

usage() {
  cat <<'EOF'
Usage: deploy/scripts/deploy-patch.sh [--dir <path>] [--env <file>] [--force] [--dry-run]

Write <dir>/cordis.patch.yml from deploy/templates/cordis.patch.yml. Values come
from the env file (default deploy/env): LLM_PROVIDER_BASE_URL, MODEL_ID,
MODEL_NAME, CONTEXT_WINDOW, MAX_TOKENS. Normally called by
deploy/scripts/deploy-init.sh.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir)
      [ "$#" -ge 2 ] || die "--dir requires a value"
      DEPLOY_DIR="$2"
      shift 2
      ;;
    --dir=*)
      DEPLOY_DIR="${1#*=}"
      shift
      ;;
    --env)
      [ "$#" -ge 2 ] || die "--env requires a value"
      ENV_FILE="$2"
      shift 2
      ;;
    --env=*)
      ENV_FILE="${1#*=}"
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1 (see --help)"
      ;;
  esac
done

load_env

require_value LLM_PROVIDER_BASE_URL "set LLM_PROVIDER_BASE_URL in ${ENV_FILE}"
require_value MODEL_ID "set MODEL_ID in ${ENV_FILE}"

LLM_PROVIDER_BASE_URL="${LLM_PROVIDER_BASE_URL%/}"
case "${LLM_PROVIDER_BASE_URL}" in
  http://*|https://*) ;;
  *) die "LLM_PROVIDER_BASE_URL must start with http:// or https://, got '${LLM_PROVIDER_BASE_URL}'" ;;
esac
case "${LLM_PROVIDER_BASE_URL}" in
  *[[:space:]]*|*\'*|*\"*|*'#'*|*'?'*)
    die "LLM_PROVIDER_BASE_URL must not contain spaces, quotes, '#' or '?'"
    ;;
esac

MODEL_NAME="${MODEL_NAME:-${MODEL_ID}}"
CONTEXT_WINDOW="${CONTEXT_WINDOW:-128000}"
MAX_TOKENS="${MAX_TOKENS:-8192}"

check_plain "${MODEL_ID}" "MODEL_ID"
check_plain "${MODEL_NAME}" "MODEL_NAME"
case "${CONTEXT_WINDOW}" in
  ""|*[!0-9]*) die "CONTEXT_WINDOW must be a positive integer, got '${CONTEXT_WINDOW}'" ;;
esac
case "${MAX_TOKENS}" in
  ""|*[!0-9]*) die "MAX_TOKENS must be a positive integer, got '${MAX_TOKENS}'" ;;
esac
if [ "${CONTEXT_WINDOW}" -le 0 ] || [ "${MAX_TOKENS}" -le 0 ]; then
  die "CONTEXT_WINDOW and MAX_TOKENS must be positive integers"
fi
if [ "${MAX_TOKENS}" -ge "${CONTEXT_WINDOW}" ]; then
  die "MAX_TOKENS must be less than CONTEXT_WINDOW"
fi

content="$(render cordis.patch.yml)"
content="${content//\{\{LLM_PROVIDER_BASE_URL\}\}/${LLM_PROVIDER_BASE_URL}}"
content="${content//\{\{MODEL_ID\}\}/${MODEL_ID}}"
content="${content//\{\{MODEL_NAME\}\}/${MODEL_NAME}}"
content="${content//\{\{CONTEXT_WINDOW\}\}/${CONTEXT_WINDOW}}"
content="${content//\{\{MAX_TOKENS\}\}/${MAX_TOKENS}}"

write_file "${DEPLOY_DIR}/cordis.patch.yml" "${content}"

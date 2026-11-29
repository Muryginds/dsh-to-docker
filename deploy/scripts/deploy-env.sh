#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

usage() {
  cat <<'EOF'
Usage: deploy/scripts/deploy-env.sh [--dir <path>] [--env <file>] [--force] [--dry-run]

Write <dir>/.env from deploy/templates/docker.env.example. Values come from the
env file (default deploy/env): LLM_PROVIDER_API_KEY, LLM_PROVIDER_BASE_URL,
DSH_IMAGE, DSH_TAG, DSH_HOST_PORT, DSH_WORKSPACE, DSH_PERMISSION_MODE. Normally
called by deploy/scripts/deploy-init.sh.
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

require_value LLM_PROVIDER_API_KEY "set LLM_PROVIDER_API_KEY in ${ENV_FILE}"
require_value LLM_PROVIDER_BASE_URL "set LLM_PROVIDER_BASE_URL in ${ENV_FILE}"
require_value DSH_WORKSPACE "set DSH_WORKSPACE in ${ENV_FILE}"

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

DSH_IMAGE="${DSH_IMAGE:-muryginds/dsh}"
DSH_TAG="${DSH_TAG:-latest}"
DSH_HOST_PORT="${DSH_HOST_PORT:-3080}"
DSH_PERMISSION_MODE="${DSH_PERMISSION_MODE:-}"

case "${DSH_IMAGE}" in
  */*) ;;
  *) die "DSH_IMAGE must look like namespace/name, got '${DSH_IMAGE}'" ;;
esac
case "${DSH_IMAGE}" in
  *[!a-z0-9._/-]*|*:*|*@*)
    die "DSH_IMAGE must be lowercase namespace/name without a tag or digest"
    ;;
esac
case "${DSH_TAG}" in
  ""|*[!A-Za-z0-9._-]*) die "DSH_TAG must be a Docker tag, got '${DSH_TAG}'" ;;
esac
case "${DSH_HOST_PORT}" in
  ""|*[!0-9]*) die "DSH_HOST_PORT must be a port number, got '${DSH_HOST_PORT}'" ;;
esac
if [ "${DSH_HOST_PORT}" -lt 1 ] || [ "${DSH_HOST_PORT}" -gt 65535 ]; then
  die "DSH_HOST_PORT must be between 1 and 65535"
fi

content="$(render docker.env.example)"
content="${content//\{\{LLM_PROVIDER_API_KEY\}\}/$(sq "${LLM_PROVIDER_API_KEY}")}"
content="${content//\{\{LLM_PROVIDER_BASE_URL\}\}/$(sq "${LLM_PROVIDER_BASE_URL}")}"
content="${content//\{\{DSH_IMAGE\}\}/$(sq "${DSH_IMAGE}")}"
content="${content//\{\{DSH_TAG\}\}/$(sq "${DSH_TAG}")}"
content="${content//\{\{DSH_HOST_PORT\}\}/${DSH_HOST_PORT}}"
content="${content//\{\{DSH_WORKSPACE\}\}/$(sq "${DSH_WORKSPACE}")}"

perm_line="DSH_PERMISSION_MODE={{DSH_PERMISSION_MODE}}"
if [ -n "${DSH_PERMISSION_MODE}" ]; then
  content="${content//"${perm_line}"/DSH_PERMISSION_MODE=$(sq "${DSH_PERMISSION_MODE}")}"
else
  content="${content//"${perm_line}"/#DSH_PERMISSION_MODE=}"
fi

write_file "${DEPLOY_DIR}/.env" "${content}" 600

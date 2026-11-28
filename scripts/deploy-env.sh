#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

usage() {
  cat <<'EOF'
Usage: scripts/deploy-env.sh [--dir <path>] [--force] [--dry-run]

Write <dir>/.env from templates/deploy.env.example. Values come from the
environment: ORG_PROXY_API_KEY, ORG_PROXY_BASE_URL, DSH_IMAGE, DSH_TAG,
DSH_HOST_PORT, DSH_WORKSPACE. Normally called by scripts/deploy-init.sh.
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

require_value ORG_PROXY_API_KEY "set ORG_PROXY_API_KEY or run scripts/deploy-init.sh"
require_value ORG_PROXY_BASE_URL "set ORG_PROXY_BASE_URL or run scripts/deploy-init.sh"
require_value DSH_WORKSPACE "set DSH_WORKSPACE or run scripts/deploy-init.sh"

ORG_PROXY_BASE_URL="${ORG_PROXY_BASE_URL%/}"
case "${ORG_PROXY_BASE_URL}" in
  http://*|https://*) ;;
  *) die "ORG_PROXY_BASE_URL must start with http:// or https://, got '${ORG_PROXY_BASE_URL}'" ;;
esac
case "${ORG_PROXY_BASE_URL}" in
  *[[:space:]]*|*\'*|*\"*|*'#'*|*'?'*)
    die "ORG_PROXY_BASE_URL must not contain spaces, quotes, '#' or '?'"
    ;;
esac

DSH_IMAGE="${DSH_IMAGE:-muryginds/dsh}"
DSH_TAG="${DSH_TAG:-latest}"
DSH_HOST_PORT="${DSH_HOST_PORT:-3080}"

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

content="$(render deploy.env.example)"
content="${content//\{\{ORG_PROXY_API_KEY\}\}/$(sq "${ORG_PROXY_API_KEY}")}"
content="${content//\{\{ORG_PROXY_BASE_URL\}\}/$(sq "${ORG_PROXY_BASE_URL}")}"
content="${content//\{\{DSH_IMAGE\}\}/$(sq "${DSH_IMAGE}")}"
content="${content//\{\{DSH_TAG\}\}/$(sq "${DSH_TAG}")}"
content="${content//\{\{DSH_HOST_PORT\}\}/${DSH_HOST_PORT}}"
content="${content//\{\{DSH_WORKSPACE\}\}/$(sq "${DSH_WORKSPACE}")}"

write_file "${DEPLOY_DIR}/.env" "${content}" 600

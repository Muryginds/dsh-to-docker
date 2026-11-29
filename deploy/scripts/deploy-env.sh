#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

usage() {
  cat <<'HELP'
Usage: deploy/scripts/deploy-env.sh [--dir <path>] [--env <file>] [--force] [--dry-run]

Write <dir>/.env from deploy/templates/docker.env.example. Values come from the
env file (default deploy/env). See deploy/env.example for the supported inputs.
Normally called by deploy/scripts/deploy-init.sh.
HELP
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir)
      [ "$#" -ge 2 ] || die "--dir requires a value"
      DEPLOY_DIR="$2"
      shift 2
      ;;
    --dir=*) DEPLOY_DIR="${1#*=}"; shift ;;
    --env)
      [ "$#" -ge 2 ] || die "--env requires a value"
      ENV_FILE="$2"
      shift 2
      ;;
    --env=*) ENV_FILE="${1#*=}"; shift ;;
    --force) FORCE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

load_env
for var in LLM_PROVIDER_API_KEY LLM_PROVIDER_BASE_URL MODEL_ID DSH_WORKSPACE; do
  require_value "${var}" "set ${var} in ${ENV_FILE}"
done

LLM_PROVIDER_BASE_URL="$(normalize_provider_url "${LLM_PROVIDER_BASE_URL}")"
DSH_IMAGE="${DSH_IMAGE:-muryginds/dsh}"
DSH_TAG="${DSH_TAG:-0.2.2-rc.5-r2}"
DSH_HOST_PORT="${DSH_HOST_PORT:-3080}"
DSH_PERMISSION_MODE="${DSH_PERMISSION_MODE:-}"
DSH_REQUIRE_SANDBOX="${DSH_REQUIRE_SANDBOX:-}"
DSH_PUBLIC_URL="${DSH_PUBLIC_URL:-http://localhost:${DSH_HOST_PORT}/}"
DSH_TRUSTED_HOSTS="${DSH_TRUSTED_HOSTS:-}"

validate_image
validate_port DSH_HOST_PORT "${DSH_HOST_PORT}"
validate_permission_mode "${DSH_PERMISSION_MODE}"
validate_require_sandbox "${DSH_REQUIRE_SANDBOX}"
validate_public_url "${DSH_PUBLIC_URL}"
validate_trusted_hosts "${DSH_TRUSTED_HOSTS}"
case "${DSH_WORKSPACE}" in
  /*) ;;
  *) die "DSH_WORKSPACE must be an absolute host path, got '${DSH_WORKSPACE}'" ;;
esac
case "${DSH_TAG}" in
  latest|next|alpha) warn "DSH_TAG=${DSH_TAG} is a moving alias; prefer an immutable <version>-r<N> tag" ;;
esac

content="$(render docker.env.example)"
content="${content//\{\{LLM_PROVIDER_API_KEY\}\}/$(sq "${LLM_PROVIDER_API_KEY}")}"
content="${content//\{\{LLM_PROVIDER_BASE_URL\}\}/$(sq "${LLM_PROVIDER_BASE_URL}")}"
content="${content//\{\{DSH_IMAGE\}\}/$(sq "${DSH_IMAGE}")}"
content="${content//\{\{DSH_TAG\}\}/$(sq "${DSH_TAG}")}"
content="${content//\{\{DSH_HOST_PORT\}\}/${DSH_HOST_PORT}}"
content="${content//\{\{DSH_WORKSPACE\}\}/$(sq "${DSH_WORKSPACE}")}"
content="${content//\{\{DSH_PUBLIC_URL\}\}/$(sq "${DSH_PUBLIC_URL}")}"

perm_line="DSH_PERMISSION_MODE={{DSH_PERMISSION_MODE}}"
if [ -n "${DSH_PERMISSION_MODE}" ]; then
  content="${content//"${perm_line}"/DSH_PERMISSION_MODE=$(sq "${DSH_PERMISSION_MODE}")}"
else
  content="${content//"${perm_line}"/#DSH_PERMISSION_MODE=}"
fi
require_line="#DSH_REQUIRE_SANDBOX={{DSH_REQUIRE_SANDBOX}}"
if [ -n "${DSH_REQUIRE_SANDBOX}" ]; then
  content="${content//"${require_line}"/DSH_REQUIRE_SANDBOX=${DSH_REQUIRE_SANDBOX}}"
else
  content="${content//"${require_line}"/#DSH_REQUIRE_SANDBOX=}"
fi
hosts_line="#DSH_TRUSTED_HOSTS={{DSH_TRUSTED_HOSTS}}"
if [ -n "${DSH_TRUSTED_HOSTS}" ]; then
  content="${content//"${hosts_line}"/DSH_TRUSTED_HOSTS=$(sq "${DSH_TRUSTED_HOSTS}")}"
else
  content="${content//"${hosts_line}"/#DSH_TRUSTED_HOSTS=}"
fi

write_file "${DEPLOY_DIR}/.env" "${content}" 600

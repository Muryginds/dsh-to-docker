#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

PULL=0
PROXY=0
WAIT_TIMEOUT=120

usage() {
  cat <<'HELP'
Usage: deploy/scripts/deploy-up.sh [--dir <path>] [--proxy] [--pull] [--dry-run]

Validate a generated deployment and start it with docker compose up --detach
--wait. Run deploy/scripts/deploy-init.sh first. --proxy adds the optional Caddy
example and requires Caddyfile plus proxy.env in the deployment directory.

Options:
  --dir <path>       default: local/deploy
  --proxy            enable the TLS + Basic Auth reverse proxy example
  --pull             pull images before starting
  --wait-timeout <s> health wait in seconds; default: 120
  --dry-run          print compose commands without running them
  -h, --help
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
    --wait-timeout)
      [ "$#" -ge 2 ] || die "--wait-timeout requires a value"
      WAIT_TIMEOUT="$2"
      shift 2
      ;;
    --wait-timeout=*) WAIT_TIMEOUT="${1#*=}"; shift ;;
    --proxy) PROXY=1; shift ;;
    --pull) PULL=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

case "${WAIT_TIMEOUT}" in
  ""|*[!0-9]*) die "--wait-timeout must be a positive integer" ;;
esac
[ "${WAIT_TIMEOUT}" -gt 0 ] || die "--wait-timeout must be a positive integer"

for file in "${DEPLOY_DIR}/.env" "${DEPLOY_DIR}/docker-compose.yml" "${DEPLOY_DIR}/cordis.patch.yml"; do
  [ -f "${file}" ] || die "missing ${file}; run deploy/scripts/deploy-init.sh first"
done

. "${DEPLOY_DIR}/.env"
DSH_IMAGE="${DSH_IMAGE:-}"
DSH_TAG="${DSH_TAG:-}"
require_value LLM_PROVIDER_API_KEY "regenerate ${DEPLOY_DIR}/.env with deploy-init.sh"
require_value LLM_PROVIDER_BASE_URL "regenerate ${DEPLOY_DIR}/.env with deploy-init.sh"
require_value DSH_IMAGE "regenerate ${DEPLOY_DIR}/.env with deploy-init.sh"
require_value DSH_TAG "regenerate ${DEPLOY_DIR}/.env with deploy-init.sh"
require_value DSH_WORKSPACE "regenerate ${DEPLOY_DIR}/.env with deploy-init.sh"
validate_image
validate_permission_mode "${DSH_PERMISSION_MODE:-}"
validate_require_sandbox "${DSH_REQUIRE_SANDBOX:-}"
validate_port DSH_HOST_PORT "${DSH_HOST_PORT:-3080}"
if [ -n "${DSH_PUBLIC_URL:-}" ]; then
  validate_public_url "${DSH_PUBLIC_URL}"
fi
validate_trusted_hosts "${DSH_TRUSTED_HOSTS:-}"
case "${DSH_WORKSPACE}" in
  /*) ;;
  *) die "DSH_WORKSPACE must be an absolute host path, got '${DSH_WORKSPACE}'" ;;
esac
[ -d "${DSH_WORKSPACE}" ] || die "workspace not found: ${DSH_WORKSPACE}; create it before starting"
case "${DSH_TAG}" in
  latest|next|alpha) warn "DSH_TAG=${DSH_TAG} is a moving alias; prefer an immutable <version>-r<N> tag" ;;
esac

COMPOSE_ARGS=(--project-directory "${DEPLOY_DIR}" -f "${DEPLOY_DIR}/docker-compose.yml")
if [ "${PROXY}" = "1" ]; then
  for file in "${DEPLOY_DIR}/Caddyfile" "${DEPLOY_DIR}/proxy.env"; do
    [ -f "${file}" ] || die "missing ${file}; copy the files from deploy/examples first"
  done
  . "${DEPLOY_DIR}/proxy.env"
  require_value DSH_PUBLIC_DOMAIN "set it in ${DEPLOY_DIR}/proxy.env"
  require_value DSH_PROXY_AUTH_USER "set it in ${DEPLOY_DIR}/proxy.env"
  require_value DSH_PROXY_AUTH_HASH "set it in ${DEPLOY_DIR}/proxy.env"
  case "${DSH_PUBLIC_DOMAIN}" in
    *://*|*/*|*[[:space:]]*) die "DSH_PUBLIC_DOMAIN must be a host name without scheme, path or spaces" ;;
  esac
  COMPOSE_ARGS+=(-f "${SCENARIO_DIR}/examples/docker-compose.proxy.yml")
  if [ "${DSH_TLS_ISSUER:-internal}" = "internal" ]; then
    warn "Caddy will use its local CA; install/trust its root certificate before opening the UI"
  fi
fi

run_compose() {
  if [ "${DRY_RUN}" = "1" ]; then
    printf '  docker compose'
    printf ' %q' "${COMPOSE_ARGS[@]}" "$@"
    printf '\n'
    return 0
  fi
  docker compose "${COMPOSE_ARGS[@]}" "$@"
}

if [ "${DRY_RUN}" != "1" ]; then
  command -v docker >/dev/null 2>&1 || die "docker is not installed or not in PATH"
  docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is required (docker compose version)"
fi

info "validating compose configuration: ${DEPLOY_DIR}"
run_compose config --quiet
if [ "${PULL}" = "1" ]; then
  info "pulling images"
  run_compose pull
fi
info "starting services and waiting for health checks"
run_compose up --detach --wait --wait-timeout "${WAIT_TIMEOUT}"
if [ "${DRY_RUN}" != "1" ]; then
  info "started: ${DEPLOY_DIR}"
  info "logs:  cd ${DEPLOY_DIR} && docker compose logs -f dsh"
  info "open the token URL from the logs; do not share it"
fi

#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:-}"
if [ -z "${IMAGE}" ]; then
  printf 'usage: tests/deploy-smoke.sh <image>\n' >&2
  exit 1
fi
case "${IMAGE}" in
  *:*) ;;
  *) printf 'image must include a tag: %s\n' "${IMAGE}" >&2; exit 1 ;;
esac
command -v docker >/dev/null 2>&1 || { printf 'docker is required\n' >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { printf 'docker compose v2 is required\n' >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { printf 'curl is required\n' >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { printf 'python3 is required to choose a free loopback port\n' >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/dsh-deploy-smoke.XXXXXX")"
DEPLOY_DIR="${TMP}/deploy"
JAR="$(mktemp "${TMPDIR:-/tmp}/dsh-deploy-cookies.XXXXXX")"
PROJECT_NAME="dsh-deploy-smoke-$$"
COMPOSE_ARGS=(--project-name "${PROJECT_NAME}" --project-directory "${DEPLOY_DIR}" -f "${DEPLOY_DIR}/docker-compose.yml")
HOST_PORT="$(python3 - <<'PORTPY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PORTPY
)"

cleanup() {
  docker compose "${COMPOSE_ARGS[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "${TMP}" "${JAR}"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  docker compose "${COMPOSE_ARGS[@]}" ps -a >&2 || true
  docker compose "${COMPOSE_ARGS[@]}" logs --no-color 2>&1 | sed -E 's/token=[^[:space:]]+/token=<redacted>/g' >&2 || true
  exit 1
}

DSH_IMAGE="${IMAGE%:*}"
DSH_TAG="${IMAGE##*:}"

cat > "${TMP}/env" <<ENV
LLM_PROVIDER_BASE_URL='https://api.example.com/v1'
LLM_PROVIDER_API_KEY='deploy-smoke-secret'
MODEL_ID='deploy-smoke-model'
DSH_WORKSPACE='${TMP}/workspace'
DSH_IMAGE='${DSH_IMAGE}'
DSH_TAG='${DSH_TAG}'
DSH_HOST_PORT='${HOST_PORT}'
DSH_PERMISSION_MODE='danger-full-access'
ENV

"${ROOT}/deploy/scripts/deploy-init.sh" --env "${TMP}/env" --dir "${DEPLOY_DIR}" >/dev/null
if ! "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${DEPLOY_DIR}" --project-name "${PROJECT_NAME}"; then
  fail "deploy-up failed"
fi

BASE="http://127.0.0.1:${HOST_PORT}"
code() {
  curl --silent --show-error --output /dev/null --write-out '%{http_code}' "$@"
}

[ "$(code "${BASE}/favicon.svg")" = "200" ] || fail "anonymous favicon failed"
NO_AUTH="$(code "${BASE}/")"
case "${NO_AUTH}" in
  303|401) ;;
  *) fail "root without token returned ${NO_AUTH}" ;;
esac

URL="$(docker compose "${COMPOSE_ARGS[@]}" logs --no-color dsh 2>&1 | sed -nE "s@.*(http://localhost:${HOST_PORT}/\?token=[^[:space:]]+).*@\1@p" | head -1)"
[ -n "${URL}" ] || fail "dsh did not print a localhost token URL"
URL="${URL/http:\/\/localhost:${HOST_PORT}/${BASE}}"
[ "$(code --cookie-jar "${JAR}" --location "${URL}")" = "200" ] || fail "token exchange failed"
[ "$(code --cookie "${JAR}" "${BASE}/")" = "200" ] || fail "session cookie was not accepted"
[ "$(code --cookie "${JAR}" --header 'Host: foreign.invalid' "${BASE}/api/anything")" = "403" ] || fail "foreign Host was not rejected"

CID="$(docker compose "${COMPOSE_ARGS[@]}" ps -q dsh)"
[ -n "${CID}" ] || fail "compose did not return a dsh container id"
BINDINGS="$(docker port "${CID}" "${HOST_PORT}/tcp")"
case "${BINDINGS}" in
  127.0.0.1:*) ;;
  *) fail "dsh port must be published only on 127.0.0.1: ${BINDINGS}" ;;
esac
if printf '%s\n' "${BINDINGS}" | grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\[::\]):'; then
  fail "dsh port must not be published on all interfaces: ${BINDINGS}"
fi

HEALTH="$(docker inspect --format '{{.State.Health.Status}}' "${CID}")"
[ "${HEALTH}" = "healthy" ] || fail "container health is ${HEALTH}"

printf 'ok: deploy smoke passed for %s (isolated project %s, loopback only, port %s, token, cookie, Host fence, health)\n' "${IMAGE}" "${PROJECT_NAME}" "${HOST_PORT}"

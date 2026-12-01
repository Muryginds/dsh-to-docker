#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:-}"
[ -n "${IMAGE}" ] || { printf 'usage: tests/runtime-smoke.sh <image>\n' >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { printf 'docker is required\n' >&2; exit 1; }

NAME="dsh-smoke-$$"
VOLUME="dsh-smoke-vol-$$"
JAR="$(mktemp "${TMPDIR:-/tmp}/dsh-smoke-cookies.XXXXXX")"
cleanup() {
  docker rm -f "${NAME}" >/dev/null 2>&1 || true
  docker volume rm "${VOLUME}" >/dev/null 2>&1 || true
  rm -f "${JAR}"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  docker logs "${NAME}" 2>&1 | sed -E 's/token=[^[:space:]]+/token=<redacted>/g' >&2 || true
  exit 1
}

[ "$(docker image inspect --format '{{.Config.User}}' "${IMAGE}")" = "node" ] || fail "image must run as node"
docker run --rm --entrypoint sh "${IMAGE}" -c 'test "$(id -u)" -eq 1000; command -v tini >/dev/null; command -v dsh >/dev/null'
docker run --rm "${IMAGE}" --version

docker run -d --name "${NAME}" -p 127.0.0.1::3080 -v "${VOLUME}:/data" -e DSH_PERMISSION_MODE=danger-full-access "${IMAGE}" >/dev/null
PORT=""
for _ in $(seq 1 60); do
  if docker logs "${NAME}" 2>&1 | grep -q 'token='; then
    PORT="$(docker port "${NAME}" 3080/tcp | head -1 | sed 's/.*://')"
    break
  fi
  sleep 1
done
[ -n "${PORT}" ] || fail "server did not print a token URL"
BINDINGS="$(docker port "${NAME}" 3080/tcp)"
case "${BINDINGS}" in
  127.0.0.1:*) ;;
  *) fail "runtime smoke must publish only on 127.0.0.1: ${BINDINGS}" ;;
esac
BASE="http://127.0.0.1:${PORT}"

code() {
  curl --silent --output /dev/null --write-out '%{http_code}' "$@"
}

[ "$(code "${BASE}/favicon.svg")" = "200" ] || fail "anonymous favicon healthcheck failed"
NO_AUTH="$(code "${BASE}/")"
case "${NO_AUTH}" in
  303|401) ;;
  *) fail "root without token returned ${NO_AUTH}" ;;
esac
URL="$(docker logs "${NAME}" 2>&1 | sed -nE 's@.*(http://localhost:3080/\?token=[^[:space:]]+).*@\1@p' | head -1)"
[ -n "${URL}" ] || fail "cannot extract token URL"
URL="${URL/http:\/\/localhost:3080/${BASE}}"
[ "$(code --cookie-jar "${JAR}" --location "${URL}")" = "200" ] || fail "token exchange failed"
[ "$(code --cookie "${JAR}" "${BASE}/")" = "200" ] || fail "session cookie was not accepted"
[ "$(code --cookie "${JAR}" --header 'Host: foreign.invalid' "${BASE}/api/anything")" = "403" ] || fail "foreign Host was not rejected"
printf 'ok: runtime smoke passed for %s (user, version, loopback, favicon, token, cookie, Host fence)\n' "${IMAGE}"

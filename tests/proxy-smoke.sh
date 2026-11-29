#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:-}"
if [ -z "${IMAGE}" ]; then
  printf 'usage: tests/proxy-smoke.sh <image> (requires Docker Compose >= 2.24.4)\n' >&2
  exit 1
fi
case "${IMAGE}" in
  *:*) ;;
  *) printf 'image must include a tag: %s\n' "${IMAGE}" >&2; exit 1 ;;
esac
command -v docker >/dev/null 2>&1 || { printf 'docker is required\n' >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { printf 'docker compose v2 is required\n' >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { printf 'python3 is required to check the Docker Compose version\n' >&2; exit 1; }
compose_version="$(docker compose version --short 2>/dev/null || true)"
if ! python3 -c 'import sys; v=sys.argv[1].lstrip("v").split("-")[0].split("."); ok=len(v)>=3 and tuple(map(int,v[:3])) >= (2,24,4); sys.exit(0 if ok else 1)' "${compose_version}" 2>/dev/null; then
  printf 'Docker Compose >= 2.24.4 required for !reset (found: %s)\n' "${compose_version:-unknown}" >&2
  exit 1
fi
command -v curl >/dev/null 2>&1 || { printf 'curl is required\n' >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/dsh-proxy-smoke.XXXXXX")"
DEPLOY_DIR="${TMP}/deploy"
JAR="$(mktemp "${TMPDIR:-/tmp}/dsh-proxy-cookies.XXXXXX")"
COMPOSE_ARGS=(--project-directory "${DEPLOY_DIR}" -f "${DEPLOY_DIR}/docker-compose.yml" -f "${ROOT}/deploy/examples/docker-compose.proxy.yml")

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
LLM_PROVIDER_API_KEY='proxy-smoke-secret'
MODEL_ID='proxy-smoke-model'
DSH_WORKSPACE='${TMP}/workspace'
DSH_IMAGE='${DSH_IMAGE}'
DSH_TAG='${DSH_TAG}'
DSH_HOST_PORT='3080'
DSH_PERMISSION_MODE='danger-full-access'
DSH_PUBLIC_URL='https://dsh.localtest/'
DSH_TRUSTED_HOSTS='dsh.localtest'
ENV

"${ROOT}/deploy/scripts/deploy-init.sh" --env "${TMP}/env" --dir "${DEPLOY_DIR}" >/dev/null
cp "${ROOT}/deploy/examples/Caddyfile" "${DEPLOY_DIR}/Caddyfile"
cat > "${DEPLOY_DIR}/proxy.env" <<'PROXY'
DSH_PUBLIC_DOMAIN=dsh.localtest
DSH_PROXY_AUTH_USER=smoke
DSH_PROXY_AUTH_HASH='$2a$14$Zkx19XLiW6VYouLHR5NmfOFU0z2GTNmpkT/5qqR7hx4IjWJPDhjvG'
DSH_TLS_ISSUER=internal
PROXY
chmod 600 "${DEPLOY_DIR}/proxy.env"

if ! "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${DEPLOY_DIR}" --proxy; then
  fail "deploy-up --proxy failed"
fi

https_code() {
  curl --insecure --silent --show-error --output /dev/null --write-out '%{http_code}' \
    --resolve dsh.localtest:443:127.0.0.1 "$@"
}

ready=0
for _ in $(seq 1 60); do
  if [ "$(https_code --user smoke:hiccup https://dsh.localtest/favicon.svg)" = "200" ]; then
    ready=1
    break
  fi
  sleep 1
done
[ "${ready}" = "1" ] || fail "Caddy did not proxy dsh favicon"
[ "$(https_code https://dsh.localtest/favicon.svg)" = "401" ] || fail "Basic Auth was not enforced"

URL="$(docker compose "${COMPOSE_ARGS[@]}" logs --no-color dsh 2>&1 | sed -nE 's@.*(https://dsh\.localtest/\?token=[^[:space:]]+).*@\1@p' | head -1)"
[ -n "${URL}" ] || fail "dsh did not print a token URL"
[ "$(https_code --cookie-jar "${JAR}" --location --user smoke:hiccup "${URL}")" = "200" ] || fail "token exchange through proxy failed"
[ "$(https_code --cookie "${JAR}" --user smoke:hiccup https://dsh.localtest/)" = "200" ] || fail "session cookie through proxy failed"

published="$(docker port dsh)"
[ -z "${published}" ] || fail "dsh port must not be published to the host"

printf 'ok: proxy smoke passed for %s (Caddy -> dsh, TLS, Basic Auth, token, cookie, no dsh host port)\n' "${IMAGE}"

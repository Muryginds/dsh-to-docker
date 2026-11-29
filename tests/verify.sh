#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/dsh-verify.XXXXXX")"
trap 'rm -rf "${TMP}"' EXIT

info() { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

assert_contains() {
  grep -Fq -- "$2" "$1" || fail "expected '$2' in $1"
}

assert_not_contains() {
  if grep -Fq -- "$2" "$1"; then fail "unexpected '$2' in $1"; fi
}

expect_failure() {
  local pattern="$1"
  shift
  if "$@" > "${TMP}/failure.log" 2>&1; then
    fail "command succeeded but should fail: $*"
  fi
  grep -Eq "${pattern}" "${TMP}/failure.log" || {
    cat "${TMP}/failure.log" >&2
    fail "failure output did not match: ${pattern}"
  }
}

mkdir -p "${TMP}/release-bin" "${TMP}/runtime-bin"
cat > "${TMP}/release-bin/curl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  *dist-tags*) printf '{"latest":"0.2.2-rc.5","next":"0.2.2-rc.5"}\n' ;;
  *) exit 1 ;;
esac
MOCK
cat > "${TMP}/runtime-bin/dsh" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "${DSH_MOCK_ARGS}"
printf '%s\n' "${DSH_PERMISSION_MODE:-}" > "${DSH_MOCK_MODE}"
MOCK
cat > "${TMP}/runtime-bin/curl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "${DSH_MOCK_CURL_ARGS}"
MOCK
chmod +x "${TMP}/release-bin/curl" "${TMP}/runtime-bin/dsh" "${TMP}/runtime-bin/curl"

while IFS= read -r script; do
  bash -n "${script}"
done < <(find "${ROOT}" -type f -name '*.sh' -not -path '*/.git/*' -not -path '*/local/*')
info "bash syntax"

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x -S warning -e SC1090 -e SC1091 -e SC2034 \
    "${ROOT}/docker-entrypoint.sh" "${ROOT}"/release/scripts/*.sh \
    "${ROOT}"/deploy/scripts/*.sh "${ROOT}"/tests/*.sh
  info "shellcheck"
fi

PATH="${TMP}/release-bin:$PATH" "${ROOT}/release/scripts/release-env.sh" \
  --dry-run --yes --image test/dsh --version 0.2.2-rc.5 --toolset full \
  --platforms linux/amd64 --username tester --token super-secret > "${TMP}/release-env.out"
assert_contains "${TMP}/release-env.out" "DOCKERHUB_TOKEN='<redacted>'"
assert_not_contains "${TMP}/release-env.out" "super-secret"
info "release-env dry-run redacts token"

cat > "${TMP}/release-env" <<'ENVFILE'
DOCKERHUB_USERNAME='tester'
DOCKERHUB_TOKEN='super-secret'
DSH_IMAGE='test/dsh'
DSH_VERSION='0.2.2-rc.5'
DSH_TOOLSET='full'
DSH_PLATFORMS='linux/amd64'
ENVFILE
DSH_RELEASE_ENV="${TMP}/release-env" "${ROOT}/release/scripts/docker-login.sh" --dry-run > "${TMP}/login.out"
assert_contains "${TMP}/login.out" "--password-stdin"
assert_not_contains "${TMP}/login.out" "super-secret"
DSH_RELEASE_ENV="${TMP}/release-env" PATH="${TMP}/release-bin:$PATH" \
  "${ROOT}/release/scripts/build.sh" --dry-run --yes > "${TMP}/build.out"
assert_contains "${TMP}/build.out" "DSH_VERSION=0.2.2-rc.5"
assert_contains "${TMP}/build.out" "--load"
assert_contains "${TMP}/build.out" "docker run --rm test/dsh:0.2.2-rc.5 --version"
DSH_RELEASE_ENV="${TMP}/release-env" PATH="${TMP}/release-bin:$PATH" \
  "${ROOT}/release/scripts/publish.sh" --dry-run --yes --allow-dirty > "${TMP}/publish.out"
assert_contains "${TMP}/publish.out" "test/dsh:0.2.2-rc.5-rN"
assert_contains "${TMP}/publish.out" "--push"
info "release build/publish dry-run"

cat > "${TMP}/deploy-env" <<ENVFILE
LLM_PROVIDER_BASE_URL='https://api.example.com/v1'
LLM_PROVIDER_API_KEY='test-secret'
MODEL_ID='test-model'
DSH_WORKSPACE='${TMP}/workspace'
DSH_TAG='0.2.2-rc.5-r2'
DSH_PUBLIC_URL='https://dsh.example.com/'
DSH_TRUSTED_HOSTS='dsh.example.com'
DSH_REQUIRE_SANDBOX='1'
ENVFILE
"${ROOT}/deploy/scripts/deploy-init.sh" --env "${TMP}/deploy-env" --dir "${TMP}/deploy" > "${TMP}/init.out"
for file in .env docker-compose.yml cordis.patch.yml; do
  [ -f "${TMP}/deploy/${file}" ] || fail "missing generated ${file}"
done
find "${TMP}/deploy/.env" -perm 600 | grep -q . || fail ".env must be mode 600"
find "${TMP}/deploy/cordis.patch.yml" -perm 644 | grep -q . || fail "cordis.patch.yml must be mode 644"
find "${TMP}/deploy/docker-compose.yml" -perm 644 | grep -q . || fail "docker-compose.yml must be mode 644"
[ -d "${TMP}/workspace" ] || fail "workspace was not created"
assert_not_contains "${TMP}/deploy/.env" "{{"
assert_contains "${TMP}/deploy/.env" "DSH_REQUIRE_SANDBOX=1"
assert_contains "${TMP}/deploy/.env" "DSH_PUBLIC_URL='https://dsh.example.com/'"
assert_contains "${TMP}/deploy/cordis.patch.yml" "baseURL: 'https://api.example.com/v1'"
info "deploy generation, permissions and literal baseURL"

cp "${ROOT}/deploy/examples/Caddyfile" "${TMP}/deploy/Caddyfile"
cp "${ROOT}/deploy/examples/proxy.env.example" "${TMP}/deploy/proxy.env"
sed "s/^DSH_PUBLIC_DOMAIN=$/DSH_PUBLIC_DOMAIN=dsh.example.com/; s/^DSH_PROXY_AUTH_USER=$/DSH_PROXY_AUTH_USER=tester/; s/^DSH_PROXY_AUTH_HASH=''$/DSH_PROXY_AUTH_HASH='\$2a\$14\$placeholder'/" "${TMP}/deploy/proxy.env" > "${TMP}/proxy.env.new"
mv "${TMP}/proxy.env.new" "${TMP}/deploy/proxy.env"
"${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --dry-run > "${TMP}/up.out"
assert_contains "${TMP}/up.out" "config --quiet"
assert_contains "${TMP}/up.out" "up --detach --wait"
"${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --proxy --pull --dry-run > "${TMP}/up-proxy.out"
assert_contains "${TMP}/up-proxy.out" "docker-compose.proxy.yml"
assert_contains "${TMP}/up-proxy.out" "pull"
info "deploy-up dry-run with and without proxy"

mkdir -p "${TMP}/compose-bin" "${TMP}/proxy-tmp"
cat > "${TMP}/compose-bin/docker" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  "compose version") printf 'Docker Compose version %s\n' "${MOCK_COMPOSE_VERSION}" ;;
  "compose version --short") printf '%s\n' "${MOCK_COMPOSE_VERSION}" ;;
  *) printf 'unexpected docker call: %s\n' "$*" >&2; exit 1 ;;
esac
MOCK
chmod +x "${TMP}/compose-bin/docker"
expect_failure "usage:.*Docker Compose >= 2.24.4" "${ROOT}/tests/proxy-smoke.sh"
for compose_version in 2.17.3 v2.24.3 unknown ""; do
  expect_failure "Docker Compose >= 2.24.4 required for !reset" \
    env PATH="${TMP}/compose-bin:$PATH" MOCK_COMPOSE_VERSION="${compose_version}" \
    TMPDIR="${TMP}/proxy-tmp" "${ROOT}/tests/proxy-smoke.sh" test/dsh:latest
  assert_not_contains "${TMP}/failure.log" "dsh port must not be published"
  [ -z "$(find "${TMP}/proxy-tmp" -mindepth 1 -print -quit)" ] || fail "proxy smoke created files before rejecting Compose"
done
info "proxy smoke rejects unsupported Compose before deployment"

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  compose_version="$(docker compose version --short 2>/dev/null || true)"
  if ! python3 -c 'import sys; v=sys.argv[1].lstrip("v").split("-")[0].split("."); ok=len(v)>=3 and tuple(map(int,v[:3])) >= (2,24,4); sys.exit(0 if ok else 1)' "${compose_version}"; then
    fail "Docker Compose >= 2.24.4 required for !reset (found: ${compose_version:-unknown})"
  fi
  docker compose --project-directory "${TMP}/deploy" -f "${TMP}/deploy/docker-compose.yml" config --quiet
  docker compose --project-directory "${TMP}/deploy" \
    -f "${TMP}/deploy/docker-compose.yml" -f "${ROOT}/deploy/examples/docker-compose.proxy.yml" \
    config --format json > "${TMP}/resolved.json"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); s=d["services"]; assert not s["dsh"].get("ports"); assert "DSH_HOST" not in s["dsh"].get("environment", {}); assert "caddy:2.10.2" in s["proxy"]["image"]' "${TMP}/resolved.json"
  info "docker compose config, base and proxy"
else
  info "docker compose not available; skipped compose config"
fi

for bad in "DSH_HOST_PORT=0" "DSH_PERMISSION_MODE=unsafe" "DSH_PUBLIC_URL=ftp://example.com/" "DSH_TRUSTED_HOSTS=*.example.com" "DSH_WORKSPACE=relative/path" "DSH_REQUIRE_SANDBOX=2"; do
  cp "${TMP}/deploy-env" "${TMP}/bad-env"
  printf '%s\n' "${bad}" >> "${TMP}/bad-env"
  expect_failure "must|between|absolute" "${ROOT}/deploy/scripts/deploy-env.sh" --env "${TMP}/bad-env" --dir "${TMP}/bad-deploy"
done
info "deploy validation rejects unsafe or invalid inputs"

export DSH_MOCK_ARGS="${TMP}/dsh-args"
export DSH_MOCK_MODE="${TMP}/dsh-mode"
export DSH_MOCK_CURL_ARGS="${TMP}/curl-args"
RUNTIME_ENV=(env PATH="${TMP}/runtime-bin:/usr/bin:/bin" HOME="${TMP}" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_HOST=127.0.0.1 DSH_PORT=3080 DSH_PERMISSION_MODE=workspace-write DSH_PUBLIC_URL=https://dsh.example.com/ DSH_TRUSTED_HOSTS=dsh.example.com HOST_FILE="${TMP}/host")
"${RUNTIME_ENV[@]}" "${ROOT}/docker-entrypoint.sh" web > "${TMP}/entrypoint.out" 2>&1
assert_contains "${DSH_MOCK_ARGS}" "--profile"
assert_contains "${DSH_MOCK_ARGS}" "--host"
assert_contains "${DSH_MOCK_ARGS}" "127.0.0.1"
assert_contains "${DSH_MOCK_ARGS}" "--public-url"
assert_contains "${DSH_MOCK_ARGS}" "https://dsh.example.com/"
assert_contains "${DSH_MOCK_ARGS}" "--trusted-host"
assert_contains "${DSH_MOCK_ARGS}" "dsh.example.com"
[ "$(cat "${DSH_MOCK_MODE}")" = "workspace-write" ] || fail "explicit permission mode was changed"
"${RUNTIME_ENV[@]}" "${ROOT}/docker-entrypoint.sh" healthcheck
assert_contains "${DSH_MOCK_CURL_ARGS}" "--fail"
assert_contains "${DSH_MOCK_CURL_ARGS}" "http://127.0.0.1:3080/favicon.svg"
"${RUNTIME_ENV[@]}" "${ROOT}/docker-entrypoint.sh" --version
assert_contains "${DSH_MOCK_ARGS}" "--version"
assert_not_contains "${DSH_MOCK_ARGS}" "--profile"
info "entrypoint argument forwarding and favicon healthcheck"

expect_failure "DSH_PORT" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_PORT=abc "${ROOT}/docker-entrypoint.sh" web
expect_failure "DSH_PERMISSION_MODE" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_PERMISSION_MODE=unsafe "${ROOT}/docker-entrypoint.sh" web
expect_failure "DSH_TLS_CERT and DSH_TLS_KEY" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_TLS_CERT="${TMP}/deploy-env" "${ROOT}/docker-entrypoint.sh" web
expect_failure "DSH_REQUIRE_SANDBOX" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" HOME="${TMP}" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_HOST=127.0.0.1 DSH_REQUIRE_SANDBOX=1 "${ROOT}/docker-entrypoint.sh" web
expect_failure "cannot be combined" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_REQUIRE_SANDBOX=1 DSH_PERMISSION_MODE=danger-full-access "${ROOT}/docker-entrypoint.sh" web
info "entrypoint validation and fail-closed sandbox"

assert_contains "${ROOT}/Dockerfile" "DSH_VERSION=0.2.2-rc.5"
assert_contains "${ROOT}/Dockerfile" "PNPM_VERSION=11.29.0"
assert_contains "${ROOT}/Dockerfile" "node:24-bookworm-slim@sha256:"
assert_contains "${ROOT}/Dockerfile" "USER node"
assert_contains "${ROOT}/Dockerfile" "tini"
info "Dockerfile pins and non-root runtime"

info "all local checks passed"

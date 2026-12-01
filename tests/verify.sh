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
cat > "${TMP}/runtime-bin/node" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  *networkInterfaces*) printf '127.0.0.1' ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "${TMP}/release-bin/curl" "${TMP}/runtime-bin/dsh" "${TMP}/runtime-bin/curl" "${TMP}/runtime-bin/node"

while IFS= read -r script; do
  bash -n "${script}"
done < <(find "${ROOT}" -type f -name '*.sh' -not -path '*/.git/*' -not -path '*/local/*')
info "bash syntax"

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -x -S warning -e SC1090 -e SC1091 -e SC2034 \
    "${ROOT}/docker-entrypoint.sh" "${ROOT}"/release/scripts/*.sh \
    "${ROOT}"/deploy/scripts/*.sh "${ROOT}"/tests/*.sh
  info "shellcheck"
else
  info "shellcheck not available; skipped"
fi

if git -C "${ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if git -C "${ROOT}" grep -InE 'Caddy|caddy|reverse.proxy|DSH_PUBLIC_URL|DSH_TRUSTED_HOSTS|DSH_TLS_|DSH_EXTRA_ARGS|--proxy|proxy-smoke|2\.24\.4|!reset' -- README.md deploy/README.md release/README.md deploy/env.example deploy/templates .github > "${TMP}/proxy-refs.log" 2>&1; then
    cat "${TMP}/proxy-refs.log" >&2
    fail "reverse-proxy or external-access references remain in docs/templates/CI"
  fi
  [ ! -e "${ROOT}/deploy/examples" ] || fail "deploy/examples must be removed"
  [ ! -e "${ROOT}/tests/proxy-smoke.sh" ] || fail "tests/proxy-smoke.sh must be removed"
  info "no reverse-proxy artifacts or external-access settings"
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
DSH_HOST_PORT='3081'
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
assert_contains "${TMP}/deploy/.env" "DSH_HOST_PORT=3081"
assert_not_contains "${TMP}/deploy/.env" "DSH_PORT="
assert_contains "${TMP}/deploy/cordis.patch.yml" "baseURL: 'https://api.example.com/v1'"
for var in DSH_HOST DSH_PUBLIC_URL DSH_TRUSTED_HOSTS DSH_TLS_CERT DSH_TLS_KEY DSH_EXTRA_ARGS; do
  assert_not_contains "${TMP}/deploy/.env" "${var}="
done
info "deploy generation, permissions, local port and literal baseURL"

"${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --dry-run > "${TMP}/up.out"
assert_contains "${TMP}/up.out" "config --quiet"
assert_contains "${TMP}/up.out" "up --detach --wait"
[ "$(grep -c ' -f ' "${TMP}/up.out")" -eq 2 ] || fail "deploy-up must use exactly one compose file per command"
"${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --pull --dry-run > "${TMP}/up-pull.out"
assert_contains "${TMP}/up-pull.out" "pull"
"${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --project-name dsh-verify-isolated --dry-run > "${TMP}/up-project.out"
assert_contains "${TMP}/up-project.out" "--project-name dsh-verify-isolated"
expect_failure "unknown option" "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --proxy
expect_failure "project-name" "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --project-name Bad_Name
expect_failure "non-empty" "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --project-name=
expect_failure "non-empty" "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --project-name ""
mkdir -p "${TMP}/compose-mock-bin"
cat > "${TMP}/compose-mock-bin/docker" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  compose) exit 0 ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "${TMP}/compose-mock-bin/docker"
PATH="${TMP}/compose-mock-bin:$PATH" "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" --project-name dsh-verify-isolated > "${TMP}/up-project-hints.out"
assert_contains "${TMP}/up-project-hints.out" "docker compose -p dsh-verify-isolated logs -f dsh"
assert_contains "${TMP}/up-project-hints.out" "docker compose -p dsh-verify-isolated down"
assert_contains "${TMP}/up-project-hints.out" "COMPOSE_PROJECT_NAME=dsh-verify-isolated"
PATH="${TMP}/compose-mock-bin:$PATH" "${ROOT}/deploy/scripts/deploy-up.sh" --dir "${TMP}/deploy" > "${TMP}/up-default-hints.out"
assert_contains "${TMP}/up-default-hints.out" "docker compose logs -f dsh"
assert_not_contains "${TMP}/up-default-hints.out" " -p "
info "deploy-up dry-run is single-file, supports project isolation and rejects --proxy"

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  docker compose --project-directory "${TMP}/deploy" -f "${TMP}/deploy/docker-compose.yml" config --quiet
  docker compose --project-directory "${TMP}/deploy" -f "${TMP}/deploy/docker-compose.yml" config --format json > "${TMP}/resolved.json"
  python3 - "${TMP}/resolved.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert set(d["services"]) == {"dsh"}, d["services"].keys()
s = d["services"]["dsh"]
assert "container_name" not in s, s
ports = s["ports"]
assert len(ports) == 1, ports
p = ports[0]
assert p["mode"] == "ingress", p
assert p["target"] == 3081, p
assert int(p["published"]) == 3081, p
assert p["host_ip"] == "127.0.0.1", p
env = s.get("environment", {})
for var in ("DSH_HOST", "DSH_PUBLIC_URL", "DSH_TRUSTED_HOSTS", "DSH_TLS_CERT", "DSH_TLS_KEY", "DSH_EXTRA_ARGS"):
    assert var not in env, var
assert env["DSH_PORT"] == "3081", env
PY
  DSH_HOST_PORT=4000 docker compose --project-directory "${TMP}/deploy" -f "${TMP}/deploy/docker-compose.yml" config --format json > "${TMP}/override.json"
  python3 - "${TMP}/override.json" <<'PYCHECK'
import json, sys
d = json.load(open(sys.argv[1]))
s = d["services"]["dsh"]
p = s["ports"][0]
assert p["target"] == 4000, p
assert int(p["published"]) == 4000, p
assert s["environment"]["DSH_PORT"] == "4000", s["environment"]
PYCHECK
  cp "${TMP}/deploy/.env" "${TMP}/deploy/.env.bak"
  printf 'DSH_PORT=9999\n' >> "${TMP}/deploy/.env"
  docker compose --project-directory "${TMP}/deploy" -f "${TMP}/deploy/docker-compose.yml" config --format json > "${TMP}/stale.json"
  mv "${TMP}/deploy/.env.bak" "${TMP}/deploy/.env"
  python3 - "${TMP}/stale.json" <<'PYCHECK'
import json, sys
d = json.load(open(sys.argv[1]))
s = d["services"]["dsh"]
p = s["ports"][0]
assert p["target"] == 3081, p
assert int(p["published"]) == 3081, p
assert s["environment"]["DSH_PORT"] == "3081", s["environment"]
PYCHECK
  info "docker compose config is local-only and keeps host/container ports aligned"
else
  info "docker compose not available; skipped compose config"
fi

for bad in "DSH_HOST_PORT=0" "DSH_PERMISSION_MODE=unsafe" "DSH_WORKSPACE=relative/path" "DSH_REQUIRE_SANDBOX=2" "DSH_HOST=0.0.0.0" "DSH_PUBLIC_URL=https://example.com/" "DSH_TRUSTED_HOSTS=example.com" "DSH_TLS_CERT=/tmp/cert" "DSH_EXTRA_ARGS='--host 0.0.0.0'"; do
  cp "${TMP}/deploy-env" "${TMP}/bad-env"
  printf '%s\n' "${bad}" >> "${TMP}/bad-env"
  expect_failure "must|between|absolute|not supported" "${ROOT}/deploy/scripts/deploy-env.sh" --env "${TMP}/bad-env" --dir "${TMP}/bad-deploy"
done
info "deploy validation rejects invalid or external-access inputs"

export DSH_MOCK_ARGS="${TMP}/dsh-args"
export DSH_MOCK_MODE="${TMP}/dsh-mode"
export DSH_MOCK_CURL_ARGS="${TMP}/curl-args"
RUNTIME_ENV=(env PATH="${TMP}/runtime-bin:/usr/bin:/bin" HOME="${TMP}" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_PORT=3081 DSH_PERMISSION_MODE=workspace-write HOST_FILE="${TMP}/host")
"${RUNTIME_ENV[@]}" "${ROOT}/docker-entrypoint.sh" web > "${TMP}/entrypoint.out" 2>&1
assert_contains "${DSH_MOCK_ARGS}" "--profile"
assert_contains "${DSH_MOCK_ARGS}" "--host"
assert_contains "${DSH_MOCK_ARGS}" "127.0.0.1"
assert_contains "${DSH_MOCK_ARGS}" "--port"
assert_contains "${DSH_MOCK_ARGS}" "3081"
assert_contains "${DSH_MOCK_ARGS}" "--public-url"
assert_contains "${DSH_MOCK_ARGS}" "http://localhost:3081/"
assert_not_contains "${DSH_MOCK_ARGS}" "--trusted-host"
assert_not_contains "${DSH_MOCK_ARGS}" "--tls-cert"
[ "$(cat "${DSH_MOCK_MODE}")" = "workspace-write" ] || fail "explicit permission mode was changed"
"${RUNTIME_ENV[@]}" "${ROOT}/docker-entrypoint.sh" healthcheck
assert_contains "${DSH_MOCK_CURL_ARGS}" "--fail"
assert_contains "${DSH_MOCK_CURL_ARGS}" "http://127.0.0.1:3081/favicon.svg"
"${RUNTIME_ENV[@]}" "${ROOT}/docker-entrypoint.sh" --version
assert_contains "${DSH_MOCK_ARGS}" "--version"
assert_not_contains "${DSH_MOCK_ARGS}" "--profile"
info "entrypoint forwards local-only web args and favicon healthcheck"

expect_failure "DSH_PORT" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_PORT=abc "${ROOT}/docker-entrypoint.sh" web
expect_failure "DSH_PERMISSION_MODE" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_PERMISSION_MODE=unsafe "${ROOT}/docker-entrypoint.sh" web
for var in DSH_HOST DSH_PUBLIC_URL DSH_TRUSTED_HOSTS DSH_TLS_CERT DSH_TLS_KEY DSH_EXTRA_ARGS; do
  expect_failure "not supported" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" "${var}=x" "${ROOT}/docker-entrypoint.sh" web
done
expect_failure "DSH_REQUIRE_SANDBOX" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" HOME="${TMP}" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_REQUIRE_SANDBOX=1 "${ROOT}/docker-entrypoint.sh" web
expect_failure "cannot be combined" env PATH="${TMP}/runtime-bin:/usr/bin:/bin" DSH_HOME="${TMP}/home/.dsh" DSH_AGENTS_HOME="${TMP}/home/.agents" DSH_REQUIRE_SANDBOX=1 DSH_PERMISSION_MODE=danger-full-access "${ROOT}/docker-entrypoint.sh" web
info "entrypoint validation and fail-closed sandbox"

assert_contains "${ROOT}/Dockerfile" "DSH_VERSION=0.2.2-rc.5"
assert_contains "${ROOT}/Dockerfile" "PNPM_VERSION=11.29.0"
assert_contains "${ROOT}/Dockerfile" "node:24-bookworm-slim@sha256:"
assert_contains "${ROOT}/Dockerfile" "USER node"
assert_contains "${ROOT}/Dockerfile" "tini"
info "Dockerfile pins and non-root runtime"

assert_not_contains "${ROOT}/deploy/templates/docker-compose.yml" "container_name:"
assert_contains "${ROOT}/tests/deploy-smoke.sh" "--project-name"
assert_contains "${ROOT}/tests/deploy-smoke.sh" "ps -q dsh"
assert_not_contains "${ROOT}/tests/deploy-smoke.sh" "HOST_PORT=3081"
assert_contains "${ROOT}/.github/workflows/ci.yml" "deploy_dsh-data"
assert_contains "${ROOT}/.github/workflows/ci.yml" "dsh.smoke.sentinel"
info "deploy smoke isolation and CI sentinel regression guards"

info "all local checks passed"

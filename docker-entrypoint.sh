#!/usr/bin/env bash
set -euo pipefail

DSH_HOME="${DSH_HOME:-${HOME}/.dsh}"
DSH_AGENTS_HOME="${DSH_AGENTS_HOME:-${HOME}/.agents}"
DSH_PROFILE="${DSH_PROFILE:-web}"
DSH_PORT="${DSH_PORT:-3080}"
HOST_FILE="${HOST_FILE:-/tmp/dsh-host}"
SANDBOX_REPORT=""
if [ -z "${DSH_PERMISSION_MODE:-}" ]; then
  unset DSH_PERMISSION_MODE
fi

SANDBOX_PROBE='
import { spawnSync } from "node:child_process"
const verdicts = []
try {
  const { probe, launcherPath } = await import("@deepseek-ai/node-addon-system/landlock-run")
  verdicts.push(["landlock", await Promise.resolve().then(() => probe(launcherPath(), { timeoutMs: 5000 }))])
} catch {
  verdicts.push(["landlock", "unusable"])
}
const bwrap = spawnSync("bwrap", ["--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc", "--", "true"], { timeoutMs: 5000, stdio: "ignore" })
verdicts.push(["bwrap", bwrap.status === 0 ? "full" : "unusable"])
process.stdout.write(verdicts.map(([name, verdict]) => name + "=" + verdict).join(" "))
process.exit(verdicts.some(([, verdict]) => verdict !== "unusable") ? 0 : 1)
'

log() {
  printf 'dsh-docker: %s\n' "$*" >&2
}

die() {
  log "$*"
  exit 1
}

validate_runtime() {
  case "${DSH_PORT}" in
    ""|*[!0-9]*) die "DSH_PORT must be a port number, got '${DSH_PORT}'" ;;
  esac
  if [ "${DSH_PORT}" -lt 1 ] || [ "${DSH_PORT}" -gt 65535 ]; then
    die "DSH_PORT must be between 1 and 65535"
  fi
  [ -n "${DSH_PROFILE}" ] || die "DSH_PROFILE must not be empty"
  case "${DSH_PERMISSION_MODE:-}" in
    ""|read-only|workspace-write|danger-full-access) ;;
    *) die "DSH_PERMISSION_MODE must be read-only, workspace-write or danger-full-access" ;;
  esac
  case "${DSH_REQUIRE_SANDBOX:-}" in
    ""|0|1) ;;
    *) die "DSH_REQUIRE_SANDBOX must be 0 or 1" ;;
  esac
  if [ "${DSH_REQUIRE_SANDBOX:-0}" = "1" ] && [ "${DSH_PERMISSION_MODE:-}" = "danger-full-access" ]; then
    die "DSH_REQUIRE_SANDBOX=1 cannot be combined with DSH_PERMISSION_MODE=danger-full-access"
  fi
  if [ -n "${DSH_TLS_CERT:-}" ] && [ -n "${DSH_TLS_KEY:-}" ]; then
    [ -r "${DSH_TLS_CERT}" ] || die "DSH_TLS_CERT is not readable: ${DSH_TLS_CERT}"
    [ -r "${DSH_TLS_KEY}" ] || die "DSH_TLS_KEY is not readable: ${DSH_TLS_KEY}"
  elif [ -n "${DSH_TLS_CERT:-}" ] || [ -n "${DSH_TLS_KEY:-}" ]; then
    die "DSH_TLS_CERT and DSH_TLS_KEY must be set together"
  fi
}

detect_host() {
  local host
  host="$(node -e '
    const os = require("os")
    const ifaces = os.networkInterfaces()
    const first = (family) => {
      for (const name of Object.keys(ifaces).sort()) {
        for (const item of ifaces[name] || []) {
          if (item.family === family && !item.internal) return item.address
        }
      }
      return ""
    }
    process.stdout.write(first("IPv4") || first("IPv6"))
  ' 2>/dev/null || true)"
  if [ -z "${host}" ]; then
    host="$(hostname -i 2>/dev/null | awk '{print $1}' || true)"
  fi
  if [ -z "${host}" ]; then
    host="127.0.0.1"
    log "container IP not detected, falling back to 127.0.0.1"
  fi
  printf '%s' "${host}"
}

ensure_writable() {
  local dir
  for dir in "${DSH_HOME}" "${DSH_AGENTS_HOME}"; do
    if ! mkdir -p "${dir}" 2>/dev/null || [ ! -w "${dir}" ]; then
      die "${dir} is not writable by uid $(id -u); mount a writable volume there"
    fi
  done
  if [ ! -w "${PWD}" ]; then
    log "WARNING: workspace ${PWD} is not writable by uid $(id -u)"
  fi
}

detect_sandbox() {
  local pkg
  pkg="$(dirname "$(dirname "$(readlink -f "$(command -v dsh)")")")" || return 1
  SANDBOX_REPORT="$(cd "${pkg}" 2>/dev/null && node --input-type=module -e "${SANDBOX_PROBE}" 2>/dev/null)" && return 0
  SANDBOX_REPORT="${SANDBOX_REPORT:-bwrap=unusable landlock=unusable}"
  return 1
}

select_permission_mode() {
  if [ -n "${DSH_PERMISSION_MODE:-}" ]; then
    return
  fi
  if detect_sandbox; then
    log "sandbox runners: ${SANDBOX_REPORT}"
    return
  fi
  if [ "${DSH_REQUIRE_SANDBOX:-0}" = "1" ]; then
    die "no sandbox runner works in this container (${SANDBOX_REPORT}); DSH_REQUIRE_SANDBOX=1 refuses danger-full-access"
  fi
  export DSH_PERMISSION_MODE=danger-full-access
  log "WARNING: no sandbox runner works in this container (${SANDBOX_REPORT})"
  log "         using DSH_PERMISSION_MODE=danger-full-access: the container is the only isolation boundary"
  log "         set DSH_PERMISSION_MODE explicitly or DSH_REQUIRE_SANDBOX=1 to fail closed instead"
}

web_args() {
  WEB_ARGS=(--profile "${DSH_PROFILE}" --no-open --host "${BIND_HOST}" --port "${DSH_PORT}")
  local public_url="${DSH_PUBLIC_URL-http://localhost:${DSH_PORT}/}"
  if [ -n "${public_url}" ] && [ "${public_url}" != "none" ]; then
    WEB_ARGS+=(--public-url "${public_url}")
  fi
  local entry
  while IFS= read -r entry; do
    [ -n "${entry}" ] || continue
    case "${entry}" in
      *[[:space:]]*) die "DSH_TRUSTED_HOSTS entries must not contain whitespace: '${entry}'" ;;
    esac
    WEB_ARGS+=(--trusted-host "${entry}")
  done < <(printf '%s\n' "${DSH_TRUSTED_HOSTS:-}" | tr ',' '\n')
  if [ -n "${DSH_TLS_CERT:-}" ]; then
    WEB_ARGS+=(--tls-cert "${DSH_TLS_CERT}" --tls-key "${DSH_TLS_KEY}")
  fi
  local extra=()
  read -r -a extra <<< "${DSH_EXTRA_ARGS:-}"
  WEB_ARGS+=(${extra[@]+"${extra[@]}"})
}

healthcheck() {
  local host port scheme
  local args=(--fail --silent --show-error --output /dev/null --max-time 4)
  host="$(cat "${HOST_FILE}" 2>/dev/null || true)"
  [ -n "${host}" ] || host="$(detect_host)"
  case "${host}" in
    *:*) host="[${host}]" ;;
  esac
  port="${DSH_PORT}"
  scheme="http"
  if [ -n "${DSH_TLS_CERT:-}" ]; then
    scheme="https"
    args+=(--insecure)
  fi
  curl "${args[@]}" "${scheme}://${host}:${port}/favicon.svg"
}

case "${1:-web}" in
  web)
    shift || true
    validate_runtime
    ensure_writable
    select_permission_mode
    BIND_HOST="${DSH_HOST:-$(detect_host)}"
    printf '%s\n' "${BIND_HOST}" > "${HOST_FILE}" || die "cannot write ${HOST_FILE}"
    web_args
    log "profile=${DSH_PROFILE} host=${BIND_HOST} port=${DSH_PORT} home=${DSH_HOME}"
    exec dsh "${WEB_ARGS[@]}" "$@"
    ;;
  healthcheck)
    validate_runtime
    healthcheck
    ;;
  *)
    exec dsh "$@"
    ;;
esac

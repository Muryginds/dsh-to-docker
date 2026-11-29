#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCENARIO_DIR="$(dirname "${SCRIPT_DIR}")"
REPO_ROOT="$(dirname "${SCENARIO_DIR}")"
TEMPLATE_DIR="${SCENARIO_DIR}/templates"
DEPLOY_DIR="${DEPLOY_DIR:-${REPO_ROOT}/local/deploy}"
ENV_FILE="${DSH_DEPLOY_ENV:-${SCENARIO_DIR}/env}"
FORCE="${FORCE:-0}"
DRY_RUN="${DRY_RUN:-0}"
ASSUME_YES="${ASSUME_YES:-0}"

info() {
  printf '%s\n' "$*"
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

is_interactive() {
  [ -t 0 ] && [ -t 1 ]
}

ask() {
  local var="$1" prompt="$2" default="$3" input=""
  if [ -z "${!var:-}" ] && [ "${ASSUME_YES}" != "1" ] && is_interactive; then
    if [ -n "${default}" ]; then
      read -r -p "${prompt} [${default}]: " input || true
    else
      read -r -p "${prompt}: " input || true
    fi
  fi
  printf -v "${var}" '%s' "${input:-${!var:-${default}}}"
}

read_secret() {
  local prompt="$1" input=""
  if is_interactive; then
    read -r -s -p "${prompt}" input || true
    printf '\n' >&2
  fi
  printf '%s' "${input}"
}

sq() {
  local value="$1"
  check_plain "${value}" "value"
  printf "'%s'" "${value}"
}

check_plain() {
  local value="$1" name="$2"
  case "${value}" in
    *\'*) die "${name} must not contain single quotes" ;;
    *$'\n'*) die "${name} must not contain newlines" ;;
  esac
}

require_value() {
  local var="$1" hint="$2"
  [ -n "${!var:-}" ] || die "${var} is empty${hint:+; ${hint}}"
}

load_env() {
  [ -f "${ENV_FILE}" ] || die "env file not found: ${ENV_FILE}; run deploy/scripts/deploy-init.sh"
  . "${ENV_FILE}"
}

write_file() {
  local path="$1" content="$2" mode="${3:-}"
  if [ -e "${path}" ] && [ "${FORCE}" != "1" ]; then
    if [ "${DRY_RUN}" = "1" ]; then
      info "exists, would skip: ${path} (use --force to overwrite)"
    else
      warn "exists, skipping: ${path} (use --force to overwrite)"
    fi
    return 0
  fi
  if [ "${DRY_RUN}" = "1" ]; then
    info "would write: ${path}"
    return 0
  fi
  mkdir -p "$(dirname "${path}")"
  printf '%s\n' "${content}" > "${path}"
  if [ -n "${mode}" ]; then
    chmod "${mode}" "${path}"
  fi
  info "written: ${path}"
}

render() {
  local template="$1" content
  content="$(cat "${TEMPLATE_DIR}/${template}")"
  printf '%s\n' "${content}"
}

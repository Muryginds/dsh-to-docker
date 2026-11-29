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
  (
    umask 077
    mkdir -p "$(dirname "${path}")"
    printf '%s\n' "${content}" > "${path}"
    if [ -n "${mode}" ]; then
      chmod "${mode}" "${path}"
    fi
  )
  info "written: ${path}"
}

render() {
  local template="$1" content
  content="$(cat "${TEMPLATE_DIR}/${template}")"
  printf '%s\n' "${content}"
}

normalize_provider_url() {
  local url="${1%/}"
  case "${url}" in
    http://*|https://*) ;;
    *) die "LLM_PROVIDER_BASE_URL must start with http:// or https://, got '${url}'" ;;
  esac
  case "${url}" in
    *[[:space:]]*|*\'*|*\"*|*'#'*|*'?'*)
      die "LLM_PROVIDER_BASE_URL must not contain spaces, quotes, '#' or '?'"
      ;;
  esac
  printf '%s' "${url}"
}

validate_port() {
  local name="$1" value="$2"
  case "${value}" in
    ""|*[!0-9]*) die "${name} must be a port number, got '${value}'" ;;
  esac
  if [ "${value}" -lt 1 ] || [ "${value}" -gt 65535 ]; then
    die "${name} must be between 1 and 65535"
  fi
}

validate_permission_mode() {
  case "${1:-}" in
    ""|read-only|workspace-write|danger-full-access) ;;
    *) die "DSH_PERMISSION_MODE must be read-only, workspace-write or danger-full-access" ;;
  esac
}

validate_require_sandbox() {
  case "${1:-}" in
    ""|0|1) ;;
    *) die "DSH_REQUIRE_SANDBOX must be 0 or 1" ;;
  esac
}

validate_public_url() {
  local url="$1"
  case "${url}" in
    http://*|https://*) ;;
    *) die "DSH_PUBLIC_URL must start with http:// or https://, got '${url}'" ;;
  esac
  case "${url}" in
    *[[:space:]]*|*\'*|*\"*|*'#'*|*'?'*)
      die "DSH_PUBLIC_URL must not contain spaces, quotes, '#' or '?'"
      ;;
  esac
}

validate_trusted_hosts() {
  local entry
  while IFS= read -r entry; do
    [ -n "${entry}" ] || continue
    case "${entry}" in
      *[[:space:]]*|*'*'*|*://*|*/*)
        die "DSH_TRUSTED_HOSTS must be comma-separated host[:port] authorities without wildcards: '${entry}'"
        ;;
    esac
  done < <(printf '%s\n' "${1:-}" | tr ',' '\n')
}

validate_image() {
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
}

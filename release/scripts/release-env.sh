#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCENARIO_DIR="$(dirname "${SCRIPT_DIR}")"
TEMPLATE="${SCENARIO_DIR}/env.example"
OUTPUT="${SCENARIO_DIR}/env"
IMAGE="${DSH_IMAGE:-muryginds/dsh}"
VERSION="${DSH_VERSION:-latest}"
REVISION="${DSH_REVISION:-}"
TOOLSET="${DSH_TOOLSET:-full}"
PLATFORMS="${DSH_PLATFORMS:-linux/amd64}"
EXTRA_APT_PACKAGES="${DSH_EXTRA_APT_PACKAGES:-}"
USERNAME="${DOCKERHUB_USERNAME:-}"
TOKEN="${DOCKERHUB_TOKEN:-}"
FORCE=0
ASSUME_YES=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: release/scripts/release-env.sh [options]

Create release/env for release/scripts/build.sh, release/scripts/publish.sh and
release/scripts/docker-login.sh: image name, dsh release, revision, toolset,
platforms and Docker Hub credentials.

Options:
  --image <namespace/name>      default: muryginds/dsh
  --version <version|dist-tag>  default: latest
  --revision <n>                default: empty (next free on publish)
  --toolset <full|minimal>      default: full
  --platforms <list>            default: linux/amd64
  --extra-packages <list>       space-separated apt packages
  --username <user>             Docker Hub username
  --token <token>               Docker Hub access token (prefer the prompt)
  --output <file>               default: release/env
  --force                       overwrite an existing file
  --yes, -y                     do not ask
  --dry-run                     print the file with the token hidden
  -h, --help

The file is written with mode 600 and is gitignored. release/scripts/docker-login.sh
reads it and runs docker login with the token. Base image, npm registry and
buildx builder are not part of this file; use the build.sh/publish.sh flags
--node-image, --npm-registry and --builder when needed.
EOF
}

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
  case "${value}" in
    *\'*) die "single quotes are not allowed in values" ;;
    *$'\n'*) die "newlines are not allowed in values" ;;
  esac
  printf "'%s'" "${value}"
}

while [ "$#" -gt 0 ]; do
  opt="$1"
  val=""
  case "${opt}" in
    --*=*)
      val="${opt#*=}"
      opt="${opt%%=*}"
      shift
      ;;
  esac
  case "${opt}" in
    --image|--version|--revision|--toolset|--platforms|--extra-packages|--username|--token|--output)
      if [ -z "${val}" ]; then
        [ "$#" -ge 2 ] || die "${opt} requires a value (see --help)"
        val="$2"
        shift 2
      fi
      ;;
    --force)
      FORCE=1
      shift
      continue
      ;;
    --yes|-y)
      ASSUME_YES=1
      shift
      continue
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      continue
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1 (see --help)"
      ;;
  esac
  case "${opt}" in
    --image) IMAGE="${val}" ;;
    --version) VERSION="${val}" ;;
    --revision) REVISION="${val}" ;;
    --toolset) TOOLSET="${val}" ;;
    --platforms) PLATFORMS="${val}" ;;
    --extra-packages) EXTRA_APT_PACKAGES="${val}" ;;
    --username) USERNAME="${val}" ;;
    --token) TOKEN="${val}" ;;
    --output) OUTPUT="${val}" ;;
  esac
done

case "${IMAGE}" in
  */*) ;;
  *) die "image must look like namespace/name, got '${IMAGE}'" ;;
esac
case "${IMAGE}" in
  *[!a-z0-9._/-]*|*:*|*@*)
    die "image must be lowercase namespace/name without a tag or digest, got '${IMAGE}'"
    ;;
esac
case "${TOOLSET}" in
  full|minimal) ;;
  *) die "toolset must be 'full' or 'minimal', got '${TOOLSET}'" ;;
esac
for p in $(printf '%s' "${PLATFORMS}" | tr ',' ' '); do
  case "${p}" in
    linux/*) ;;
    *) die "platforms must be linux/<arch> entries, got '${p}'" ;;
  esac
done
if [ -n "${REVISION}" ]; then
  case "${REVISION}" in
    ""|*[!0-9]*) die "revision must be a positive integer, got '${REVISION}'" ;;
  esac
fi

ask IMAGE "image (namespace/name)" "muryginds/dsh"
ask VERSION "dsh release (dist-tag or exact version)" "latest"
ask REVISION "image revision (r<N>, empty = next free)" ""
ask TOOLSET "toolset: full or minimal" "full"
ask PLATFORMS "platforms (comma-separated)" "linux/amd64"
ask EXTRA_APT_PACKAGES "extra apt packages (space-separated, empty = none)" ""
ask USERNAME "Docker Hub username" ""
if [ -z "${TOKEN}" ] && is_interactive && [ "${ASSUME_YES}" != "1" ]; then
  TOKEN="$(read_secret "Docker Hub access token (input hidden, empty = docker login later): ")"
fi
if [ -z "${USERNAME}" ]; then
  warn "Docker Hub username is empty; release/scripts/docker-login.sh will ask for it"
fi

case "${TOOLSET}" in
  full|minimal) ;;
  *) die "toolset must be 'full' or 'minimal', got '${TOOLSET}'" ;;
esac

if is_interactive && [ "${ASSUME_YES}" != "1" ]; then
  printf 'Write %s\n  image=%s version=%s revision=%s toolset=%s platforms=%s\n' \
    "${OUTPUT}" "${IMAGE}" "${VERSION}" "${REVISION:-next}" "${TOOLSET}" "${PLATFORMS}"
  read -r -p "Continue? [y/N]: " answer || true
  case "${answer}" in
    [Yy]*) ;;
    *) exit 1 ;;
  esac
fi

if [ -e "${OUTPUT}" ] && [ "${FORCE}" != "1" ] && [ "${DRY_RUN}" != "1" ]; then
  die "${OUTPUT} already exists; pass --force to overwrite"
fi

set_line() {
  local key="$1" value="$2" line out=""
  while IFS= read -r line; do
    case "${line}" in
      "${key}="*) line="${key}=$(sq "${value}")" ;;
    esac
    out+="${line}"$'\n'
  done <<< "${content}"
  content="${out%$'\n'}"
}

content="$(cat "${TEMPLATE}")"
set_line DOCKERHUB_USERNAME "${USERNAME}"
set_line DOCKERHUB_TOKEN "${TOKEN}"
set_line DSH_IMAGE "${IMAGE}"
set_line DSH_VERSION "${VERSION}"
set_line DSH_REVISION "${REVISION}"
set_line DSH_TOOLSET "${TOOLSET}"
set_line DSH_PLATFORMS "${PLATFORMS}"
set_line DSH_EXTRA_APT_PACKAGES "${EXTRA_APT_PACKAGES}"

if [ "${DRY_RUN}" = "1" ]; then
  if [ -n "${TOKEN}" ]; then
    content="${content//$(sq "${TOKEN}")/$(sq "<redacted>")}"
  fi
  printf '%s\n' "${content}"
  exit 0
fi

umask 077
mkdir -p "$(dirname "${OUTPUT}")"
printf '%s\n' "${content}" > "${OUTPUT}"
chmod 600 "${OUTPUT}"
info "written: ${OUTPUT}"
info "next: release/scripts/docker-login.sh && release/scripts/build.sh"

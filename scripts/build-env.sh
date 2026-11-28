#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "${SCRIPT_DIR}")"
TEMPLATE="${ROOT_DIR}/templates/build.env.example"
OUTPUT="${ROOT_DIR}/build.env"
IMAGE="${DSH_IMAGE:-muryginds/dsh}"
VERSION="${DSH_VERSION:-latest}"
TOOLSET="${DSH_TOOLSET:-full}"
PLATFORMS="${DSH_PLATFORMS:-linux/amd64}"
REVISION="${DSH_REVISION:-}"
EXTRA_APT_PACKAGES="${DSH_EXTRA_APT_PACKAGES:-}"
NODE_IMAGE="${DSH_NODE_IMAGE:-node:24-bookworm-slim}"
NPM_REGISTRY="${DSH_NPM_REGISTRY:-https://registry.npmjs.org/}"
BUILDER="${DSH_BUILDER:-dsh-builder}"
USERNAME="${DOCKERHUB_USERNAME:-}"
TOKEN="${DOCKERHUB_TOKEN:-}"
FORCE=0
ASSUME_YES=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: scripts/build-env.sh [options]

Create build.env for scripts/build.sh, scripts/publish.sh and
scripts/docker-login.sh: image name, dsh release, toolset, platforms and
Docker Hub credentials.

Options:
  --image <namespace/name>      default: muryginds/dsh
  --version <version|dist-tag>  default: latest
  --toolset <full|minimal>      default: full
  --platforms <list>            default: linux/amd64
  --revision <n>                default: empty (next free on publish)
  --extra-packages <list>       space-separated apt packages
  --node-image <image>          default: node:24-bookworm-slim
  --npm-registry <url>          default: https://registry.npmjs.org/
  --builder <name>              default: dsh-builder
  --username <user>             Docker Hub username
  --token <token>               Docker Hub access token (prefer the prompt)
  --output <file>               default: build.env
  --force                       overwrite an existing file
  --yes, -y                     do not ask
  --dry-run                     print the file with the token hidden
  -h, --help

The file is written with mode 600 and is gitignored. scripts/docker-login.sh
reads it and runs docker login with the token.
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
    --image|--version|--toolset|--platforms|--revision|--extra-packages|--node-image|--npm-registry|--builder|--username|--token|--output)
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
    --toolset) TOOLSET="${val}" ;;
    --platforms) PLATFORMS="${val}" ;;
    --revision) REVISION="${val}" ;;
    --extra-packages) EXTRA_APT_PACKAGES="${val}" ;;
    --node-image) NODE_IMAGE="${val}" ;;
    --npm-registry) NPM_REGISTRY="${val}" ;;
    --builder) BUILDER="${val}" ;;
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
ask TOOLSET "toolset: full or minimal" "full"
ask PLATFORMS "platforms (comma-separated)" "linux/amd64"
ask REVISION "image revision (r<N>, empty = next free)" ""
ask EXTRA_APT_PACKAGES "extra apt packages (space-separated, empty = none)" ""
ask USERNAME "Docker Hub username" ""
if [ -z "${TOKEN}" ] && is_interactive && [ "${ASSUME_YES}" != "1" ]; then
  TOKEN="$(read_secret "Docker Hub access token (input hidden, empty = docker login later): ")"
fi
if [ -z "${USERNAME}" ]; then
  warn "Docker Hub username is empty; scripts/docker-login.sh will ask for it"
fi

case "${TOOLSET}" in
  full|minimal) ;;
  *) die "toolset must be 'full' or 'minimal', got '${TOOLSET}'" ;;
esac

if is_interactive && [ "${ASSUME_YES}" != "1" ]; then
  printf 'Write %s\n  image=%s version=%s toolset=%s platforms=%s\n' \
    "${OUTPUT}" "${IMAGE}" "${VERSION}" "${TOOLSET}" "${PLATFORMS}"
  read -r -p "Continue? [y/N]: " answer || true
  case "${answer}" in
    [Yy]*) ;;
    *) exit 1 ;;
  esac
fi

if [ -e "${OUTPUT}" ] && [ "${FORCE}" != "1" ] && [ "${DRY_RUN}" != "1" ]; then
  die "${OUTPUT} already exists; pass --force to overwrite"
fi

content="$(cat "${TEMPLATE}")"
content="${content//\{\{DSH_IMAGE\}\}/$(sq "${IMAGE}")}"
content="${content//\{\{DSH_VERSION\}\}/$(sq "${VERSION}")}"
content="${content//\{\{DSH_TOOLSET\}\}/$(sq "${TOOLSET}")}"
content="${content//\{\{DSH_PLATFORMS\}\}/$(sq "${PLATFORMS}")}"
content="${content//\{\{DSH_REVISION\}\}/$(sq "${REVISION}")}"
content="${content//\{\{DSH_EXTRA_APT_PACKAGES\}\}/$(sq "${EXTRA_APT_PACKAGES}")}"
content="${content//\{\{DSH_NODE_IMAGE\}\}/$(sq "${NODE_IMAGE}")}"
content="${content//\{\{DSH_NPM_REGISTRY\}\}/$(sq "${NPM_REGISTRY}")}"
content="${content//\{\{DSH_BUILDER\}\}/$(sq "${BUILDER}")}"
content="${content//\{\{DOCKERHUB_USERNAME\}\}/$(sq "${USERNAME}")}"
content="${content//\{\{DOCKERHUB_TOKEN\}\}/$(sq "${TOKEN}")}"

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
info "next: scripts/docker-login.sh && scripts/build.sh"

#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

DEPLOY_DIR="${DEPLOY_DIR:-${ROOT_DIR}/deploy}"
DSH_IMAGE="${DSH_IMAGE:-muryginds/dsh}"
DSH_TAG="${DSH_TAG:-latest}"
DSH_HOST_PORT="${DSH_HOST_PORT:-3080}"
DSH_WORKSPACE="${DSH_WORKSPACE:-./workspace}"
ORG_PROXY_BASE_URL="${ORG_PROXY_BASE_URL:-}"
ORG_PROXY_API_KEY="${ORG_PROXY_API_KEY:-}"
MODEL_ID="${MODEL_ID:-}"
MODEL_NAME="${MODEL_NAME:-}"
CONTEXT_WINDOW="${CONTEXT_WINDOW:-128000}"
MAX_TOKENS="${MAX_TOKENS:-8192}"
ASSUME_YES=0

usage() {
  cat <<'EOF'
Usage: scripts/deploy-init.sh [options]

Create a deployment directory with .env, docker-compose.yml, cordis.patch.yml
and README.md from templates/. The proxy address and token stay in .env; the
patch reads them through !!js and apiKeyEnv.

Options:
  --dir <path>                  default: <repo>/deploy
  --image <namespace/name>      default: muryginds/dsh
  --tag <tag>                   default: latest
  --port <n>                    default: 3080
  --workspace <path>            default: ./workspace
  --proxy-url <url>             OpenAI-compatible base URL
  --api-key <key>               proxy token (prefer the prompt)
  --model <id>                  model id served by the proxy
  --model-name <name>           display name; default: model id
  --context-window <n>          default: 128000
  --max-tokens <n>              default: 8192
  --force                       overwrite existing files
  --yes, -y                     do not ask
  --dry-run                     print the paths without writing
  -h, --help
EOF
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
    --dir|--image|--tag|--port|--workspace|--proxy-url|--api-key|--model|--model-name|--context-window|--max-tokens)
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
    --dir) DEPLOY_DIR="${val}" ;;
    --image) DSH_IMAGE="${val}" ;;
    --tag) DSH_TAG="${val}" ;;
    --port) DSH_HOST_PORT="${val}" ;;
    --workspace) DSH_WORKSPACE="${val}" ;;
    --proxy-url) ORG_PROXY_BASE_URL="${val}" ;;
    --api-key) ORG_PROXY_API_KEY="${val}" ;;
    --model) MODEL_ID="${val}" ;;
    --model-name) MODEL_NAME="${val}" ;;
    --context-window) CONTEXT_WINDOW="${val}" ;;
    --max-tokens) MAX_TOKENS="${val}" ;;
  esac
done

ask ORG_PROXY_BASE_URL "OpenAI-compatible proxy (baseURL without /chat/completions)" ""
ask MODEL_ID "model id served by the proxy" "deepseek-chat"
ask MODEL_NAME "model display name" "${MODEL_ID}"
ask CONTEXT_WINDOW "model context window" "128000"
ask MAX_TOKENS "max output tokens" "8192"
ask DSH_IMAGE "image (namespace/name)" "muryginds/dsh"
ask DSH_TAG "image tag" "latest"
ask DSH_HOST_PORT "host port" "3080"
ask DSH_WORKSPACE "workspace directory" "./workspace"
if [ -z "${ORG_PROXY_API_KEY}" ] && is_interactive && [ "${ASSUME_YES}" != "1" ]; then
  ORG_PROXY_API_KEY="$(read_secret "Proxy API token (input hidden): ")"
fi

[ -n "${ORG_PROXY_BASE_URL}" ] || die "proxy URL is required (--proxy-url)"
[ -n "${ORG_PROXY_API_KEY}" ] || die "proxy API key is required (--api-key or the prompt)"
[ -n "${MODEL_ID}" ] || die "model id is required (--model)"
[ -n "${MODEL_NAME}" ] || MODEL_NAME="${MODEL_ID}"

ORG_PROXY_BASE_URL="${ORG_PROXY_BASE_URL%/}"
case "${ORG_PROXY_BASE_URL}" in
  http://*|https://*) ;;
  *) die "proxy URL must start with http:// or https://, got '${ORG_PROXY_BASE_URL}'" ;;
esac
case "${ORG_PROXY_BASE_URL}" in
  *[[:space:]]*|*\'*|*\"*|*'#'*|*'?'*)
    die "proxy URL must not contain spaces, quotes, '#' or '?'"
    ;;
esac
case "${DSH_IMAGE}" in
  */*) ;;
  *) die "image must look like namespace/name, got '${DSH_IMAGE}'" ;;
esac
case "${DSH_IMAGE}" in
  *[!a-z0-9._/-]*|*:*|*@*)
    die "image must be lowercase namespace/name without a tag or digest"
    ;;
esac
case "${DSH_TAG}" in
  ""|*[!A-Za-z0-9._-]*) die "tag must be a Docker tag, got '${DSH_TAG}'" ;;
esac
case "${DSH_HOST_PORT}" in
  ""|*[!0-9]*) die "port must be a number, got '${DSH_HOST_PORT}'" ;;
esac
if [ "${DSH_HOST_PORT}" -lt 1 ] || [ "${DSH_HOST_PORT}" -gt 65535 ]; then
  die "port must be between 1 and 65535"
fi
case "${CONTEXT_WINDOW}" in
  ""|*[!0-9]*) die "context window must be a positive integer, got '${CONTEXT_WINDOW}'" ;;
esac
case "${MAX_TOKENS}" in
  ""|*[!0-9]*) die "max tokens must be a positive integer, got '${MAX_TOKENS}'" ;;
esac
if [ "${MAX_TOKENS}" -ge "${CONTEXT_WINDOW}" ]; then
  die "max tokens must be less than the context window"
fi
check_plain "${MODEL_ID}" "model id"
check_plain "${MODEL_NAME}" "model name"
check_plain "${DSH_WORKSPACE}" "workspace"

if [ "${DRY_RUN}" != "1" ]; then
  mkdir -p "${DEPLOY_DIR}"
fi

if [ -e "${DEPLOY_DIR}/cordis.patch.yml" ] && [ "${FORCE}" != "1" ] && [ "${DRY_RUN}" != "1" ]; then
  warn "existing cordis.patch.yml is kept; pass --force to apply the model from this run"
fi

export DEPLOY_DIR FORCE DRY_RUN
export ORG_PROXY_API_KEY ORG_PROXY_BASE_URL DSH_IMAGE DSH_TAG DSH_HOST_PORT DSH_WORKSPACE
export MODEL_ID MODEL_NAME CONTEXT_WINDOW MAX_TOKENS

PART_ARGS=()
if [ "${FORCE}" = "1" ]; then
  PART_ARGS+=(--force)
fi
if [ "${DRY_RUN}" = "1" ]; then
  PART_ARGS+=(--dry-run)
fi

"${SCRIPT_DIR}/deploy-env.sh" --dir "${DEPLOY_DIR}" ${PART_ARGS[@]+"${PART_ARGS[@]}"}
"${SCRIPT_DIR}/deploy-compose.sh" --dir "${DEPLOY_DIR}" ${PART_ARGS[@]+"${PART_ARGS[@]}"}
"${SCRIPT_DIR}/deploy-patch.sh" --dir "${DEPLOY_DIR}" ${PART_ARGS[@]+"${PART_ARGS[@]}"}

content="$(render deploy-README.md)"
content="${content//\{\{DSH_IMAGE\}\}/${DSH_IMAGE}}"
content="${content//\{\{DSH_TAG\}\}/${DSH_TAG}}"
content="${content//\{\{DSH_HOST_PORT\}\}/${DSH_HOST_PORT}}"
content="${content//\{\{DSH_WORKSPACE\}\}/${DSH_WORKSPACE}}"
content="${content//\{\{MODEL_ID\}\}/${MODEL_ID}}"
content="${content//\{\{MODEL_NAME\}\}/${MODEL_NAME}}"
write_file "${DEPLOY_DIR}/README.md" "${content}"

if [ "${DRY_RUN}" != "1" ]; then
  info ""
  info "ready: ${DEPLOY_DIR}"
  info "next:"
  info "  cd ${DEPLOY_DIR}"
  info "  docker compose up -d"
  info "  docker compose logs -f dsh"
fi

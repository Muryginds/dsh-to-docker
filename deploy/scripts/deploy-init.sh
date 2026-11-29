#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

usage() {
  cat <<'EOF'
Usage: deploy/scripts/deploy-init.sh [--dir <path>] [--env <file>] [--force] [--dry-run]

Create local/deploy with .env, docker-compose.yml and cordis.patch.yml from
deploy/templates. Values come from deploy/env. If deploy/env is missing, the
script copies deploy/env.example there and asks you to fill the required fields.

Options:
  --dir <path>     default: local/deploy
  --env <file>     default: deploy/env
  --force          overwrite existing files
  --dry-run        print the paths without writing
  -h, --help
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir)
      [ "$#" -ge 2 ] || die "--dir requires a value"
      DEPLOY_DIR="$2"
      shift 2
      ;;
    --dir=*)
      DEPLOY_DIR="${1#*=}"
      shift
      ;;
    --env)
      [ "$#" -ge 2 ] || die "--env requires a value"
      ENV_FILE="$2"
      shift 2
      ;;
    --env=*)
      ENV_FILE="${1#*=}"
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1 (see --help)"
      ;;
  esac
done

if [ ! -f "${ENV_FILE}" ]; then
  if [ "${DRY_RUN}" = "1" ]; then
    info "would create: ${ENV_FILE}"
    exit 0
  fi
  mkdir -p "$(dirname "${ENV_FILE}")"
  cp "${SCENARIO_DIR}/env.example" "${ENV_FILE}"
  chmod 600 "${ENV_FILE}"
  info "created: ${ENV_FILE}"
  info "fill the required fields (LLM_PROVIDER_BASE_URL, LLM_PROVIDER_API_KEY, MODEL_ID, DSH_WORKSPACE) and run again"
  exit 0
fi

load_env

for var in LLM_PROVIDER_BASE_URL LLM_PROVIDER_API_KEY MODEL_ID DSH_WORKSPACE; do
  require_value "${var}" "set ${var} in ${ENV_FILE}"
done

case "${DSH_WORKSPACE}" in
  /*) ;;
  *) die "DSH_WORKSPACE must be an absolute host path, got '${DSH_WORKSPACE}'" ;;
esac

if [ "${DRY_RUN}" != "1" ]; then
  mkdir -p "${DEPLOY_DIR}" "${DSH_WORKSPACE}"
fi

if [ -e "${DEPLOY_DIR}/cordis.patch.yml" ] && [ "${FORCE}" != "1" ]; then
  if grep -q 'ORG_PROXY\|org-proxy\|!!js' "${DEPLOY_DIR}/cordis.patch.yml"; then
    warn "existing cordis.patch.yml uses the old provider names; pass --force to regenerate it"
  fi
fi

PART_ARGS=()
if [ "${FORCE}" = "1" ]; then
  PART_ARGS+=(--force)
fi
if [ "${DRY_RUN}" = "1" ]; then
  PART_ARGS+=(--dry-run)
fi

"${SCRIPT_DIR}/deploy-env.sh" --dir "${DEPLOY_DIR}" --env "${ENV_FILE}" ${PART_ARGS[@]+"${PART_ARGS[@]}"}
"${SCRIPT_DIR}/deploy-compose.sh" --dir "${DEPLOY_DIR}" --env "${ENV_FILE}" ${PART_ARGS[@]+"${PART_ARGS[@]}"}
"${SCRIPT_DIR}/deploy-patch.sh" --dir "${DEPLOY_DIR}" --env "${ENV_FILE}" ${PART_ARGS[@]+"${PART_ARGS[@]}"}

if [ "${DRY_RUN}" != "1" ]; then
  info ""
  info "ready: ${DEPLOY_DIR}"
  info "next:"
  info "  deploy/scripts/deploy-up.sh --dir ${DEPLOY_DIR}"
  info "  cd ${DEPLOY_DIR} && docker compose logs -f dsh"
fi

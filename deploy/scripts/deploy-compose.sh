#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/deploy-common.sh"

usage() {
  cat <<'EOF'
Usage: deploy/scripts/deploy-compose.sh [--dir <path>] [--env <file>] [--force] [--dry-run]

Write <dir>/docker-compose.yml from deploy/templates/docker-compose.yml. The
compose file reads the image, tag, port and workspace from <dir>/.env. Normally
called by deploy/scripts/deploy-init.sh.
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

load_env
content="$(render docker-compose.yml)"
write_file "${DEPLOY_DIR}/docker-compose.yml" "${content}" 644

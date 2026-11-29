#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCENARIO_DIR="$(dirname "${SCRIPT_DIR}")"
RELEASE_ENV="${DSH_RELEASE_ENV:-${SCENARIO_DIR}/env}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: release/scripts/docker-login.sh [--dry-run]

Log in to Docker Hub with DOCKERHUB_USERNAME and DOCKERHUB_TOKEN from release/env
(created by release/scripts/release-env.sh). The token is passed on stdin, never
on the command line. If the token is empty, docker login asks for the password.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown option: %s\n' "$1" >&2
      exit 1
      ;;
  esac
done

if [ -f "${RELEASE_ENV}" ]; then
  . "${RELEASE_ENV}"
fi

USERNAME="${DOCKERHUB_USERNAME:-}"
TOKEN="${DOCKERHUB_TOKEN:-}"

if [ -z "${USERNAME}" ]; then
  if [ "${DRY_RUN}" = "1" ]; then
    printf 'docker login (interactive)\n'
    exit 0
  fi
  exec docker login
fi

if [ -z "${TOKEN}" ]; then
  if [ "${DRY_RUN}" = "1" ]; then
    printf 'docker login -u %q (password prompt)\n' "${USERNAME}"
    exit 0
  fi
  exec docker login -u "${USERNAME}"
fi

if [ "${DRY_RUN}" = "1" ]; then
  printf 'docker login -u %q --password-stdin  # token from release/env\n' "${USERNAME}"
  exit 0
fi

printf '%s\n' "${TOKEN}" | docker login -u "${USERNAME}" --password-stdin

# AGENTS.md

## Repo

Packaging of npm `@deepseek-ai/dsh` as a Docker image. Upstream: https://github.com/deepseek-ai/deepseek-harness. No app code or `node_modules` here.

Two paths:

1. `release/` — build and publish: `release-env.sh` → `docker-login.sh` → `build.sh` → `publish.sh`.
2. `deploy/` — local workstation deployment: `deploy-init.sh` renders templates into `local/deploy/`.

`release/env`, `deploy/env` and `local/` are gitignored. Keep secrets out of tracked files.

## Verify

- `tests/verify.sh`: bash syntax, ShellCheck when installed, release/deploy dry-runs, generated-file checks, Compose config when available, entrypoint mocks, validation paths.
- CI builds `full`/`minimal`, runs `tests/runtime-smoke.sh <image>` and `tests/deploy-smoke.sh <image>` for `full`; never publishes.
- With Docker: `release/scripts/build.sh --version <v>` loads image and runs `docker run --rm <image> --version`. On Apple Silicon add `--platforms linux/arm64`.
- Inspect image with `--entrypoint sh`; entrypoint forwards other commands to dsh.
- Runtime check: `docker run -d -p 127.0.0.1::3080 -v <vol>:/data <image>`, wait for `token=`, curl with cookie jar.
- Never run `publish.sh` without `--dry-run` as a test.
- Upstream is developer preview: confirm flags/env/config ids against installed version before changing entrypoint/templates.

## Constraints

- Scripts target macOS bash 3.2 and WSL bash 5: no associative arrays, `mapfile`, `${var,,}`, `local -n`; guard empty arrays under `set -u`.
- Shell scripts carry no comments; user-facing text lives in `--help`, READMEs and env templates.
- `.gitattributes` forces LF; scripts stay executable. `.dockerignore` is an allowlist: new build inputs must be added.
- Dockerfile regenerates bin symlinks from package `bin` fields and overwrites Corepack pnpm shims. Do not strip dsh npm payload; `dsh-doc` reads installed source.
- `dsh web --host` rejects wildcard addresses; entrypoint detects container IP. `--no-open` is mandatory. Local-only image rejects `DSH_HOST`, `DSH_PUBLIC_URL`, `DSH_TRUSTED_HOSTS`, `DSH_TLS_*`, `DSH_EXTRA_ARGS`.
- Entrypoint validates port/profile/permission/sandbox inputs, fails on unwritable state dirs, probes bwrap/Landlock. Without a working sandbox and explicit mode it falls back to `danger-full-access` with warning. `DSH_REQUIRE_SANDBOX=1` refuses fallback and explicit `danger-full-access`.
- Empty `DSH_PERMISSION_MODE` is unset because dsh rejects it. Modes: `read-only`, `workspace-write`, `danger-full-access`.
- Deployment patch uses literal `baseURL` and `apiKeyEnv: LLM_PROVIDER_API_KEY`; no `!!js`.
- `deploy-env.sh` writes `.env` mode 600; Compose and patch mode 644 so container user can read bind-mounted patch. Compose has no fixed `container_name`, publishes only `127.0.0.1:${DSH_HOST_PORT}:${DSH_HOST_PORT}`, and injects `DSH_PORT=${DSH_HOST_PORT}` via `environment` so shell overrides and stale `.env` cannot split host/container ports. `deploy-up.sh --project-name` isolates projects, rejects empty names, and prints manual Compose hints with `-p`; docs require the same project name for `logs`, `down`, `exec`.
- Release tag scheme: immutable `<version>[-<toolset>]-r<N>`, moving aliases, `--overwrite` for existing revision, `--allow-dirty` for dirty tree, `VCS_REF` OCI label. Multi-platform push needs `docker-container` buildx builder.
- READMEs and env templates are Russian; script output English. Dockerfile pins dsh `0.2.2-rc.5`, pnpm `11.29.0`, node digest. Deploy default image tag `0.2.2-rc.5-r2` predates the local-only entrypoint; docs must keep that caveat until a newer image is published. Healthcheck uses anonymous `/favicon.svg` with `curl --fail`.

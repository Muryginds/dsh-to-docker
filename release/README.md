# Сборка и публикация

Собирает Docker-образ [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness) из npm-пакета `@deepseek-ai/dsh` и публикует его в Docker Hub. Исходники dsh в репозитории отсутствуют.

## Требования

- Docker с buildx;
- Docker Compose v2 для проверок развёртывания;
- `bash`, `curl`, `git`; `python3` для `tests/verify.sh`;
- аккаунт Docker Hub и access token Read & Write только для публикации;
- доступ к npm-реестру, по умолчанию `https://registry.npmjs.org/`.

## Быстрый старт

Справочник переменных — [env.example](env.example). Файл `release/env` создаётся с правами `600` и игнорируется git.

```sh
release/scripts/release-env.sh
$EDITOR release/env
release/scripts/docker-login.sh
release/scripts/build.sh
release/scripts/publish.sh
```

`release-env.sh` спрашивает недостающие значения и проверяет их. `docker-login.sh` передаёт токен через stdin. Без терминала используйте `--yes`, для проверки команд — `--dry-run`.

## Сборочные аргументы

| Аргумент Dockerfile | Назначение |
|---|---|
| `NODE_IMAGE` | базовый образ; по умолчанию закреплён тегом и digest |
| `DSH_VERSION` | точная версия npm-пакета dsh |
| `PNPM_VERSION` | версия pnpm для установки плагинов внутри контейнера |
| `TOOLSET` | `full` или `minimal`: runtime-инструменты агента |
| `EXTRA_APT_PACKAGES` | дополнительные apt-пакеты через пробел |
| `VCS_REF` | git-коммит для OCI-метки revision |

Базовый образ, npm-реестр и buildx-builder переопределяются флагами:

```sh
release/scripts/build.sh --node-image node:24-bookworm-slim --npm-registry https://registry.npmjs.org/ --builder dsh-builder
```

Переопределение `--node-image` без digest снимает фиксацию базового образа. После обновления digest повторяйте сборку и runtime smoke для обеих архитектур.

Текущий проверенный dsh `0.2.2-rc.5` требует Node.js `>=24.9.0` и использует готовые платформенные пакеты нативных модулей. Отдельная стадия с компиляторами сейчас не нужна; `node:alpine` не используется. Если будущая версия dsh потребует сборки нативного модуля при установке, добавьте build-зависимости в стадию установки и повторите smoke-тесты.

## Публикация

Каждая публикация создаёт неизменяемый тег `<версия>[-<toolset>]-r<N>` и переводит на него подвижные алиасы. Для `minimal` добавляется суффикс `-minimal`.

- существующий `-r<N>` не перезаписывается без `--overwrite`;
- публикация из незакоммиченного дерева требует `--allow-dirty`;
- `org.opencontainers.image.revision` хранит git-коммит сборки;
- мультиархитектурная сборка создаёт builder `dsh-builder`, не меняя builder по умолчанию.

```sh
release/scripts/publish.sh --platforms linux/amd64,linux/arm64 --yes
docker buildx imagetools inspect muryginds/dsh:<версия>-r<N>
```

Не запускайте `publish.sh` без `--dry-run` в качестве теста: с `--yes --allow-dirty` он может выполнить push.

## Проверка

```sh
tests/verify.sh
tests/runtime-smoke.sh <образ>
tests/deploy-smoke.sh <образ>
```

CI собирает `full` и `minimal`, проверяет версию, непривилегированного пользователя, генерацию Compose, runtime Web UI и локальное Compose-развёртывание. Публикация в реестр в CI не выполняется.

С Docker локально:

```sh
release/scripts/build.sh --version <точная-версия> --platforms linux/amd64
docker run --rm <образ> --version
docker run --rm <образ> --profile web --dump-default-config
```

На Apple Silicon используйте `--platforms linux/arm64`. Entrypoint передаёт команды вроде `--version` напрямую в dsh; для shell внутри образа нужен `--entrypoint sh`.

## Диагностика

| Симптом | Действие |
|---|---|
| `Docker Hub credentials not found` | выполнить `docker-login.sh` или `docker login` |
| `the git working tree ... has uncommitted changes` | закоммитить изменения или использовать `--allow-dirty` осознанно |
| `...-r<N> already exists` | выбрать новый номер revision; `--overwrite` использовать осознанно |
| `toolset must be 'full' or 'minimal'` | исправить `DSH_TOOLSET` |
| `platforms must be linux/<arch>` | исправить `DSH_PLATFORMS` |
| Ошибка нативного модуля после bump | сверить engines, install-скрипты и платформенные пакеты новой версии dsh |

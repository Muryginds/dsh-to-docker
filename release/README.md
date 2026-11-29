# Сборка и публикация

Собирает Docker-образ [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness) из npm-пакета `@deepseek-ai/dsh` и публикует его в Docker Hub. Исходники dsh в репозитории отсутствуют.

## Требования

- Docker с buildx и Docker Compose v2.24.4+ для проверок развёртывания;
- `bash`, `curl`, `git`; `python3` и `docker compose` для локального `tests/verify.sh`;
- аккаунт Docker Hub и access token с правами Read & Write только для публикации;
- доступ к npm-реестру, по умолчанию `https://registry.npmjs.org/`.

## Файлы и быстрый старт

Единственный справочник входных переменных — [env.example](env.example). Файл `release/env` создаётся из шаблона с правами `600` и игнорируется git.

```sh
release/scripts/release-env.sh
$EDITOR release/env
release/scripts/docker-login.sh
release/scripts/build.sh
release/scripts/publish.sh
```

`release-env.sh` спрашивает недостающие значения и проверяет их. `docker-login.sh` передаёт токен через stdin. Без терминала используйте `--yes`, а для проверки команд — `--dry-run`.

## Версии и сборочные аргументы

Прямая сборка Dockerfile по умолчанию использует точную версию dsh, точную версию pnpm и digest базового образа. Скрипты release принимают dist-tag `latest`, но резолвят его в точную npm-версию до сборки и записывают её в теги/метки образа.

| Аргумент Dockerfile | Назначение |
|---|---|
| `NODE_IMAGE` | базовый образ; значение по умолчанию закреплено тегом и digest |
| `DSH_VERSION` | точная версия npm-пакета dsh |
| `PNPM_VERSION` | версия pnpm для установки плагинов внутри контейнера |
| `TOOLSET` | `full` или `minimal`: инструменты, доступные агенту в runtime |
| `EXTRA_APT_PACKAGES` | дополнительные apt-пакеты через пробел |
| `VCS_REF` | git-коммит для OCI-метки revision |

Базовый образ, npm-реестр и buildx-builder не входят в `release/env`; переопределяйте их флагами:

```sh
release/scripts/build.sh --node-image node:24-bookworm-slim --npm-registry https://registry.npmjs.org/ --builder dsh-builder
```

Переопределение `--node-image` без digest снимает фиксацию базового образа. После обновления digest повторяйте сборку и runtime smoke для обеих архитектур.

### Нативные зависимости

Текущий проверенный dsh `0.2.2-rc.5` требует Node.js `>=24.9.0` и использует готовые платформенные пакеты нативных модулей; npm в базовом образе пропускает install-скрипты. Поэтому отдельная стадия с компиляторами сейчас не нужна, а `node:alpine` не используется.

`TOOLSET=full` добавляет инструменты в финальный образ для агента и разработки плагинов, но не устанавливает компиляторы в стадию `deps`. Если будущая версия dsh потребует сборки нативного модуля во время установки, добавьте build-зависимости именно в стадию установки и повторите smoke-тесты; не считайте `TOOLSET=full` автоматическим решением такой ошибки.

## Публикация

Каждая публикация создаёт неизменяемый тег `<версия>[-<toolset>]-r<N>` и переводит на него подвижные алиасы: `<версия>[-<toolset>]` и npm dist-tags, указывающие на эту версию. Для `minimal` добавляется суффикс `-minimal`.

- существующий `-r<N>` не перезаписывается без `--overwrite`;
- публикация из незакоммиченного дерева требует `--allow-dirty`;
- `org.opencontainers.image.revision` хранит git-коммит сборки;
- мультиархитектурная сборка создаёт builder `dsh-builder`, не меняя builder по умолчанию.

```sh
release/scripts/publish.sh --platforms linux/amd64,linux/arm64 --yes
docker buildx imagetools inspect muryginds/dsh:<версия>-r<N>
```

Никогда не запускайте `publish.sh` без `--dry-run` в качестве теста: с `--yes --allow-dirty` он может выполнить push.

## Проверка

Локальные статические проверки и dry-run:

```sh
tests/verify.sh
shellcheck -x -S warning -e SC1090 -e SC1091 -e SC2034 docker-entrypoint.sh release/scripts/*.sh deploy/scripts/*.sh tests/*.sh
```

CI собирает образ для `full` и `minimal`, проверяет `dsh --version`, непривилегированного пользователя, генерацию Compose и runtime Web UI: запуск, токен, cookie и запрет foreign `Host` для API. Публикация в реестр в CI не выполняется.

С Docker локально:

```sh
release/scripts/build.sh --version <точная-версия> --platforms linux/amd64
docker run --rm <образ> --version
docker run --rm <образ> --profile web --dump-default-config
```

На Apple Silicon используйте `--platforms linux/arm64` для нативной сборки. Entrypoint передаёт команды вроде `--version` напрямую в dsh; для shell внутри образа нужен `--entrypoint sh`.

## Диагностика

| Симптом | Что сделать |
|---|---|
| `Docker Hub credentials not found` | `release/scripts/docker-login.sh` или `docker login` |
| `the git working tree ... has uncommitted changes` | закоммитить изменения или использовать `--allow-dirty` только для осознанной dirty-сборки |
| `...-r<N> already exists` | выбрать новый номер revision; `--overwrite` использовать только осознанно |
| `toolset must be 'full' or 'minimal'` | исправить `DSH_TOOLSET` в `release/env` |
| `platforms must be linux/<arch>` | исправить `DSH_PLATFORMS` в `release/env` |
| Ошибка нативного модуля после bump | сверить engines, install-скрипты и платформенные пакеты новой версии dsh |

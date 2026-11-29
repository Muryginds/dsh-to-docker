# Сценарий: сборка и публикация

Собирает Docker-образ [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness) из npm-пакета `@deepseek-ai/dsh` и публикует его в Docker Hub. Исходники dsh в репозитории отсутствуют — здесь только упаковка.

## Требования

- Docker с buildx;
- `curl`, `git`;
- аккаунт Docker Hub и access token с правами Read & Write;
- доступ к npm-реестру (по умолчанию `https://registry.npmjs.org/`).

## Файлы

| Файл | Назначение |
|---|---|
| `env.example` | шаблон входных переменных |
| `env` | фактические переменные; создаётся из шаблона, в git не попадает |
| `scripts/release-env.sh` | создаёт `env`, проверяет обязательные поля |
| `scripts/docker-login.sh` | вход в Docker Hub по токену из `env` |
| `scripts/build.sh` | локальная сборка (`--load`) и проверка `dsh --version` |
| `scripts/publish.sh` | сборка и push: неизменяемый `-r<N>` плюс алиасы |
| `scripts/common.sh` | общая библиотека для скриптов |

## Быстрый старт

```sh
release/scripts/release-env.sh
$EDITOR release/env
release/scripts/docker-login.sh
release/scripts/build.sh
release/scripts/publish.sh
```

`release-env.sh` создаст `release/env` из шаблона, спросит недостающие обязательные поля и проверит значения. Файл получает права `600`.

## Переменные

| Переменная | Обязательна | По умолчанию | Назначение |
|---|---|---|---|
| `DOCKERHUB_USERNAME` | для публикации | — | логин Docker Hub |
| `DOCKERHUB_TOKEN` | для публикации | — | access token Docker Hub |
| `DSH_IMAGE` | нет | `muryginds/dsh` | имя образа без тега |
| `DSH_VERSION` | нет | `latest` | dist-tag npm или точная версия dsh |
| `DSH_REVISION` | нет | пусто | номер сборки `-r<N>`; пусто — следующий свободный |
| `DSH_TOOLSET` | нет | `full` | `full` или `minimal` |
| `DSH_PLATFORMS` | нет | `linux/amd64` | платформы через запятую |
| `DSH_EXTRA_APT_PACKAGES` | нет | пусто | дополнительные apt-пакеты через пробел |

Базовый образ, npm-реестр и buildx-builder в `env` не выносятся. При необходимости переопределяйте флагами:

```sh
release/scripts/build.sh --node-image node:24-bookworm-slim --npm-registry https://registry.npmjs.org/ --builder dsh-builder
```

## Публикация

Каждая публикация создаёт **неизменяемый** тег `<версия>-r<N>` и переводит на него **подвижные** алиасы — `<версия>` и по тегу на каждый npm dist-tag, который на неё указывает (`latest`, `next`, `alpha`). Для `minimal` добавляется суффикс `-minimal`.

- Существующий `-r<N>` не перезаписывается без `--overwrite`.
- Публикация из незакоммиченного дерева требует `--allow-dirty`.
- Метка `org.opencontainers.image.revision` хранит коммит, из которого собран образ.
- Мультиархитектурная сборка создаёт buildx-builder `dsh-builder` и не меняет builder по умолчанию.

```sh
release/scripts/publish.sh --platforms linux/amd64,linux/arm64 --yes
```

Проверка:

```sh
docker buildx imagetools inspect muryginds/dsh:<версия>-r<N>
```

## Диагностика

| Симптом | Что сделать |
|---|---|
| `Docker Hub credentials not found` | `release/scripts/docker-login.sh` или `docker login` |
| `the git working tree ... has uncommitted changes` | закоммитить изменения или `--allow-dirty` |
| `...-r<N> already exists` | выбрать новый номер или `--overwrite` |
| `toolset must be 'full' or 'minimal'` | исправить `DSH_TOOLSET` в `release/env` |
| `platforms must be linux/<arch>` | исправить `DSH_PLATFORMS` в `release/env` |

# dsh-to-docker

Docker-образ [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness) — Web UI и CLI агентного харнесса DeepSeek в контейнере. Образ собирается из готового npm-пакета `@deepseek-ai/dsh`; здесь только упаковка, исходники dsh в репозитории отсутствуют.

- Образ: [`muryginds/dsh`](https://hub.docker.com/r/muryginds/dsh) — неизменяемые теги `<версия>-r<N>` и подвижные `latest`, `<версия>`; суффикс `-minimal` для облегчённого набора инструментов
- dsh — developer preview: ломающие изменения между версиями возможны, каждая версия образа фиксирует свою версию dsh

## Два сценария

| Сценарий | Команды |
|---|---|
| Собрать образ и опубликовать в Docker Hub | `scripts/build-env.sh` → `scripts/docker-login.sh` → `scripts/build.sh` → `scripts/publish.sh` |
| Развёрнуть образ на рабочей станции | `scripts/deploy-init.sh` → `cd deploy && docker compose up -d` |

Пошаговая инструкция с вопросами, проверками и диагностикой — [docs/USER-GUIDE.md](docs/USER-GUIDE.md).

## Структура

| Путь | Назначение |
|---|---|
| `Dockerfile`, `docker-entrypoint.sh` | сборка образа и entrypoint |
| `scripts/` | сборка, публикация, генерация `build.env`, вход в Docker Hub, генерация развёртывания |
| `templates/` | шаблоны `build.env`, `.env`, `docker-compose.yml`, `cordis.patch.yml`, `README.md` |
| `docs/USER-GUIDE.md` | инструкция пользователя |
| `deploy/` | локальные файлы развёртывания; в git не попадают |

## Быстрый старт: развёртывание

```sh
git clone https://github.com/Muryginds/dsh-to-docker.git
cd dsh-to-docker
scripts/deploy-init.sh
cd deploy
docker compose up -d
docker compose logs -f dsh
```

`deploy-init.sh` спросит адрес прокси, токен, модель, образ, тег, порт и каталог проектов и соберёт в `deploy/` готовый набор: `.env`, `docker-compose.yml`, `cordis.patch.yml`, `README.md`. Адрес прокси и токен остаются в `.env`; патч читает их через `!!js` и `apiKeyEnv`.

## Сборка и публикация

```sh
scripts/build-env.sh      # один раз: build.env с образом, версией, toolset, логином и токеном Docker Hub
scripts/docker-login.sh   # docker login по токену из build.env
scripts/build.sh          # локальная сборка (--load) и проверка dsh --version
scripts/publish.sh        # сборка и push: неизменяемый -r<N> плюс алиасы
```

`build.sh` и `publish.sh` читают `build.env` автоматически; флаги командной строки имеют приоритет. `build.env` получает права `600` и в git не попадает.

| Параметр | Значения | По умолчанию |
|---|---|---|
| `--version` | dist-tag npm (`latest`, `next`, `alpha`) или точная версия | `latest` |
| `--toolset` | `full` (git, python3 + pip, build-essential, …) или `minimal` | `full` |
| `--extra-packages` | дополнительные apt-пакеты через пробел | — |
| `--platforms` | через запятую; локальная сборка — только первая | `linux/amd64` |
| `--image` | `namespace/name` | `muryginds/dsh` |
| `--revision` | номер сборки в теге `<версия>-r<N>` (`publish.sh`) | первый свободный |
| `--overwrite` | разрешить заменить существующий `-r<N>` (`publish.sh`) | — |
| `--allow-dirty` | разрешить публикацию из незакоммиченного дерева (`publish.sh`) | — |

Теги: каждая публикация создаёт **неизменяемый** `<версия>-r<N>` и переводит на него **подвижные** алиасы — `<версия>` и по тегу на каждый npm dist-tag, который на неё указывает (`latest`, `next`, `alpha`). Для `minimal` добавляется суффикс `-minimal`. Метка `org.opencontainers.image.revision` хранит коммит, из которого собран образ. Чтобы получать ровно тот же образ независимо от новых заливок, фиксируйте тег: `DSH_TAG=0.2.2-rc.5-r2`.

Для мультиархитектурной сборки скрипт создаёт buildx-builder `dsh-builder` и не меняет builder по умолчанию. Тот же параметр можно задать переменной окружения `DSH_<ИМЯ>` (`DSH_VERSION`, `DSH_TOOLSET`, `DSH_PLATFORMS`, `DSH_IMAGE`, `DSH_REVISION`, `DSH_EXTRA_APT_PACKAGES`, …).

## Переменные

| Переменная | Где | Назначение |
|---|---|---|
| `DSH_IMAGE`, `DSH_VERSION`, `DSH_TOOLSET`, `DSH_PLATFORMS`, `DSH_REVISION` | `build.env` | что собирать и как тегировать |
| `DSH_EXTRA_APT_PACKAGES`, `DSH_NODE_IMAGE`, `DSH_NPM_REGISTRY`, `DSH_BUILDER` | `build.env` | тонкая настройка сборки |
| `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN` | `build.env` | вход в Docker Hub для публикации |
| `ORG_PROXY_API_KEY`, `ORG_PROXY_BASE_URL` | `deploy/.env` | токен и адрес OpenAI-совместимого прокси |
| `DSH_IMAGE`, `DSH_TAG` | `deploy/.env` | какой образ запускать |
| `DSH_HOST_PORT`, `DSH_WORKSPACE`, `DSH_PUBLIC_URL` | `deploy/.env` | порт на хосте, каталог проектов, ссылка для входа |
| `DSH_PERMISSION_MODE` | `deploy/.env` | режим sandbox; по умолчанию авто-выбор, см. [Sandbox](#sandbox) |

## Sandbox

Новые сессии по умолчанию работают в режиме `workspace-write` (запись только в workspace и временные каталоги). На Linux dsh ищет `bwrap`, затем Landlock и, если не работает ни один, не запускает команды вовсе (`SANDBOX_UNAVAILABLE`). В обычном контейнере Docker Desktop не работает ни один: у виртуальной машины нет Landlock в списке LSM, а `bwrap` нужны привилегии.

Поэтому entrypoint при старте проверяет оба раннера. Если ни один не работает и `DSH_PERMISSION_MODE` не задан, образ включается с `danger-full-access` и пишет предупреждение в лог: команды агента выполняются без дополнительных ограничений, изоляцией служит сам контейнер — монтируйте в него только то, что агент может менять. Варианты:

- `DSH_PERMISSION_MODE=workspace-write` (или `read-only`) — запретить авто-выбор; нужен рабочий sandbox, иначе команды не выполняются;
- `--privileged` у контейнера — включает `bwrap`, режим остаётся `workspace-write` (проверено);
- на Linux-хосте Landlock может работать и без привилегий — зависит от ядра и профиля seccomp; entrypoint увидит это сам.

По умолчанию включена выгрузка session-log в DeepSeek (`DSH_TELEMETRY_MODE=DISABLED` выключает OTel-часть; полная настройка — [SAFETY.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/SAFETY.md) и Settings → General).

## Ссылки

- [Документация dsh](https://deepseek-harness.github.io/deepseek-harness/) · [репозиторий](https://github.com/deepseek-ai/deepseek-harness) · [npm](https://www.npmjs.com/package/@deepseek-ai/dsh)
- [Web UI: настройка моделей, workspace, задачи](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/index.md)
- [Провайдеры и кастомные endpoint'ы](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/providers.md)
- [Reverse proxy и публичный доступ](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/public-deployments.md) · [сетевой прокси](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/network-proxy.md)
- [CLI: профили, флаги, плагины](https://github.com/deepseek-ai/deepseek-harness/blob/master/apps/cli/README.md) · [справочник по командам](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/cli-help.md)
- [Плагины и индексы](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/plugin-market.md) · [Sandbox](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/sandbox/sandbox-local/README.md)
- [SAFETY.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/SAFETY.md)

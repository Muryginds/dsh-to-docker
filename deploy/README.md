# Сценарий: развёртывание и использование

Генерирует набор файлов для запуска образа на рабочей станции: `.env` для Docker Compose, `docker-compose.yml` и `cordis.patch.yml` с провайдером LLM. Адрес и токен провайдера задаются в `deploy/env`, а в патч адрес подставляется буквально.

## Требования

- Docker Desktop с интеграцией WSL или Docker Engine в WSL;
- образ `muryginds/dsh` (или другой, указанный в `deploy/env`);
- адрес OpenAI-совместимого провайдера, токен и id модели;
- каталог проектов в файловой системе WSL (не `/mnt/c`).

## Файлы

| Файл | Назначение |
|---|---|
| `env.example` | шаблон входных переменных для генерации |
| `env` | фактические переменные; создаётся из шаблона, в git не попадает |
| `scripts/deploy-init.sh` | оркестратор: создаёт `env`, вызывает генераторы |
| `scripts/deploy-env.sh` | `local/deploy/.env` из `templates/docker.env.example` |
| `scripts/deploy-compose.sh` | `local/deploy/docker-compose.yml` из шаблона |
| `scripts/deploy-patch.sh` | `local/deploy/cordis.patch.yml` с literal `baseURL` из `env` |
| `scripts/deploy-common.sh` | общая библиотека |
| `templates/docker.env.example` | шаблон `.env`, который читает Docker Compose |
| `templates/docker-compose.yml` | шаблон compose |
| `templates/cordis.patch.yml` | шаблон патча провайдера |

Сгенерированные файлы лежат в `local/deploy/` и в git не попадают.

## Быстрый старт

```sh
deploy/scripts/deploy-init.sh
$EDITOR deploy/env
deploy/scripts/deploy-init.sh
cd local/deploy
docker compose up -d
docker compose logs -f dsh
```

При первом запуске `deploy-init.sh` скопирует `env.example` в `env` и попросит заполнить обязательные поля. После повторного запуска в `local/deploy/` появятся `.env`, `docker-compose.yml` и `cordis.patch.yml`.

## Переменные

### `deploy/env` — входные для генерации

| Переменная | Обязательна | По умолчанию | Назначение |
|---|---|---|---|
| `LLM_PROVIDER_BASE_URL` | да | — | адрес провайдера без `/chat/completions` |
| `LLM_PROVIDER_API_KEY` | да | — | токен провайдера |
| `MODEL_ID` | да | — | id модели, которую отдаёт провайдер |
| `DSH_WORKSPACE` | да | — | каталог проектов на хосте |
| `MODEL_NAME` | нет | как `MODEL_ID` | отображаемое имя модели |
| `CONTEXT_WINDOW` | нет | `128000` | контекстное окно модели |
| `MAX_TOKENS` | нет | `8192` | лимит вывода |
| `DSH_IMAGE` | нет | `muryginds/dsh` | образ |
| `DSH_TAG` | нет | `latest` | тег образа; для стабильности `<версия>-r<N>` |
| `DSH_HOST_PORT` | нет | `3080` | порт на хосте |
| `DSH_PERMISSION_MODE` | нет | авто | `read-only`, `workspace-write`, `danger-full-access` |

### `templates/docker.env.example` — то, что видит контейнер

| Переменная | Назначение |
|---|---|
| `LLM_PROVIDER_API_KEY` | токен; dsh берёт его через `apiKeyEnv` |
| `LLM_PROVIDER_BASE_URL` | адрес; в патч подставляется буквально, здесь — для диагностики |
| `DSH_IMAGE`, `DSH_TAG` | образ и тег для compose |
| `DSH_HOST_PORT` | порт на хосте; публикуется только на `127.0.0.1` |
| `DSH_WORKSPACE` | каталог проектов, монтируется в `/workspace` |
| `DSH_PERMISSION_MODE` | режим sandbox; если пусто, строка остаётся закомментированной |
| `DSH_PUBLIC_URL` | ссылка для входа, если порт отличается от 3080 |

## Запуск

1. Откройте ссылку `dsh web: http://localhost:<порт>/?token=…` из логов.
2. Над полем ввода выберите модель **LLM Provider → <имя модели>**.
3. В Docker Desktop нет Landlock, поэтому entrypoint включает `danger-full-access` и пишет предупреждение: команды агента идут без внутренней песочницы, граница — контейнер (`/workspace` и `/data`).

Каталог проектов создайте заранее: Docker создаёт отсутствующий каталог от root, и контейнер (uid 1000) не сможет в него писать.

## Обновление

Поменяйте `DSH_TAG` в `deploy/env` и перегенерируйте файлы:

```sh
deploy/scripts/deploy-init.sh --force
cd local/deploy
docker compose pull
docker compose up -d
```

Данные — в named volume `dsh-data` (Docker добавит префикс проекта), каталог проектов — в `DSH_WORKSPACE`.

## Диагностика

| Симптом | Что сделать |
|---|---|
| `INVALID_CONFIG` про `supportsDeveloperRole` / `needs a baseURL` | пустой `LLM_PROVIDER_BASE_URL` в `deploy/env` |
| `INVALID_REQUEST` про `max_tokens` | уменьшить `MAX_TOKENS` в `deploy/env` и перегенерировать |
| `INVALID_REQUEST` про `store` / `stream_options` | добавить `supportsStore: false`, `supportsUsageInStreaming: false` в `compat` патча |
| `UNKNOWN_MODEL`, 404 | сверить `MODEL_ID` со списком провайдера |
| Имя провайдера не резолвится из контейнера | раскомментировать `dns` или `extra_hosts` в `local/deploy/docker-compose.yml` |
| Ошибка сертификата | смонтировать корпоративный CA и задать `NODE_EXTRA_CA_CERTS` |
| `workspace … is not writable by uid 1000` | `sudo chown -R 1000:1000 <каталог проектов>` |
| Конфликт имени контейнера `dsh` | `docker rm -f dsh` перед запуском |

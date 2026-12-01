# Развёртывание

Локальный запуск DSH на рабочей станции. Генератор создаёт `.env`, `docker-compose.yml` и `cordis.patch.yml` в `local/deploy/`. Порт публикуется только на `127.0.0.1`; внешний доступ не поддерживается.

## Требования

- Docker Engine или Docker Desktop с интеграцией WSL2;
- Docker Compose v2;
- доступ к образу `muryginds/dsh` или другому образу из `deploy/env`;
- адрес OpenAI-совместимого провайдера, API-токен и id модели;
- каталог проектов в файловой системе Linux/WSL, не `/mnt/c`.

Node.js на хосте не нужен.

## Файлы

| Путь | Назначение |
|---|---|
| [env.example](env.example) | справочник входных переменных |
| `env` | фактические значения; права `600`, gitignored |
| [scripts/deploy-init.sh](scripts/deploy-init.sh) | создаёт env и вызывает генераторы |
| [scripts/deploy-env.sh](scripts/deploy-env.sh) | генерирует `.env` контейнера |
| [scripts/deploy-compose.sh](scripts/deploy-compose.sh) | копирует шаблон Compose |
| [scripts/deploy-patch.sh](scripts/deploy-patch.sh) | генерирует патч провайдера |
| [scripts/deploy-up.sh](scripts/deploy-up.sh) | проверяет и запускает Compose |
| [templates/](templates/) | шаблоны Compose, env и Cordis-патча |

Повторный запуск без `--force` не перезаписывает существующие файлы.

## Настройка

Обязательные поля в `deploy/env`:

| Переменная | Значение |
|---|---|
| `LLM_PROVIDER_BASE_URL` | адрес OpenAI-совместимого провайдера без `/chat/completions` |
| `LLM_PROVIDER_API_KEY` | API-токен провайдера |
| `MODEL_ID` | id модели у провайдера |
| `DSH_WORKSPACE` | абсолютный путь к каталогу проектов |

Основные необязательные поля:

| Переменная | По умолчанию | Назначение |
|---|---|---|
| `MODEL_NAME` | `MODEL_ID` | отображаемое имя модели |
| `CONTEXT_WINDOW` | `128000` | контекстное окно |
| `MAX_TOKENS` | `8192` | лимит вывода |
| `DSH_IMAGE` | `muryginds/dsh` | образ без тега |
| `DSH_TAG` | `0.2.2-rc.5-r2` | неизменяемый тег образа; `-r2` не содержит новый local-only entrypoint |
| `DSH_HOST_PORT` | `3080` | порт на хосте и в контейнере |
| `DSH_PERMISSION_MODE` | авто-выбор | режим sandbox для новых сессий |
| `DSH_REQUIRE_SANDBOX` | выключено | `1` запрещает fallback на `danger-full-access` |

При изменении `DSH_HOST_PORT` перегенерируйте файлы. Compose задаёт `DSH_PORT` контейнера из `DSH_HOST_PORT`, поэтому ссылка для входа, опубликованный порт и слушающий порт совпадают.

Дефолтный образ `0.2.2-rc.5-r2` опубликован до local-only entrypoint. Он работает с этим Compose, но не содержит новых проверок entrypoint. Для ограничений из текущей версии репозитория используйте образ, собранный из неё, или более новый опубликованный тег после его выхода.

`deploy-up.sh` принимает `--project-name <name>`, если нужно изолировать проект от другого развёртывания. Имя должно содержать только строчные `a-z`, `0-9`, `_` и `-`; пустое значение отклоняется.

Если проект запущен с `--project-name`, все ручные команды Compose для этого стека должны использовать то же имя: `-p <name>` или `COMPOSE_PROJECT_NAME=<name>`. Без этого `logs`, `down`, `exec` и другие команды обратятся к default-проекту по basename каталога, обычно `deploy`.

## Запуск

```sh
deploy/scripts/deploy-init.sh
$EDITOR deploy/env
deploy/scripts/deploy-init.sh
deploy/scripts/deploy-up.sh --pull
cd local/deploy
docker compose logs -f dsh
```

Откройте `http://localhost:<порт>/?token=…` из логов. Над полем ввода выберите модель **LLM Provider → <имя модели>**.

Остановка:

```sh
cd local/deploy
docker compose down
```

`docker compose down -v` дополнительно удаляет том состояния.

Для изолированного проекта:

```sh
deploy/scripts/deploy-up.sh --pull --project-name demo-isolated
cd local/deploy
docker compose -p demo-isolated logs -f dsh
docker compose -p demo-isolated down
```

Или через переменную окружения:

```sh
export COMPOSE_PROJECT_NAME=demo-isolated
docker compose logs -f dsh
docker compose down
```

## Тома и состояние

| Том/путь | Содержимое | Важно |
|---|---|---|
| `dsh-data` → `/data` | `DSH_HOME`, `DSH_AGENTS_HOME`, профили, плагины, сессии, учётные данные | не удалять через `down -v` без резервной копии |
| `DSH_WORKSPACE` → `/workspace` | проекты и рабочие файлы агента | абсолютный путь, доступный uid 1000 |
| `cordis.patch.yml` → `/data/.dsh/cordis.patch.yml:ro` | провайдер LLM | генерируется из `deploy/env`, `baseURL` подставляется буквально |

Рабочие файлы и состояние разделены. Перед обновлением делайте резервную копию важных проектов и состояния.

## Sandbox

Если ни Landlock, ни bwrap не работают и режим не задан явно, entrypoint выбирает `danger-full-access` и печатает предупреждение. В этом случае граница изоляции — контейнер.

Для fail-closed поведения:

```sh
DSH_REQUIRE_SANDBOX=1
```

Тогда запуск завершится ошибкой вместо автоматического `danger-full-access`; явный `danger-full-access` вместе с `DSH_REQUIRE_SANDBOX=1` тоже запрещён. Явный `workspace-write` или `read-only` не включает fallback, но доступность инструментов зависит от sandbox.

Не монтируйте Docker socket хоста и не добавляйте `privileged` только ради песочницы. Сетевой доступ режимы sandbox DSH не ограничивают.

## Обновление

1. Выберите проверенный тег `<версия>-r<N>` и измените `DSH_TAG` в `deploy/env`.
2. Перегенерируйте файлы: `deploy/scripts/deploy-init.sh --force`.
3. Запустите `deploy/scripts/deploy-up.sh --pull`.
4. Проверьте логи, вход по токену и модель. При проблемах верните предыдущий тег.

`--force` перезаписывает сгенерированные файлы, включая пользовательские правки `cordis.patch.yml`. Сохраните нужные изменения во входных шаблонах или отдельном patch-файле.

## Диагностика

| Симптом | Действие |
|---|---|
| `env file not found` | выполнить `deploy-init.sh`, заполнить `deploy/env`, повторить |
| `missing .../.env` | сначала выполнить генерацию, затем `deploy-up.sh` |
| `DSH_WORKSPACE must be an absolute host path` | указать абсолютный путь Linux/WSL |
| `workspace ... is not writable by uid 1000` | исправить владельца: `sudo chown -R 1000:1000 <каталог>` |
| `INVALID_CONFIG` про `baseURL` | проверить `LLM_PROVIDER_BASE_URL`, перегенерировать |
| `INVALID_REQUEST` про `max_tokens` | уменьшить `MAX_TOKENS`, перегенерировать патч |
| `INVALID_REQUEST` про `store` / `stream_options` | добавить `supportsStore: false`, `supportsUsageInStreaming: false` в `compat` патча |
| `UNKNOWN_MODEL`, 404 от провайдера | сверить `MODEL_ID` со списком моделей |
| Имя провайдера не резолвится | раскомментировать `dns` или `extra_hosts` в сгенерированном Compose |
| Ошибка сертификата провайдера | смонтировать корпоративный CA и задать `NODE_EXTRA_CA_CERTS` |
| Healthcheck не проходит | проверить `docker compose logs dsh`, порт и `/favicon.svg` |
| Конфликт контейнера или проекта | проверить `docker compose ps`; при необходимости задать `--project-name` и использовать `-p <name>` в ручных командах |

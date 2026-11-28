# Инструкция

В проекте два независимых сценария:

1. **Собрать образ и опубликовать в Docker Hub** — `scripts/build-env.sh`, `scripts/docker-login.sh`, `scripts/build.sh`, `scripts/publish.sh`.
2. **Развёрнуть образ на рабочей станции** — `scripts/deploy-init.sh`, затем `docker compose`.

Все команды выполняются из корня репозитория.

## 1. Сборка и публикация

### 1.1. Подготовить Docker Hub

Создайте access token: Docker Hub → Account Settings → Security → New Access Token, права Read & Write. Пароль аккаунта не используйте.

### 1.2. Создать `build.env`

```sh
scripts/build-env.sh
```

Скрипт спросит имя образа, версию dsh, toolset, платформы, логин Docker Hub и токен. Файл получает права `600` и не попадает в git.

Проверить, что получится, без записи:

```sh
scripts/build-env.sh --dry-run
```

### 1.3. Войти в Docker Hub

```sh
scripts/docker-login.sh
```

Токен читается из `build.env` и передаётся в `docker login` через stdin, а не через командную строку. Если токен пуст, `docker login` спросит пароль сам.

### 1.4. Собрать локально

```sh
scripts/build.sh
```

Или без вопросов:

```sh
scripts/build.sh --yes
```

Сборка читает `build.env`, если он есть. Флаги командной строки имеют приоритет.

### 1.5. Опубликовать

```sh
scripts/publish.sh
```

Каждая публикация создаёт **неизменяемый** тег `<версия>-r<N>` и переводит на него алиасы `<версия>` и npm dist-tag (`latest`, `next`, `alpha`). Существующий `-r<N>` не перезаписывается без `--overwrite`, публикация из незакоммиченного дерева требует `--allow-dirty`.

Для мультиархитектурной сборки:

```sh
scripts/publish.sh --platforms linux/amd64,linux/arm64 --yes
```

Проверить результат:

```sh
docker buildx imagetools inspect <image>:<версия>-r<N>
```

## 2. Развёртывание на станции

### 2.1. Создать файлы

```sh
scripts/deploy-init.sh
```

Скрипт спросит адрес прокси, токен, id модели, отображаемое имя, `contextWindow`, `maxTokens`, образ, тег, порт и каталог проектов. По умолчанию файлы создаются в `deploy/`:

| Файл | Что внутри |
|---|---|
| `.env` | токен и адрес прокси, образ, тег, порт, каталог проектов; права `600`, в git не попадает |
| `docker-compose.yml` | запуск контейнера, порт только на `127.0.0.1` |
| `cordis.patch.yml` | провайдер `org-proxy` и модель; адрес читается из `.env` через `!!js` |
| `README.md` | короткая инструкция для этого развёртывания |

Только показать, что будет создано:

```sh
scripts/deploy-init.sh --dry-run
```

Перезаписать существующие файлы:

```sh
scripts/deploy-init.sh --force
```

Без `--force` существующие файлы пропускаются.

### 2.2. Запустить

Каталог проектов создайте заранее: Docker создаёт отсутствующий каталог от root, и контейнер (uid 1000) не сможет в него писать. Указывайте абсолютный путь в файловой системе WSL, а не `/mnt/c`.

```sh
cd deploy
docker compose pull
docker compose up -d
docker compose logs -f dsh
```

Дождитесь строки `dsh web: http://localhost:<порт>/?token=…` и откройте ссылку. Порт опубликован только на `127.0.0.1`.

При первом входе выберите модель **Org Proxy → <имя модели>**.

### 2.3. Обновить образ

В `deploy/.env` поменяйте `DSH_TAG` на `<версия>-r<N>` и выполните:

```sh
cd deploy
docker compose pull
docker compose up -d
```

Данные — в volume `dsh-data`, каталог проектов — в `DSH_WORKSPACE`.

## 3. Если что-то не работает

Для команд с переменными сначала загрузите `.env` в каталоге `deploy/`:

```sh
set -a; . ./.env; set +a
```

| Симптом | Что сделать |
|---|---|
| `INVALID_CONFIG` про `supportsDeveloperRole` / `needs a baseURL` | пустой `ORG_PROXY_BASE_URL` в `.env` |
| `INVALID_REQUEST` про `max_tokens` | уменьшить `maxTokens` в `cordis.patch.yml` |
| `INVALID_REQUEST` про `store` / `stream_options` | добавить `supportsStore: false`, `supportsUsageInStreaming: false` в `compat` |
| `UNKNOWN_MODEL`, 404 | сверить id: `curl -s "$ORG_PROXY_BASE_URL/models" -H "Authorization: Bearer $ORG_PROXY_API_KEY"` |
| Имя прокси не резолвится из контейнера | раскомментировать `dns` или `extra_hosts` в `docker-compose.yml` |
| Ошибка сертификата | смонтировать корпоративный CA и задать `NODE_EXTRA_CA_CERTS` |
| `workspace … is not writable by uid 1000` | `sudo chown -R 1000:1000 <каталог проектов>` |
| Конфликт имени контейнера `dsh` | `docker rm -f dsh` перед запуском |

## 4. Права и безопасность

- В Docker Desktop нет Landlock, поэтому entrypoint включает `danger-full-access` и пишет предупреждение. Команды агента идут без внутренней песочницы, граница — контейнер: доступны только `/workspace` и `/data`.
- Не монтируйте в контейнер домашний каталог, `docker.sock` и другие чувствительные пути.
- Токены лежат в `build.env` и `deploy/.env`; оба файла в `.gitignore`.

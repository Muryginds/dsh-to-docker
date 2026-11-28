# dsh: {{DSH_IMAGE}}:{{DSH_TAG}}

Каталог создан `scripts/deploy-init.sh`. Файлы:

- `.env` — токен и адрес прокси, образ, порт, каталог проектов. Не коммитьте.
- `docker-compose.yml` — запуск контейнера.
- `cordis.patch.yml` — провайдер и модель `{{MODEL_NAME}}` (`{{MODEL_ID}}`).

## Запуск

Каталог проектов `{{DSH_WORKSPACE}}` создайте заранее: Docker создаёт отсутствующий каталог от root, и контейнер (uid 1000) не сможет в него писать.

```sh
docker compose pull
docker compose up -d
docker compose logs -f dsh
```

Дождитесь строки `dsh web: http://localhost:{{DSH_HOST_PORT}}/?token=…` и откройте ссылку. Порт опубликован только на `127.0.0.1`.

При первом входе выберите модель **Org Proxy → {{MODEL_NAME}}**. В Docker Desktop нет Landlock, поэтому entrypoint включает `danger-full-access`: команды агента идут без внутренней песочницы, граница — контейнер (`/workspace` и `/data`).

## Обновление

Поменяйте `DSH_TAG` в `.env` на `<версия>-r<N>` и выполните:

```sh
docker compose pull
docker compose up -d
```

Данные — в named volume `dsh-data` (Docker добавит префикс проекта), каталог проектов — в `{{DSH_WORKSPACE}}`.

## Если что-то не работает

- `INVALID_CONFIG` про `supportsDeveloperRole` / `needs a baseURL` — пустой `ORG_PROXY_BASE_URL`.
- `INVALID_REQUEST` про `max_tokens` — уменьшите `maxTokens` в `cordis.patch.yml`.
- Имя прокси не резолвится из контейнера — раскомментируйте `dns` или `extra_hosts` в `docker-compose.yml`.
- Ошибка сертификата — смонтируйте корпоративный CA и задайте `NODE_EXTRA_CA_CERTS`.
- Конфликт имени контейнера `dsh` — выполните `docker rm -f dsh` перед запуском.

Подробности — в [USER-GUIDE.md](https://github.com/Muryginds/dsh-to-docker/blob/main/docs/USER-GUIDE.md).

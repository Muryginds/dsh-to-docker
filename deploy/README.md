# Развёртывание и использование

Генерирует `.env`, `docker-compose.yml` и `cordis.patch.yml` для запуска DSH на рабочей станции. Входные значения задаются в `deploy/env`; секреты не попадают в git.

## Требования

- Docker Engine или Docker Desktop с интеграцией WSL2;
- Docker Compose v2.24.4+ для базового сценария и опционального proxy override;
- доступ к образу `muryginds/dsh` или другому образу, указанному во входном env;
- адрес OpenAI-совместимого провайдера, API-токен и id модели;
- каталог проектов в файловой системе Linux/WSL, а не `/mnt/c`.

Node.js на хосте не нужен: runtime находится внутри образа.

## Файлы

| Файл | Назначение |
|---|---|
| [env.example](env.example) | единственный справочник входных переменных |
| `env` | фактические значения; создаётся из шаблона, права `600`, gitignored |
| [scripts/deploy-init.sh](scripts/deploy-init.sh) | создаёт env и вызывает генераторы |
| [scripts/deploy-env.sh](scripts/deploy-env.sh) | генерирует `.env` для контейнера и Compose |
| [scripts/deploy-compose.sh](scripts/deploy-compose.sh) | копирует шаблон Compose |
| [scripts/deploy-patch.sh](scripts/deploy-patch.sh) | генерирует патч провайдера с literal `baseURL` |
| [scripts/deploy-up.sh](scripts/deploy-up.sh) | проверяет файлы и запускает `compose up --detach --wait` |
| [templates/](templates/) | шаблоны Compose, env и Cordis-патча |
| [examples/](examples/) | опциональный Caddy reverse proxy |

Результат генерации — `local/deploy/`. Повторный запуск без `--force` не перезаписывает существующие файлы.

## Настройка и запуск

Быстрый старт описан в [корневом README](../README.md#быстрый-старт). После клонирования:

1. `deploy/scripts/deploy-init.sh` создаёт `deploy/env`, если его ещё нет.
2. Откройте `deploy/env` и заполните обязательные поля: `LLM_PROVIDER_BASE_URL`, `LLM_PROVIDER_API_KEY`, `MODEL_ID`, `DSH_WORKSPACE`. Описания и примеры есть в [env.example](env.example).
3. Повторите `deploy/scripts/deploy-init.sh`. Он создаёт каталог проектов от текущего пользователя и генерирует файлы развёртывания.
4. Запустите `deploy/scripts/deploy-up.sh --pull`. Скрипт проверяет конфигурацию через `docker compose config`, показывает прогресс загрузки/запуска и ждёт готовности сервиса.
5. Найдите в `docker compose logs -f dsh` строку `dsh web: http://localhost:<порт>/?token=…` и откройте её в браузере.
6. Над полем ввода выберите модель **LLM Provider → <имя модели>**.

`DSH_PUBLIC_URL` по умолчанию соответствует локальному порту. При изменении `DSH_HOST_PORT` перегенерируйте файлы, чтобы ссылка для входа осталась правильной.

## Состояние и тома

| Том/путь | Содержимое | Что важно |
|---|---|---|
| named volume `dsh-data` → `/data` | `DSH_HOME=/data/.dsh`, `DSH_AGENTS_HOME=/data/.agents`, профили, плагины, сессии, учётные данные | Docker добавляет префикс проекта к имени тома; не удаляйте его через `down -v` |
| `DSH_WORKSPACE` → `/workspace` | проекты и рабочие файлы агента | отдельный bind mount; путь должен быть абсолютным и доступным пользователю контейнера uid 1000 |
| `cordis.patch.yml` → `/data/.dsh/cordis.patch.yml:ro` | провайдер LLM | генерируется из `deploy/env`, адрес подставляется буквально |

Рабочие файлы и состояние разделены намеренно. Удаление контейнера не удаляет named volume, но `docker compose down -v` удаляет. Перед обновлением делайте резервную копию важных проектов и состояния.

## Reverse proxy

Базовый сценарий уже ограничен loopback на хосте. Для доступа из LAN/интернета используйте опциональный пример с Caddy: TLS, HTTP Basic Auth, сохранение `Host` и WebSocket upgrade. DSH слушает IP своего контейнера в общей Docker-сети, а его порт не публикуется на хост; снаружи доступен только Caddy. Не задавайте `DSH_HOST=127.0.0.1` для этого сценария: loopback внутри контейнера `dsh` недоступен из контейнера Caddy.

1. Скопируйте пример в каталог развёртывания:

   ```sh
   cp deploy/examples/Caddyfile local/deploy/Caddyfile
   cp deploy/examples/proxy.env.example local/deploy/proxy.env
   chmod 600 local/deploy/proxy.env
   ```

2. Создайте bcrypt-хеш пароля, не передавая пароль в командной строке:

   ```sh
   docker run --rm -it caddy:2.10.2 caddy hash-password
   ```

   Заполните `local/deploy/proxy.env`: домен, пользователя и хеш. Хеш заключите в одинарные кавычки, поскольку он содержит `$`. `DSH_TLS_ISSUER=internal` подходит для LAN; для публичного ACME укажите email и направьте DNS домена на сервер. Порты 80/443 должны быть доступны для ACME и пользователей.

3. В `deploy/env` задайте внешний адрес и доверенный authority, затем перегенерируйте:

   ```sh
   DSH_PUBLIC_URL=https://dsh.example.com/
   DSH_TRUSTED_HOSTS=dsh.example.com
   ```

   ```sh
   deploy/scripts/deploy-init.sh --force
   deploy/scripts/deploy-up.sh --proxy --pull
   ```

4. Для `internal` доверьте локальному CA Caddy перед открытием UI. Корневой сертификат можно выгрузить:

   ```sh
   cd local/deploy
   docker compose -f docker-compose.yml -f ../../deploy/examples/docker-compose.proxy.yml \
     exec proxy cat /data/caddy/pki/authorities/local/root.crt > dsh-local-ca.crt
   ```

   Установите его в доверенные корни на клиенте. Не отключайте проверку сертификата в браузере на недоверенной сети.

Если вызываете `docker compose` вручную для proxy-сценария, указывайте оба файла: `-f docker-compose.yml -f ../../deploy/examples/docker-compose.proxy.yml`. Без override-файла Compose не видит сервис `proxy`.

`--public-url` только рекламирует адрес; допуск даёт `--trusted-host`. Пример использует корневой путь `/`, поэтому не требует переписывания cookie path. Если нужен mount prefix, следуйте [upstream-инструкции](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/public-deployments.md): префикс, cookie path и `Secure` должен обслуживать proxy.

Basic Auth — дополнительный барьер, а не замена launch token и session cookie DSH. Не публикуйте DSH без TLS: launch token и Basic Auth по HTTP передаются в открытом виде. Ограничьте доступ к портам firewall'ом, если сервис не предназначен для всего интернета.

## Безопасность sandbox

В Docker Desktop часто нет Landlock, а bwrap требует дополнительных привилегий. Если ни один runner не работает и режим не задан явно, entrypoint выбирает `danger-full-access` и печатает предупреждение. В этом случае граница изоляции — контейнер, а не внутренняя песочница DSH.

Для fail-closed задайте в `deploy/env`:

```sh
DSH_REQUIRE_SANDBOX=1
```

Тогда запуск завершится ошибкой вместо автоматического `danger-full-access`; явно заданный `danger-full-access` вместе с `DSH_REQUIRE_SANDBOX=1` тоже запрещён. Эта переменная требует образ с entrypoint из текущей версии репозитория; опубликованный образ должен быть пересобран после изменения Dockerfile/entrypoint. Явный `DSH_PERMISSION_MODE=workspace-write` или `read-only` также не включает fallback, но доступность инструментов зависит от sandbox.

Не монтируйте Docker socket хоста и не добавляйте `privileged` только ради песочницы: это расширяет возможности агента на хост. Сетевой доступ режимы sandbox DSH не ограничивают.

## Обновление

1. Выберите проверенный неизменяемый тег `<версия>-r<N>` и измените `DSH_TAG` в `deploy/env`.
2. Перегенерируйте файлы: `deploy/scripts/deploy-init.sh --force`.
3. Запустите `deploy/scripts/deploy-up.sh --pull`.
4. Проверьте логи, вход по токену и модель. При проблемах верните предыдущий тег.

`--force` перезаписывает сгенерированные файлы, включая пользовательские правки `cordis.patch.yml`. Сохраните нужные изменения во входных шаблонах или отдельном patch-файле до перегенерации.

## Диагностика

| Симптом | Что сделать |
|---|---|
| `env file not found` | запустить `deploy/scripts/deploy-init.sh`, заполнить `deploy/env`, повторить |
| `missing .../.env` при запуске | сначала выполнить генерацию, затем `deploy-up.sh` |
| `DSH_WORKSPACE must be an absolute host path` | указать абсолютный путь в файловой системе Linux/WSL |
| `workspace ... is not writable by uid 1000` | создать каталог заранее или исправить владельца: `sudo chown -R 1000:1000 <каталог>` |
| `INVALID_CONFIG` про `supportsDeveloperRole` / `needs a baseURL` | проверить `LLM_PROVIDER_BASE_URL` в `deploy/env` и перегенерировать |
| `INVALID_REQUEST` про `max_tokens` | уменьшить `MAX_TOKENS`, перегенерировать патч |
| `INVALID_REQUEST` про `store` / `stream_options` | добавить `supportsStore: false`, `supportsUsageInStreaming: false` в `compat` патча |
| `UNKNOWN_MODEL`, 404 от провайдера | сверить `MODEL_ID` со списком моделей провайдера |
| Имя провайдера не резолвится | раскомментировать `dns` или `extra_hosts` в сгенерированном Compose |
| Ошибка сертификата провайдера | смонтировать корпоративный CA и задать `NODE_EXTRA_CA_CERTS` |
| 403 на `/api/*` через proxy | проверить `DSH_TRUSTED_HOSTS`, сохранение заголовка `Host` и внешний authority |
| 401 от proxy | проверить пользователя и bcrypt-хеш Basic Auth в `proxy.env` |
| Браузер не доверяет сертификату Caddy | установить локальный CA или использовать публичный ACME-сертификат |
| Healthcheck не проходит | проверить `docker compose logs dsh`, порт и доступность `/favicon.svg`; не использовать защищённый API как healthcheck |
| Конфликт имени контейнера `dsh` | остановить старый проект или `docker rm -f dsh` перед повторным запуском |

# DeepSeek Harness (DSH) в Docker

[![CI](https://github.com/Muryginds/dsh-to-docker/actions/workflows/ci.yml/badge.svg)](https://github.com/Muryginds/dsh-to-docker/actions/workflows/ci.yml)

Docker-упаковка [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness): Web UI и CLI агентного харнесса. Образ собирается из npm-пакета `@deepseek-ai/dsh`; исходники dsh здесь не хранятся.

Проект рассчитан на локальный запуск на рабочей станции. Порт публикуется только на `127.0.0.1`; внешний доступ не поддерживается.

> DSH находится в developer preview. Перед обновлением проверяйте [release notes](https://github.com/deepseek-ai/deepseek-harness/releases) и запускайте smoke-тесты.

## Быстрый старт

Требования: Docker Engine или Docker Desktop с WSL2, Docker Compose v2, `bash`. Node.js на хосте не нужен.

```sh
git clone https://github.com/Muryginds/dsh-to-docker.git
cd dsh-to-docker
deploy/scripts/deploy-init.sh
$EDITOR deploy/env
deploy/scripts/deploy-init.sh
deploy/scripts/deploy-up.sh --pull
```

1. Первый запуск создаёт `deploy/env`.
2. Заполните `LLM_PROVIDER_BASE_URL`, `LLM_PROVIDER_API_KEY`, `MODEL_ID`, `DSH_WORKSPACE`.
3. Повторный `deploy-init.sh` создаёт `local/deploy/`.
4. `deploy-up.sh` проверяет конфигурацию, запускает контейнер и ждёт healthcheck.

Откройте ссылку с токеном из логов:

```sh
cd local/deploy
docker compose logs -f dsh
```

Ссылка `http://localhost:<порт>/?token=…` обменивает launch token на session cookie. Не передавайте её другим людям.

## Документация

| Раздел | Содержание |
|---|---|
| [deploy/README.md](deploy/README.md) | настройка, запуск, тома, sandbox, обновление, диагностика |
| [release/README.md](release/README.md) | сборка, проверка и публикация образа |
| [deploy/env.example](deploy/env.example) | справочник входных переменных развёртывания |
| [release/env.example](release/env.example) | справочник переменных сборки и публикации |

## Гарантии образа

- запуск от непривилегированного пользователя `node`, `tini` как PID 1;
- состояние в `/data`, проекты в `/workspace`;
- публикация порта только на `127.0.0.1` в Compose-сценарии;
- launch token, session cookie и проверка `Host` для API;
- healthcheck по анонимному `/favicon.svg`;
- явное предупреждение при fallback на `danger-full-access`.

Sandbox DSH ограничивает файловые эффекты инструментов, но не сетевой доступ и не заменяет изоляцию контейнера. Не монтируйте Docker socket хоста, не добавляйте лишние capabilities и не считайте `danger-full-access` безопасным для недоверенных задач. Для fail-closed поведения задайте `DSH_REQUIRE_SANDBOX=1`.

## Конфигурация

Фактические значения хранятся в `deploy/env` и `release/env`; эти файлы игнорируются git. Сгенерированный `local/deploy/.env` содержит секреты и создаётся с правами `600`. Меняйте входной env и перегенерируйте файлы, а не редактируйте сгенерированный `.env` вручную.

Внешние настройки URL, доверенных хостов, TLS и дополнительных аргументов Web UI не поддерживаются. Образ предназначен для локального доступа через `localhost`. Ограничения entrypoint относятся к образу, собранному из текущей версии репозитория; дефолтный опубликованный тег `0.2.2-rc.5-r2` может не содержать новых проверок.

## Расширение

DSH расширяется через Cordis/YAML. Состояние и пользовательские плагины живут в томе `/data`; пример патча провайдера — [deploy/templates/cordis.patch.yml](deploy/templates/cordis.patch.yml). Монтируйте свои конфигурации внутрь `DSH_HOME`, сохраняя совместимость с установленной версией dsh.

`TOOLSET=full` добавляет runtime-инструменты для агента и разработки плагинов; `minimal` оставляет базовый набор. Версии dsh, pnpm и базового образа закреплены в [Dockerfile](Dockerfile). Для развёртывания используйте неизменяемый тег `<версия>-r<N>`.

## Проверки

```sh
tests/verify.sh
tests/runtime-smoke.sh <образ>
tests/deploy-smoke.sh <образ>
```

`tests/verify.sh` выполняет статические проверки, dry-run сценариев, генерацию файлов и mock-проверки entrypoint. `runtime-smoke` проверяет сам образ. `deploy-smoke` проверяет сгенерированное Compose-развёртывание: loopback-порт, токен, cookie, Host fence и healthcheck. CI выполняет эти проверки без публикации образа.

Не прикладывайте к issue реальные токены, `.env` или launch URL.

## Upstream

- [Документация DSH](https://deepseek-harness.github.io/deepseek-harness/)
- [Репозиторий](https://github.com/deepseek-ai/deepseek-harness)
- [npm](https://www.npmjs.com/package/@deepseek-ai/dsh)
- [Sandbox](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/subsystems/sandbox.md)
- [SAFETY.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/SAFETY.md)

## Лицензия

[MIT](LICENSE).

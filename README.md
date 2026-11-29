# DeepSeek Harness (DSH) в Docker

[![CI](https://github.com/Muryginds/dsh-to-docker/actions/workflows/ci.yml/badge.svg)](https://github.com/Muryginds/dsh-to-docker/actions/workflows/ci.yml)

Docker-упаковка [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness): Web UI и CLI агентного харнесса в контейнере. Образ собирается из npm-пакета `@deepseek-ai/dsh`; исходники dsh здесь не хранятся.

> DSH находится в developer preview. Этот репозиторий даёт воспроизводимую упаковку и безопасные настройки по умолчанию, но не превращает upstream в стабильный production-релиз. Перед обновлением проверяйте [release notes](https://github.com/deepseek-ai/deepseek-harness/releases) и запускайте smoke-тесты.

## Быстрый старт

Нужны Docker Engine или Docker Desktop с WSL2 и Docker Compose v2.24.4+. Команды выполняются из корня репозитория:

```sh
git clone https://github.com/Muryginds/dsh-to-docker.git
cd dsh-to-docker
deploy/scripts/deploy-init.sh
$EDITOR deploy/env
deploy/scripts/deploy-init.sh
deploy/scripts/deploy-up.sh --pull
```

При первом запуске создаётся `deploy/env`. Заполните адрес провайдера, API-токен, id модели и абсолютный путь к каталогу проектов, затем повторите `deploy-init.sh`: он создаёт файлы в `local/deploy/`. Скрипт запуска `deploy-up.sh` проверяет конфигурацию, поднимает сервисы и ждёт healthcheck.

Откройте ссылку с токеном из логов:

```sh
cd local/deploy
docker compose logs -f dsh
```

Базовый сценарий публикует порт только на `127.0.0.1`. Ссылка `http://localhost:<порт>/?token=…` обменивает launch token на session cookie; не передавайте её другим людям.

## Сценарии

| Сценарий | Что делает | Документация |
|---|---|---|
| Развёртывание | генерирует `.env`, Compose и патч провайдера, запускает образ | [deploy/README.md](deploy/README.md) |
| Сборка и публикация | собирает образ, проверяет версию и публикует неизменяемые теги `-r<N>` | [release/README.md](release/README.md) |
| Reverse proxy | опциональный Caddy с TLS и Basic Auth перед DSH | [deploy/README.md#reverse-proxy](deploy/README.md#reverse-proxy) |

## Что уже обеспечивает образ

- запуск от непривилегированного пользователя `node` и `tini` как PID 1;
- состояние в `/data` (`DSH_HOME=/data/.dsh`, `DSH_AGENTS_HOME=/data/.agents`) и проекты в `/workspace`;
- конкретный IP контейнера вместо запрещённого upstream `--host 0.0.0.0`; проверка `Host` и launch token сохраняются;
- базовый Compose без внешнего проброса порта: только `127.0.0.1` на хосте;
- healthcheck по анонимному `/favicon.svg`, а не по защищённому API;
- авто-выбор sandbox с явным предупреждением, если доступен только `danger-full-access`.

Sandbox DSH ограничивает файловые эффекты инструментов, но не сетевой доступ и не заменяет изоляцию контейнера. Не монтируйте `/var/run/docker.sock`, не выдавайте контейнеру лишние capabilities и не считайте `danger-full-access` безопасным для недоверенных задач. Для fail-closed поведения задайте `DSH_REQUIRE_SANDBOX=1` в `deploy/env` и используйте образ, собранный из текущей версии репозитория.

## Конфигурация

Единственный источник описания входных переменных — шаблоны:

- [deploy/env.example](deploy/env.example) — развёртывание, провайдер, тома, порт, sandbox и внешний URL;
- [release/env.example](release/env.example) — сборка, публикация и Docker Hub;
- [deploy/templates/docker.env.example](deploy/templates/docker.env.example) — переменные, которые видит контейнер.

Файлы `deploy/env`, `release/env` и `local/` игнорируются git. Сгенерированный `.env` содержит секреты и создаётся с правами `600`; не редактируйте его вручную, меняйте входной `deploy/env` и перегенерируйте.

## Расширение

DSH построен на принципе «всё есть плагин»: профили, плагины и настройки меняются через Cordis/YAML, а не правкой исходников образа. Состояние и пользовательские плагины живут в томе `/data`; пример патча провайдера — [deploy/templates/cordis.patch.yml](deploy/templates/cordis.patch.yml). Монтируйте свои конфигурации внутрь `DSH_HOME`, сохраняя совместимость с установленной версией dsh.

`TOOLSET=full` добавляет в образ инструменты для работы агента и разработки плагинов; `minimal` оставляет базовый набор. Это не переключатель сборочных зависимостей npm. Версии dsh, pnpm и базового образа по умолчанию закреплены в [Dockerfile](Dockerfile); для развёртывания используйте неизменяемый тег `<версия>-r<N>`.

## Диагностика

Частые проблемы и решения собраны в [deploy/README.md#диагностика](deploy/README.md#диагностика). Для проверки самого образа смотрите [release/README.md#проверка](release/README.md#проверка).

## Вклад в проект

```sh
tests/verify.sh
shellcheck -x -S warning -e SC1090 -e SC1091 -e SC2034 docker-entrypoint.sh release/scripts/*.sh deploy/scripts/*.sh tests/*.sh
```

Для локального `tests/verify.sh` нужны `bash`, `python3`; ShellCheck и `docker compose` используются, если доступны. CI выполняет статические проверки, dry-run сценариев, генерацию Compose и сборку/runtime smoke без публикации в реестр. Не прикладывайте к issue реальные токены, `.env` или launch URL.

## Документация DSH

- [Официальная документация](https://deepseek-harness.github.io/deepseek-harness/) · [репозиторий](https://github.com/deepseek-ai/deepseek-harness) · [npm](https://www.npmjs.com/package/@deepseek-ai/dsh)
- [Публичные развёртывания и reverse proxy](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/public-deployments.md)
- [Sandbox и ограничения](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/subsystems/sandbox.md)
- [SAFETY.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/SAFETY.md)

## Лицензия

[MIT](LICENSE).

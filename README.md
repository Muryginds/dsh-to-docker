# dsh-to-docker

Docker-образ [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness) — Web UI и CLI агентного харнесса DeepSeek в контейнере. Образ собирается из готового npm-пакета `@deepseek-ai/dsh`; здесь только упаковка, исходники dsh в репозитории отсутствуют.

## Сценарии

| Сценарий | Что делает | Документация |
|---|---|---|
| Сборка и публикация | собирает образ и публикует его в Docker Hub с неизменяемыми тегами `-r<N>` | [release/README.md](release/README.md) |
| Развёртывание и использование | генерирует `.env`, `docker-compose.yml` и `cordis.patch.yml` для запуска на рабочей станции | [deploy/README.md](deploy/README.md) |

## Структура

| Путь | Назначение |
|---|---|
| `Dockerfile`, `docker-entrypoint.sh` | сборка образа и entrypoint |
| `release/` | сценарий сборки и публикации: `env.example`, скрипты |
| `deploy/` | сценарий развёртывания: `env.example`, скрипты, шаблоны |
| `local/` | сгенерированные файлы; в git не попадают |

## Быстрые ссылки

- [Сборка и публикация](release/README.md)
- [Развёртывание и использование](deploy/README.md)
- [Документация dsh](https://deepseek-harness.github.io/deepseek-harness/) · [репозиторий](https://github.com/deepseek-ai/deepseek-harness) · [npm](https://www.npmjs.com/package/@deepseek-ai/dsh)
- [SAFETY.md](https://github.com/deepseek-ai/deepseek-harness/blob/master/SAFETY.md)

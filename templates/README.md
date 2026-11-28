# templates

Шаблоны, из которых скрипты собирают готовый набор файлов. Плейсхолдеры `{{...}}` заменяются значениями; вручную их редактировать не нужно.

| Шаблон | Кто использует | Что получается |
|---|---|---|
| `build.env.example` | `scripts/build-env.sh` | `build.env` — образ, версия dsh, toolset, платформы, логин и токен Docker Hub |
| `deploy.env.example` | `scripts/deploy-env.sh` | `.env` — токен и адрес прокси, образ, тег, порт, каталог проектов |
| `docker-compose.yml` | `scripts/deploy-compose.sh` | `docker-compose.yml` — запуск контейнера |
| `cordis.patch.yml` | `scripts/deploy-patch.sh` | `cordis.patch.yml` — провайдер и модель |
| `deploy-README.md` | `scripts/deploy-init.sh` | короткая инструкция в каталоге развёртывания |

## Как это связано

- Путь 1 (сборка и публикация): `scripts/build-env.sh` → `build.env`; `scripts/docker-login.sh`; `scripts/build.sh`; `scripts/publish.sh`.
- Путь 2 (развёртывание): `scripts/deploy-init.sh` → каталог `deploy/` с `.env`, `docker-compose.yml`, `cordis.patch.yml` и `README.md`.

`build.env` и `deploy/` в `.gitignore`: токены и внутренние адреса в репозиторий не попадают.

Если нужен нестандартный вариант, правьте шаблон и перезапустите скрипт с `--force`. Для разовой правки конкретного развёртывания можно менять файлы в `deploy/` — они локальные.

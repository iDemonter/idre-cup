# Запуск сервера Idre Cup

Сервер живёт в двух контейнерах: API (Node) и своя база Postgres. Стек изолирован: своё имя проекта `idre-cup`, своя сеть и свой том. API слушает только `127.0.0.1`, наружу выходит через туннель, порты на роутере не открываются.

## Первый запуск

```bash
git clone https://github.com/iDemonter/idre-cup ~/idre-cup
cd ~/idre-cup/server
cp .env.example .env
sed -i "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(openssl rand -hex 16)/" .env
sed -i "s/^APP_VERSION=.*/APP_VERSION=$(git rev-parse --short HEAD)/" .env
chmod 600 .env
docker compose up -d --build
curl http://127.0.0.1:8080/health    # {"ok":true,...,"db":true}
```

Если порт 8080 занят, поменяйте `API_PORT` в `.env`.

## Обновление

```bash
cd ~/idre-cup && git pull
cd server
sed -i "s/^APP_VERSION=.*/APP_VERSION=$(git rev-parse --short HEAD)/" .env
docker compose up -d --build
```

Схему базы сервер обновляет сам при запуске: файлы `db/migrations/*.sql` применяются по порядку, каждый один раз.

Обратных миграций сервер не выполняет, а автообновление при неудачном запуске возвращает только код. Для миграции 011 (профили) есть ручной скрипт `db/rollback/011-profiles.sql`: он нужен, только если сервер возвращают на код до профилей. Что он возвращает и что теряется, написано в его начале. Порядок важен — сначала остановить API, потом скрипт, потом прежний код:

```bash
cd ~/idre-cup/server
docker compose stop api
# сначала поздние миграции, которые ссылаются на профили: 013 (личные планы), затем 012 (архив катания)
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/013-plans.sql
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/012-ride-archive.sql
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/011-profiles.sql
# затем вернуть на main код до профилей: автообновление поставит его и запустит api
```

Пока API остановлен, телефоны видят «нет связи», копят точки и ничего не стирают. Если прежний код уже оказался на новой схеме (автообновление откатило его само — в логе «откатываюсь на …»), люди входят и видят рейтинг, но точки и новые участники не принимаются, пока скрипт не выполнен; файл в этом случае берётся из истории: `git show <коммит с профилями>:server/db/rollback/011-profiles.sql`.

Миграция 012 (архив катания) только добавляет таблицы `ride_days`, `ride_runs`, `ride_trail_passes`; существующие таблицы и данные она не меняет. Новые дни сервер записывает сам при приёме трека. Дни, которые были до неё, заполняются из сырых точек один раз, вручную, после того как сервер обновился:

```bash
cd ~/idre-cup/server
docker compose exec api node src/backfill-archive.js
```

Команда печатает по строке на профиль (идентификатор и число записей, без имён и координат). Повторный запуск безопасен: записи, чьи точки не менялись, не переписываются. Один профиль: `--rider <id>`. Пересчитать прошлые дни нынешними правилами и разбором (в обычной жизни не нужно, прошлое при смене правил не меняется): `--recalculate`.

Откат 012 — `db/rollback/012-ride-archive.sql`, тем же порядком, что у 011: остановить API, выполнить скрипт, вернуть прежний код. Он удаляет только три таблицы архива; сырой трек остаётся, и записи из него строятся заново той же командой. Если откатывается и 011, сначала выполняется скрипт 012: `ride_days` ссылается на `riders`.

```bash
cd ~/idre-cup/server
docker compose stop api
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/012-ride-archive.sql
```

Вход через Apple настраивать не нужно: сервер сам берёт открытые ключи Apple. Переменная `APPLE_AUDIENCE` в `.env` нужна, только если у приложения сменится идентификатор (по умолчанию `com.idemonter.idrecup`).

## Автообновление

`auto-update.sh` раз в 5 минут смотрит, нет ли нового на `main`, и ставит его сам:

- сервер не менялся (только приложение, документы) — просто `git pull`, без перезапуска;
- сервер менялся — ждёт зелёную проверку «Сервер» на GitHub (тесты на Postgres и сборка образа) для коммита на `main` с тем же сервером — проверка идёт для последнего коммита отправки, а не для каждого, — снимает копию базы через `backup.sh` (локально и на NAS), затем `git pull`, `APP_VERSION` в `.env`, `docker compose up -d --build`. Копия не снялась — не ставит и пробует в следующий запуск; не ответил только NAS — ставит, локальная копия есть;
- после запуска ждёт до 2 минут, пока `/health` ответит новой версией и `db:true`. Не ответил — откат на прошлый коммит, пересборка, плохой коммит запоминается в `~/.idre-cup/bad-commit` и больше не пробуется (следующий коммит пробуется);
- если в папке есть свои незакоммиченные правки или неотправленные коммиты — ничего не трогает и пишет об этом в лог;
- два запуска одновременно не идут (`flock`), трогает только свою папку и compose-проект `idre-cup`.

Строка для `crontab -e`:

```
*/5 * * * * /home/hermes/idre-cup/server/auto-update.sh >> /home/hermes/idre-cup-backups/auto-update.log 2>&1
```

Лог пишется только когда что-то происходит: `tail -20 ~/idre-cup-backups/auto-update.log`. Пересобрать вручную без новых коммитов: `./auto-update.sh --force`. Какая версия сейчас работает: `curl -s http://127.0.0.1:8080/health`.

## Копия базы

Ночную копию делает `backup.sh`: дамп в `~/idre-cup-backups` (14 дней) и, если в `.env` задан `BACKUP_NAS=user@host`, rsync по SSH-ключу в `idre-cup-backups` на NAS (90 дней). Строка для `crontab -e`:

```
45 3 * * * /home/hermes/idre-cup/server/backup.sh >> /home/hermes/idre-cup-backups/backup.log 2>&1
```

Восстановление:

```bash
gunzip -c ~/idre-cup-backups/idrecup_ДАТА.sql.gz | docker compose exec -T db psql -U idrecup -d idrecup
```

## Личный план

Своё жильё и занятия детей (лыжная школа) — `docs/spec-additions-family-2026-12.md`. План принадлежит профилю, а не группе: его видит только владелец, и при смене группы он остаётся. Файл с планом в репозиторий не кладём: в нём адрес и расписание семьи.

```bash
cd ~/idre-cup/server
docker compose exec -T api node src/plan-cli.js people                       # id профилей и их группы; у кого план — [план]
docker compose exec -T api node src/plan-cli.js set <id> <id> < ~/plan.json   # один план обоим родителям
docker compose exec -T api node src/plan-cli.js show <id>
docker compose exec -T api node src/plan-cli.js clear <id> <id>
```

План лежит в базе (таблица `rider_plans`) и попадает в ночную копию. Телефон получит его при следующем открытии приложения.

## Адрес в интернете

Телефонам нужен постоянный HTTPS-адрес. Его даёт свой туннель Cloudflare: контейнер `cloudflared` в этом же стеке ходит к API по сети стека (`http://api:8080`). С другими туннелями на машине он не пересекается. Адрес приложение берёт из настроек, поэтому сервер можно переносить без новой сборки.

1. Cloudflare Zero Trust → Networks → Tunnels → Create a tunnel, тип Cloudflared, имя `idre-cup`.
2. На шаге установки скопируйте токен (длинная строка после `--token`). Команду установки не запускайте: cloudflared уже есть в compose.
3. Public hostname: свой поддомен, Service `HTTP`, URL `api:8080`.
4. На сервере допишите в `.env` профиль и токен. Токен вводится без эха и не попадает в историю shell:

   ```bash
   cd ~/idre-cup/server
   read -rsp "Токен туннеля: " T && echo && printf 'COMPOSE_PROFILES=tunnel\nCLOUDFLARE_TUNNEL_TOKEN=%s\n' "$T" >> .env && unset T
   chmod 600 .env
   docker compose up -d
   docker compose logs cloudflared | grep -i registered   # четыре строки Registered tunnel connection
   curl https://<ваш поддомен>/health
   ```

С `COMPOSE_PROFILES=tunnel` в `.env` обычное обновление (`docker compose up -d --build`) поднимает и туннель. Отключить туннель: удалить строку `COMPOSE_PROFILES` и выполнить `docker compose stop cloudflared`.

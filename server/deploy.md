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
# сначала поздние миграции, от новой к старой: 017 (детские профили), 016 («Блеф»), 015 (ачивки), 014 (группы), 013 (личные планы), 012 (архив катания)
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/017-kids.sql
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/016-bluff.sql
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/015-achievements.sql
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/014-groups.sql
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

Миграция 014 (группы) превращает каждый нынешний кубок в группу с тем же названием и кодом приглашения; сам кубок остаётся в ней единственным кубком с теми же датами и призом, а все его участники — участниками группы и составом кубка. Ключи телефонов, участники, точки, дуэли, события и игры не трогаются: входить заново никому не нужно, обе нынешние сборки приложения работают как раньше. Данные не удаляются, старые колонки остаются, повторный запуск файла ничего не меняет. Делать после обновления ничего не нужно.

Сервер продолжает вести старые колонки (`participants.cup_id`, `cups.invite_code`, `cups.season_from`, `cups.season_to`). Поэтому если автообновление само вернуло прежний код на новую схему, люди входят, видят рейтинг и отправляют точки как раньше; не работают только создание кубка и вход новых людей по коду — до скрипта отката.

Откат 014 — `db/rollback/014-groups.sql`, тем же порядком: остановить API, выполнить скрипт, вернуть прежний код. Каждая группа снова становится одним кубком — своим текущим (незаконченным, иначе последним): в нём все её участники, код и даты сезона. Что теряется (состав кубков, сохранённые итоги прошедших кубков, связь прошлых кубков группы с людьми), написано в начале скрипта. Откаты идут от новой миграции к старой: 017 → 016 → 015 → 014 → 013 → 012 → 011. Личные планы (`rider_plans`, миграция 013) ни миграция 014, ни её откат не трогают: план принадлежит профилю, а не группе.

```bash
cd ~/idre-cup/server
docker compose stop api
docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/014-groups.sql
# затем вернуть на main код до групп: автообновление поставит его и запустит api
```

Откат 017 (детские профили) — `db/rollback/017-kids.sql`, тем же порядком. Что он возвращает и что теряется, написано в его начале. Важно: прежний код о детях не знает, и детский профиль становится обычным — с очками за скорость и без взрослого.

Откат 016 («Блеф») — `db/rollback/016-bluff.sql`, тем же порядком. Идущая партия и ответы сыгранных теряются, очки остаются: сыгранные партии становятся викторинами без вопросов.

Откат 015 (ачивки) — `db/rollback/015-achievements.sql`, тем же порядком. Он удаляет одну таблицу с датами полученных ачивок; после повторного применения сервер посчитает их заново по архиву. Если откатывается и 011, скрипт 015 выполняется раньше него: таблица ссылается на `riders`.

Итог кубка сервер сохраняет сам на следующий день после последнего дня кубка, в 12:00 по времени кубка (`cup.saveResultsHour` в `config/rules.json`): при запуске, раз в 10 минут и при первом обращении к кубку. После этого таблица, майки и короны кубка не пересчитываются: точки, пришедшие позже, в кубок уже не попадут (в зачёт сезона и в «Мои сезоны» — попадут). Если телефонам нужно больше времени, чтобы отправить трек последнего дня, час можно увеличить (например, 36 — до полудня второго дня) и перезапустить сервер до этого срока.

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

## Установка по ссылке

Детям младше 13 лет TestFlight недоступен, поэтому приложение ставится на их iPhone по закрытой ссылке (Ad Hoc). Файл принимает и отдаёт отдельный контейнер `install` (`server/install`): без доступа к базе, хранит только последнюю сборку. Что делать с телефонами и как запустить сборку — [docs/install-iphone.md](../docs/install-iphone.md).

Внутри `.ipa` лежат номера устройств, поэтому файл не кладём ни в репозиторий, ни в артефакты GitHub. Ключей два: `INSTALL_UPLOAD_KEY` — им сборка отправляет файл, `INSTALL_LINK_KEY` — часть ссылки на установку.

Настроить один раз, когда код уже на сервере:

1. Создать ключи и включить контейнер. Ключи не печатаются:

   ```bash
   cd ~/idre-cup/server
   printf 'INSTALL_UPLOAD_KEY=%s\nINSTALL_LINK_KEY=%s\n' "$(openssl rand -hex 32)" "$(openssl rand -hex 32)" >> .env
   sed -i 's/^COMPOSE_PROFILES=tunnel$/COMPOSE_PROFILES=tunnel,install/' .env
   grep '^COMPOSE_PROFILES=' .env        # должно быть tunnel,install
   docker compose up -d --build install
   docker compose logs install           # «раздача сборок слушает порт 8081»
   ```

2. Cloudflare Zero Trust → Networks → Tunnels → `idre-cup` → маршруты (Public hostnames) → добавить: тот же поддомен и домен, Path `^/install`, Service `HTTP`, URL `install:8081`. Новое правило должно стоять **выше** общего правила на `api:8080`: срабатывает первое подходящее.
3. Положить ключ отправки в GitHub: Settings → Secrets and variables → Actions → New repository secret, имя `INSTALL_UPLOAD_KEY`. Значение показать у себя на экране: `sed -n 's/^INSTALL_UPLOAD_KEY=//p' .env`.
4. Показать ссылку для телефонов (в чаты с посторонними не отправлять — по ней скачивается файл с номерами устройств):

   ```bash
   echo "https://idre.adamchyk.se/install/$(sed -n 's/^INSTALL_LINK_KEY=//p' .env)/"
   ```

Проверка снаружи: `curl -s -o /dev/null -w '%{http_code}\n' https://<ваш поддомен>/install/x/` отвечает 404, а ссылка из шага 4 открывает страницу.

Ссылка попала не туда — заменить `INSTALL_LINK_KEY` в `.env` на новый `openssl rand -hex 32` и выполнить `docker compose up -d install`: старая сразу перестаёт работать, установленные приложения остаются. Убрать раздачу совсем, вместе с файлом: `docker compose rm -sf install && docker volume rm idre-cup_install-data`, затем вернуть `COMPOSE_PROFILES=tunnel`.

## Копия базы

Ночную копию делает `backup.sh`: дамп в `~/idre-cup-backups` (14 дней) и, если в `.env` задан `BACKUP_NAS=user@host`, rsync по SSH-ключу в `idre-cup-backups` на NAS (90 дней). Строка для `crontab -e`:

```
45 3 * * * /home/hermes/idre-cup/server/backup.sh >> /home/hermes/idre-cup-backups/backup.log 2>&1
```

На дни поездки лучше снимать копию каждый час: вторая строка в том же `crontab -e`, после поездки её убрать.

```
15 9-22 * * * /home/hermes/idre-cup/server/backup.sh >> /home/hermes/idre-cup-backups/backup.log 2>&1
```

### Восстановление

Нужно, только если данные испорчены или машина новая. Если сервер просто не отвечает, база ни при чём — см. «Если во время поездки что-то сломалось».

Копия ставится в новую базу, а прежняя остаётся рядом под именем `idrecup_broken`. Лить копию прямо в работающую базу нельзя: таблицы и строки в ней уже есть, команда пройдёт с ошибками и ничего не вернёт. На новой машине сначала «Первый запуск», потом то же самое.

1. Выбрать копию (`ls -lh ~/idre-cup-backups`), остановить API и развернуть её. Телефоны в это время копят точки.

   ```bash
   cd ~/idre-cup/server
   COPY=~/idre-cup-backups/idrecup_ДАТА.sql.gz
   docker compose stop api
   docker compose exec -T db createdb -U idrecup idrecup_restored
   gunzip -c "$COPY" | docker compose exec -T db psql -q -o /dev/null -U idrecup -d idrecup_restored -v ON_ERROR_STOP=1 --single-transaction && echo "копия развёрнута"
   ```

2. Нет строки «копия развёрнута» — дальше не идти: убрать пустую базу (`docker compose exec -T db dropdb -U idrecup idrecup_restored`), взять другую копию и повторить шаг 1. Есть — вернуть точки, принятые после копии. Телефон помнит, что их уже отправил, и сам второй раз не пришлёт. Если прежняя база не читается или машина новая, этот шаг пропустить.

   ```bash
   docker compose exec -T db sh -c "psql -q -U idrecup -d idrecup -c 'copy track_points to stdout' | psql -U idrecup -d idrecup_restored -v ON_ERROR_STOP=1 \
     -c 'create table rescued (like track_points)' -c 'copy rescued from stdin' -c 'update rescued set participant_id = null' \
     -c 'insert into track_points select * from rescued where rider_id in (select id from riders) on conflict do nothing' -c 'drop table rescued'"
   ```

3. Поменять базы местами, запустить и проверить.

   ```bash
   docker compose exec -T db psql -U idrecup -d postgres -v ON_ERROR_STOP=1 -c "alter database idrecup rename to idrecup_broken" -c "alter database idrecup_restored rename to idrecup"
   docker compose start api
   sleep 5; docker compose exec -T api wget -qO- http://127.0.0.1:8080/health
   ```

Чего не будет: всего, кроме точек, что появилось после копии, — новых людей и телефонов, дуэлей, ставок, игр, настроек. Кто вошёл на телефоне после копии, входит заново. Архив последних трёх дней сервер досчитает сам за несколько секунд. Когда всё проверено, прежнюю базу можно удалить: `docker compose exec -T db dropdb -U idrecup idrecup_broken`.

## Если во время поездки что-то сломалось

**Главное: трек пишет сам телефон.** Без сервера и без связи запись идёт, точки лежат в телефоне и уходят сами, когда связь вернётся. Очки от этого не меняются: день, отправленный вечером, считается так же. Удалять приложение или выключать запись не нужно — с приложением удалится и неотправленный трек.

| Работает без сервера | Ждёт сервера |
|---|---|
| запись трека, свои спуски и скорость за день, карта и названия трасс | рейтинг, короны, дуэли, ставки, события, вечерние игры, «Блеф», телевизор, вход на новом телефоне |

Сроки, после которых точки в кубок не попадут: телефон досылает не больше трёх прошлых дней, а итог кубка сохраняется на следующий день после последнего, в 12:00. Последний вечер — всем открыть приложение при хорошей связи.

**До отъезда** проверить три вещи: вход на сервер по SSH с телефона или ноутбука *не из домашней сети* (по домашнему адресу из поездки не попасть), свежую копию в `~/idre-cup-backups` и почасовую строку в `crontab` (раздел «Копия базы»). И договориться, кто сможет дойти до машины.

**Что проверить с телефона**, по порядку:

1. Открывается ли любой сайт. Нет — дело в связи на горе, ничего делать не надо.
2. Открыть в браузере `https://idre.adamchyk.se/health`:

| Ответ | Что это | Что делать |
|---|---|---|
| `"ok":true` и `"db":true` | сервер работает | дело в телефоне: закрыть и открыть приложение; из профиля не выходить, пока трек не ушёл |
| `"db":false` | API работает, база нет | шаг 2 ниже |
| ошибка Cloudflare 502 | туннель работает, API нет | шаг 1 ниже |
| ошибка Cloudflare 530 (1033) | туннель не подключён: дома нет питания или интернета, машина выключена или встал `cloudflared` | машина доступна по SSH — шаги 1 и 3; нет — попросить того, кто рядом с ней, включить машину и роутер, контейнеры запустятся сами |
| страница не открывается совсем | сбой у Cloudflare или в сети | ждать, трек не пропадёт |

**Что делать на сервере** (SSH), по одному шагу, после каждого — снова `/health`:

```bash
cd ~/idre-cup/server
docker compose ps                      # 1. всё ли запущено; чего нет — поднимет следующая команда
docker compose up -d
docker compose restart db api          # 2. не ответило — перезапустить базу и API, данные не теряются
docker compose restart cloudflared     # 3. изнутри отвечает (проверка строкой ниже), снаружи нет
docker compose exec -T api wget -qO- http://127.0.0.1:8080/health
docker compose logs --tail 50 api      # 4. всё ещё нет — что пишет сервер
df -h /                                #    и не кончилось ли место
tail -20 ~/idre-cup-backups/auto-update.log   # не встало ли только что обновление
```

Перезапуск посреди дня или игры безопасен: телефоны дошлют точки, викторина и «Блеф» продолжатся с того же места.

Чего не делать: `docker compose down -v` (стирает базу), восстановление из копии «на всякий случай», слияние серверных изменений в `main` в день катания (сервер обновится сам, посреди дня).

Проверить всё это без настоящего сервера: `node tools/rehearsal.js` — три дня кубка с обрывами связи, падениями и копией базы, около минуты; `node tools/rehearsal-load.js` — ответы при 16 телефонах разом. Обоим нужен только Docker, рабочий сервер они не трогают.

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

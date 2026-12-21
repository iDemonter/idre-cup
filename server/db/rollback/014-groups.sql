-- Откат миграции 014-groups.sql: схема возвращается к виду после 012-ride-archive.sql (013-plans.sql не трогается).
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную, порядок важен:
--
--   1. docker compose stop api        — телефоны видят «нет связи», копят точки и ничего не стирают;
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/014-groups.sql
--   3. вернуть на main код до групп: сервер поставит его и запустит api сам.
--
-- Скрипту нужна только база. Запускать его, пока работает новый код, нельзя: тот перестанет находить свои таблицы.
-- Если прежний код уже стоит, а файла в папке нет: git show <коммит с группами>:server/db/rollback/014-groups.sql | docker compose exec -T db psql …
-- Откаты идут от новой миграции к старой: если откатываются и 013, 012, 011, этот файл выполняется первым.
-- Личные планы (rider_plans, миграция 013) он не трогает.
--
-- Что вернётся: «кубок» снова хранит код приглашения и даты сезона, участник снова принадлежит кубку.
-- Каждая группа остаётся своим текущим кубком (незаконченным, иначе последним): в нём все её участники.
-- Что потеряется, потому что прежней схеме это негде хранить:
--   - название группы, если оно отличалось от названия кубка;
--   - состав кубка: в таблицу снова попадают все участники группы;
--   - сохранённые итоги прошедших кубков (таблица cup_results) — итоги снова считаются из трека на лету;
--   - связь прошлых кубков группы с людьми: строки прошлых кубков, их дуэли, события и игры остаются в базе,
--     но участников у таких кубков нет, а код приглашения заменён заглушкой. Если 014 потом применить снова,
--     каждый такой кубок станет отдельной пустой группой.

begin;

-- Текущий кубок каждой группы: незаконченный, иначе последний (то же правило, что в group-store.js).
create temporary table rollback_current on commit drop as
select distinct on (group_id) group_id, id as cup_id
from cups
order by group_id,
         (starts_on is null or (now() at time zone timezone)::date < starts_on + days) desc,
         starts_on desc nulls last, created_at desc, id;

-- Участники — в текущий кубок своей группы.
update participants p set cup_id = cur.cup_id
from rollback_current cur
where cur.group_id = p.group_id and p.cup_id <> cur.cup_id;

-- Код и даты сезона группы — её текущему кубку; остальным кубкам заглушка, которой нет ни у кого.
update cups set invite_code = null;

update cups c set invite_code = g.invite_code, season_from = g.season_from, season_to = g.season_to
from groups g
join rollback_current cur on cur.group_id = g.id
where c.id = cur.cup_id;

update cups set invite_code = 'X' || upper(substr(md5(id::text), 1, 9)) where invite_code is null;
alter table cups alter column invite_code set not null;

drop table cup_results;
drop table cup_members;

drop index if exists participants_group_rider_idx;
drop index if exists participants_group_idx;
drop index if exists cups_open_idx;
drop index if exists cups_group_idx;
alter table participants drop column group_id;
alter table cups drop column group_id;
alter table cups drop column resort;

drop table groups;

delete from schema_migrations where name = '014-groups.sql';

commit;

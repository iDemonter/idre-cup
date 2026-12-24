-- Откат миграции 018-missions.sql: схема возвращается к виду после 017-kids.sql.
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную, порядок важен:
--
--   1. docker compose stop api
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/018-missions.sql
--   3. вернуть на main код до «Тайных заданий»: сервер поставит его и запустит api сам.
--
-- Откаты идут от новой миграции к старой: этот файл выполняется раньше 017.
--
-- Что потеряется: задания сегодняшнего дня и идущая партия. Очки сыгранных партий остаются в кубке:
-- прежний код вида «missions» не знает, поэтому такие партии становятся викторинами без вопросов.

begin;

delete from games where kind = 'missions' and status = 'open';
update games set kind = 'quiz', questions = '[]', state = null, code = null where kind = 'missions';
drop table if exists missions;
drop table if exists mission_days;
alter table games drop constraint if exists games_kind_check;
alter table games add constraint games_kind_check check (kind in ('reaction', 'quiz', 'bluff'));
delete from schema_migrations where name = '018-missions.sql';

commit;

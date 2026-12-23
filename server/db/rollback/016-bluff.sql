-- Откат миграции 016-bluff.sql: схема возвращается к виду после 015-achievements.sql.
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную, порядок важен:
--
--   1. docker compose stop api
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/016-bluff.sql
--   3. вернуть на main код до «Блефа»: сервер поставит его и запустит api сам.
--
-- Откаты идут от новой миграции к старой: этот файл выполняется раньше 015.
--
-- Что потеряется: идущая партия «Блефа», вопросы и ответы сыгранных. Очки сыгранных партий остаются в кубке:
-- прежний код вида «bluff» не знает, поэтому такие партии становятся викторинами без вопросов.

begin;

delete from games where kind = 'bluff' and status = 'open';
update games set kind = 'quiz', questions = '[]' where kind = 'bluff';
drop index if exists games_open_code_idx;
drop index if exists games_code_idx;
alter table games drop column if exists code;
alter table games drop column if exists state;
alter table games drop constraint if exists games_kind_check;
alter table games add constraint games_kind_check check (kind in ('reaction', 'quiz'));
delete from schema_migrations where name = '016-bluff.sql';

commit;

-- Откат миграции 017-kids.sql: схема возвращается к виду после 016-bluff.sql.
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную, порядок важен:
--
--   1. docker compose stop api
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/017-kids.sql
--   3. вернуть на main код до детских профилей: сервер поставит его и запустит api сам.
--
-- Откаты идут от новой миграции к старой: этот файл выполняется раньше 016.
--
-- Что потеряется: связь детей со взрослым и время согласия. Детские профили становятся обычными: телефоны детей
-- остаются в них, треки на месте, но прежний код снова даёт им очки за скорость, а взрослый ими не управляет.
-- Повторное применение 017 связь не вернёт. Если это не подходит, сначала удалите детские профили в приложении.

begin;

drop index if exists riders_guardian_idx;
alter table riders drop constraint if exists riders_guardian_check;
alter table riders drop column if exists guardian_consent_at;
alter table riders drop column if exists guardian_id;
delete from schema_migrations where name = '017-kids.sql';

commit;

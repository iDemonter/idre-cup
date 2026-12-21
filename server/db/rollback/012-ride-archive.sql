-- Откат миграции 012-ride-archive.sql: таблицы архива катания удаляются, остальная схема не меняется.
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную:
--
--   1. docker compose stop api
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/012-ride-archive.sql
--   3. вернуть на main код до архива: сервер поставит его и запустит api сам.
--
-- Запускать, пока работает новый код, нельзя: приём трека продолжит работать (ошибка архива его не роняет),
-- но запросы /v1/profile/seasons… начнут отвечать ошибкой.
-- Если откатывается и 011-profiles.sql, этот файл выполняется первым: ride_days ссылается на riders.
--
-- Что потеряется: записи дней, спусков и трасс. Сырой трек (track_points) не трогается, и записи
-- строятся из него заново: применить 012 и выполнить docker compose exec api node src/backfill-archive.js.
-- Записи при этом посчитаются нынешними правилами и разбором, а не теми, что действовали в день катания.

begin;

drop table if exists ride_trail_passes;
drop table if exists ride_runs;
drop table if exists ride_days;

delete from schema_migrations where name = '012-ride-archive.sql';

commit;

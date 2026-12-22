-- Откат миграции 015-achievements.sql: схема возвращается к виду после 014-groups.sql.
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную, порядок важен:
--
--   1. docker compose stop api        — телефоны видят «нет связи», копят точки и ничего не стирают;
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/015-achievements.sql
--   3. вернуть на main код до ачивок: сервер поставит его и запустит api сам.
--
-- Откаты идут от новой миграции к старой: если откатывается и 014, этот файл выполняется первым.
--
-- Что потеряется: даты полученных ачивок. Если 015 потом применить снова, сервер посчитает их заново по архиву;
-- не вернутся только те, чьих данных больше нет (удалённая группа, пересчитанный архив).

begin;

drop table if exists rider_achievements;
delete from schema_migrations where name = '015-achievements.sql';

commit;

-- Откат миграции 013-plans.sql: таблица личных планов убирается.
-- Нужен перед откатом 011-profiles.sql (rider_plans ссылается на riders). Запуск вручную, как и 011:
--
--   docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/013-plans.sql
--
-- Что потеряется: положенные планы. Их кладут заново командой src/plan-cli.js из своего plan.json.

begin;
drop table if exists rider_plans;
delete from schema_migrations where name = '013-plans.sql';
commit;

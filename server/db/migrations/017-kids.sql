-- Детский профиль (docs/spec-additions-kids-2026-12.md).
-- guardian_id — взрослый, который создал профиль и распоряжается им; есть взрослый — профиль детский.
-- guardian_consent_at — когда взрослый подтвердил согласие. Возраст ребёнка сервер не хранит.

alter table riders add column if not exists guardian_id uuid references riders (id);
alter table riders add column if not exists guardian_consent_at timestamptz;

alter table riders drop constraint if exists riders_guardian_check;
alter table riders add constraint riders_guardian_check
  check ((guardian_id is null) = (guardian_consent_at is null) and guardian_id is distinct from id);

create index if not exists riders_guardian_idx on riders (guardian_id) where guardian_id is not null;

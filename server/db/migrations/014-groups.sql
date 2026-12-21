-- Группа и кубок как событие в группе (docs/spec-additions-profiles-2026-12.md, шаг 3).
-- Раньше таблица cups хранила сразу две вещи: состав с кодом приглашения и даты недели с призом.
-- Теперь: groups — постоянная группа (название, код, даты сезона); participants — участие профиля в группе
-- (id участника прежний и больше не меняется от кубка к кубку); cups — кубок в группе; cup_members — состав кубка;
-- cup_results — сохранённый итог прошедшего кубка.
--
-- Нынешний кубок становится группой с тем же названием и кодом и остаётся в ней единственным кубком: те же id,
-- даты, приз, жильё. Все его участники — в группе и в составе кубка. Ключи, участники, точки, дуэли, ставки,
-- события и игры не трогаются: дуэли, события и игры по-прежнему ссылаются на свой кубок.
--
-- Файл можно выполнить повторно: второй запуск ничего не меняет. Данные не удаляются.
-- Старые колонки остаются, и сервер продолжает их вести (group-store.js, syncLegacy), чтобы прежний код сервера,
-- если на него придётся вернуться, узнал каждого и до скрипта отката:
--   participants.cup_id — текущий кубок группы участника;
--   cups.invite_code    — код группы у её текущего кубка (у прошлых кубков группы пусто);
--   cups.season_from, cups.season_to — даты сезона группы у её текущего кубка.
-- Откат: db/rollback/014-groups.sql.

-- 1. Группа.
create table if not exists groups (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  -- Код приглашения: один на группу, по нему входят и прежние сборки приложения.
  invite_code text not null unique,
  -- Свои даты сезона группы (пусто — по умолчанию из rules.json, season.from / season.to).
  season_from date,
  season_to   date,
  created_at  timestamptz not null default now()
);

-- 2. Кубок и участник ссылаются на группу. Курорт кубка — идентификатор из каталога курортов.
alter table cups add column if not exists group_id uuid references groups (id) on delete cascade;
alter table cups add column if not exists resort text not null default 'idre-fjall';
alter table participants add column if not exists group_id uuid references groups (id) on delete cascade;

-- Кубки, которые этот запуск превращает в группы. При повторном запуске список пуст, и шаги 3–5 ничего не делают.
create temporary table groups_014_new as select id as cup_id from cups where group_id is null;

-- 3. Каждому кубку без группы — своя группа: название, код и даты сезона переезжают в неё.
with source as (
  select c.id as cup_id, gen_random_uuid() as group_id, c.name, c.season_from, c.season_to, c.created_at,
         -- кода нет только у строки, которую оставил скрипт отката; такая группа получает заглушку
         coalesce(c.invite_code, 'X' || upper(substr(md5(c.id::text), 1, 9))) as invite_code
  from cups c
  where c.group_id is null
), created as (
  insert into groups (id, name, invite_code, season_from, season_to, created_at)
  select group_id, name, invite_code, season_from, season_to, created_at
  from source
)
update cups c set group_id = source.group_id
from source
where c.id = source.cup_id;

-- 4. Участники кубка — участники его группы.
update participants p set group_id = c.group_id
from cups c
where c.id = p.cup_id and p.group_id is null;

alter table cups alter column group_id set not null;
alter table participants alter column group_id set not null;
-- Код теперь у группы: в cups он остаётся копией только у текущего кубка группы.
alter table cups alter column invite_code drop not null;

create index if not exists cups_group_idx on cups (group_id);
-- Кубок без даты начала — пробный режим группы для прежних сборок; он в группе один.
create unique index if not exists cups_open_idx on cups (group_id) where starts_on is null;
create index if not exists participants_group_idx on participants (group_id);
-- Один профиль состоит в группе один раз (удалённые участия не считаются).
create unique index if not exists participants_group_rider_idx on participants (group_id, rider_id) where removed_at is null;

-- 5. Состав кубка: кто едет. В таблицу, пары и события попадает только он.
create table if not exists cup_members (
  cup_id         uuid not null references cups (id) on delete cascade,
  participant_id uuid not null references participants (id) on delete cascade,
  added_at       timestamptz not null default now(),
  primary key (cup_id, participant_id)
);

create index if not exists cup_members_participant_idx on cup_members (participant_id);

-- Все участники нынешнего кубка — в его составе (и удалённые: они остаются в истории, в зачёт не идут).
insert into cup_members (cup_id, participant_id, added_at)
select p.cup_id, p.id, p.joined_at
from participants p
join groups_014_new n on n.cup_id = p.cup_id
on conflict do nothing;

drop table groups_014_new;

-- 6. Сохранённый итог прошедшего кубка: итоговая таблица, майки, короны, рейтинг каждого дня.
--    Пишется один раз (src/group-store.js, saveResults) и больше не пересчитывается.
create table if not exists cup_results (
  cup_id        uuid primary key references cups (id) on delete cascade,
  saved_at      timestamptz not null default now(),
  -- rules.version, которым посчитан итог.
  rules_version integer not null,
  results       jsonb not null
);

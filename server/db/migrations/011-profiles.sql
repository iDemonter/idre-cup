-- Профиль живёт отдельно от кубка (docs/spec-additions-profiles-2026-12.md, шаг 1).
-- Раньше человек был строкой participants одного кубка, а ключ телефона, аватар и код возврата лежали в ней же.
-- Теперь: riders — профиль, rider_keys — ключи его телефонов, rider_logins — вход через Apple (позже Google),
-- participants — участие профиля в кубке, track_points принадлежат профилю.
--
-- Файл можно выполнить повторно: второй запуск ничего не меняет. Данные не удаляются.
-- Старые колонки participants (device_token_hash, avatar, avatar_version, restore_code_hash, restore_expires)
-- и track_points.participant_id остаются на месте, сервер их больше не читает. В device_token_hash он продолжает
-- писать ключ, выданный прежними запросами (/v1/cups, /v1/join, /v1/restore): если сервер придётся вернуть
-- на прежний код, тот узнает каждого и до скрипта отката.
-- Откат: db/rollback/011-profiles.sql.

-- 1. Профиль: один человек.
create table if not exists riders (
  id                uuid primary key default gen_random_uuid(),
  name              text not null,
  -- Аватар: небольшая картинка (JPEG или PNG). avatar_version растёт при каждой замене.
  avatar            bytea,
  avatar_version    integer not null default 0,
  -- Код возврата: одноразовый, живёт сутки. В базе только хеш.
  restore_code_hash text,
  restore_expires   timestamptz,
  -- Код выдал себе сам владелец (а не админ кубка за него): только такой код добавляет телефон,
  -- не отключая прежние. Перенесённые коды считаются выданными админом.
  restore_by_owner  boolean not null default false,
  created_at        timestamptz not null default now(),
  -- Профиль удалён владельцем: имя, аватар, ключи, входы и треки стёрты, строка остаётся ради истории кубков.
  deleted_at        timestamptz
);

-- 2. Участие в кубке ссылается на профиль.
alter table participants add column if not exists rider_id uuid references riders (id);

-- 3. Каждому существующему участнику — свой профиль: имя, аватар и код возврата переезжают в него.
--    Номер версии аватара сохраняется: телефоны кешируют картинку по нему.
with source as (
  select id as participant_id, gen_random_uuid() as rider_id, name, avatar, avatar_version,
         restore_code_hash, restore_expires, joined_at
  from participants
  where rider_id is null
), created as (
  insert into riders (id, name, avatar, avatar_version, restore_code_hash, restore_expires, created_at)
  select rider_id, name, avatar, avatar_version, restore_code_hash, restore_expires, joined_at
  from source
)
update participants p set rider_id = source.rider_id
from source
where p.id = source.participant_id;

alter table participants alter column rider_id set not null;
-- Ключ телефона теперь лежит в rider_keys; у новых участников эта колонка пустая.
alter table participants alter column device_token_hash drop not null;

create index if not exists participants_rider_idx on participants (rider_id);
-- Один профиль участвует в кубке один раз (удалённые участия не считаются).
create unique index if not exists participants_cup_rider_idx on participants (cup_id, rider_id) where removed_at is null;

-- 4. Ключи устройств: у профиля их может быть несколько. В базе только хеш ключа.
create table if not exists rider_keys (
  id                    uuid primary key default gen_random_uuid(),
  rider_id              uuid not null references riders (id) on delete cascade,
  key_hash              text not null unique,
  -- Как телефон назвал себя при входе («iPhone Ивана»); у перенесённых ключей пусто.
  label                 text,
  -- Какой кубок выбран на этом телефоне. Пусто или участие удалено — берётся последний кубок профиля.
  active_participant_id uuid references participants (id) on delete set null,
  created_at            timestamptz not null default now(),
  last_used_at          timestamptz,
  revoked_at            timestamptz
);

create index if not exists rider_keys_rider_idx on rider_keys (rider_id);

-- Ключи нынешних телефонов переносятся как есть: заново никто не входит.
-- Ключ участника, которого уже удалили из кубка, переносится отключённым: он не работал и не начинает работать.
insert into rider_keys (rider_id, key_hash, active_participant_id, created_at, revoked_at)
select p.rider_id, p.device_token_hash, p.id, p.joined_at, p.removed_at
from participants p
where p.device_token_hash is not null
  -- заглушки, которые ставит скрипт отката: это не ключи
  and p.device_token_hash not like 'rollback-%'
on conflict (key_hash) do nothing;

-- 5. Внешние способы входа. subject — постоянный идентификатор человека у поставщика. Почта не хранится.
create table if not exists rider_logins (
  id           uuid primary key default gen_random_uuid(),
  rider_id     uuid not null references riders (id) on delete cascade,
  provider     text not null check (provider in ('apple', 'google')),
  subject      text not null,
  created_at   timestamptz not null default now(),
  last_used_at timestamptz,
  unique (provider, subject),
  -- У профиля один вход от каждого поставщика.
  unique (rider_id, provider)
);

-- 6. Одноразовые значения для входа через поставщика: сервер выдаёт, телефон вкладывает в запрос к Apple,
--    при входе строка удаляется. В базе только хеш.
create table if not exists login_nonces (
  nonce_hash text primary key,
  expires_at timestamptz not null
);

-- 7. Трек принадлежит профилю: день виден во всех кубках человека.
-- Внешний ключ добавляется после заполнения: так он проверяется один раз на всю таблицу, а не на каждую строку.
alter table track_points add column if not exists rider_id uuid;

update track_points t set rider_id = p.rider_id
from participants p
where p.id = t.participant_id and t.rider_id is null;

alter table track_points alter column rider_id set not null;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conrelid = 'track_points'::regclass and conname = 'track_points_rider_id_fkey'
  ) then
    alter table track_points add constraint track_points_rider_id_fkey
      foreign key (rider_id) references riders (id) on delete cascade;
  end if;
end $$;

-- Первичный ключ (participant_id, ts) → (rider_id, ts): одна точка времени у человека одна,
-- в скольких бы кубках он ни состоял. Его индекс и есть индекс по профилю и времени.
do $$
begin
  if not exists (
    select 1
    from pg_constraint c
    where c.conrelid = 'track_points'::regclass and c.contype = 'p'
      and (
        select array_agg(a.attname::text order by k.position)
        from unnest(c.conkey) with ordinality as k(attnum, position)
        join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.attnum
      ) = array['rider_id', 'ts']
  ) then
    alter table track_points drop constraint if exists track_points_pkey;
    alter table track_points add constraint track_points_pkey primary key (rider_id, ts);
  end if;
end $$;

-- participant_id остаётся справкой «через какой кубок пришла точка» и нужен только для отката.
-- Профиль без кубка присылает точки без него; удаление кубка больше не уносит трек.
alter table track_points alter column participant_id drop not null;
alter table track_points drop constraint if exists track_points_participant_id_fkey;
alter table track_points add constraint track_points_participant_id_fkey
  foreign key (participant_id) references participants (id) on delete set null;

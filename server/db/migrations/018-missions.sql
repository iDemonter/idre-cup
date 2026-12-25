-- «Тайные задания» (docs/spec-additions-party-2026-12.md). Список заданий — config/missions.json, партия — строка games.
alter table games drop constraint if exists games_kind_check;
alter table games add constraint games_kind_check check (kind in ('reaction', 'quiz', 'bluff', 'missions'));

-- День, в который задания уже розданы. tasks — номера заданий этого дня без имён: по ним они не повторяются в кубке.
create table if not exists mission_days (
  cup_id     uuid not null references cups (id) on delete cascade,
  day        date not null,
  tasks      jsonb not null default '[]',
  issued_at  timestamptz not null default now(),
  primary key (cup_id, day)
);

-- Чьё задание и кто в нём назван. Строки стираются на следующий день в полдень.
create table if not exists missions (
  id              uuid primary key default gen_random_uuid(),
  cup_id          uuid not null references cups (id) on delete cascade,
  day             date not null,
  participant_id  uuid not null references participants (id) on delete cascade,
  target_id       uuid not null references participants (id) on delete cascade,
  task            text not null,
  replaced        boolean not null default false,
  done_at         timestamptz,
  unique (cup_id, day, participant_id),
  check (participant_id <> target_id)
);

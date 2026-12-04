-- Ставки зрителей на дуэль: остальные участники кубка ставят очко на одного из двоих.
-- Одна ставка на дуэль от человека; пока приём открыт, её можно поменять.
create table if not exists duel_bets (
  duel_id        uuid not null references duels (id) on delete cascade,
  participant_id uuid not null references participants (id) on delete cascade,
  pick_id        uuid not null references participants (id) on delete cascade,
  stake          integer not null,
  created_at     timestamptz not null default now(),
  primary key (duel_id, participant_id)
);

-- Личный план участника: своё жильё и занятия (лыжная школа детей и т. п.).
-- Видит только сам участник (GET /v1/me). Кладёт владелец сервера командой src/plan-cli.js, через API не пишется.
create table if not exists participant_plans (
  participant_id uuid primary key references participants (id) on delete cascade,
  plan           jsonb not null,
  updated_at     timestamptz not null default now()
);

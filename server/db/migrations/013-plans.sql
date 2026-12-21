-- Личный план: своё жильё и занятия (лыжная школа детей и т. п.).
-- Принадлежит профилю (riders), а не участию в кубке: человек может быть без группы или в нескольких,
-- план при этом не теряется. Видит только сам владелец (GET /v1/me, GET /v1/profile).
-- Кладёт владелец сервера командой src/plan-cli.js, через API не пишется. Удаление профиля стирает и план.
create table if not exists rider_plans (
  rider_id   uuid primary key references riders (id) on delete cascade,
  plan       jsonb not null,
  updated_at timestamptz not null default now()
);

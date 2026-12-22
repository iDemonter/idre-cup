-- Полученные ачивки (docs/spec-additions-achievements-2026-12.md): профиль, ачивка, уровень и день, когда условие
-- выполнено. Считает src/achievements.js по архиву катания, кубкам, дуэлям и викторинам.
--
-- Строка пишется один раз и больше не меняется: пересчёт архива, новые пороги и удаление группы медаль не отбирают.
-- Прогресс не хранится, он считается при запросе.
--
-- Только новая таблица: существующие не меняются, данные не трогаются. Файл можно выполнить повторно.
-- Откат: db/rollback/015-achievements.sql.
create table if not exists rider_achievements (
  -- Удаление профиля мягкое, каскад при нём не срабатывает: строки стирает DELETE /v1/profile (profiles.js).
  rider_id      uuid not null references riders (id) on delete cascade,
  -- Идентификатор из config/achievements.json и уровень с 1.
  achievement   text not null,
  level         smallint not null check (level >= 1),
  -- День выполнения условия по местному времени места или кубка.
  earned_on     date not null,
  -- Порог, который был взят: каталог трасс и длина кубка меняются, запись нет.
  target        integer not null,
  -- Курорт каталога, если ачивка про курорт.
  place         text,
  -- config/achievements.json, version: какими правилами выдано.
  rules_version integer not null,
  created_at    timestamptz not null default now(),
  primary key (rider_id, achievement, level)
);

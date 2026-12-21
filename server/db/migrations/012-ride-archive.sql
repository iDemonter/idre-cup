-- Архив катания (docs/spec-additions-profiles-2026-12.md, «Дни и спуски»): сервер хранит итог дня,
-- каждый спуск и подъём и каждую пройденную трассу, а не считает их заново из трека.
-- Записи строит src/archive.js, пишет src/archive-store.js: при приёме точек и командой
-- node src/backfill-archive.js (прошлые дни).
--
-- Только новые таблицы: существующие не меняются, данные не трогаются. Файл можно выполнить повторно.
-- Откат: db/rollback/012-ride-archive.sql.

-- 1. День катания: одна запись на профиль, местную дату и место.
create table if not exists ride_days (
  id               uuid primary key default gen_random_uuid(),
  rider_id         uuid not null references riders (id) on delete cascade,
  -- Дата по местному времени места и пояс, по которому она взята.
  local_date       date not null,
  time_zone        text not null,
  -- Идентификатор курорта каталога или 'off' (вне каталога).
  place            text not null,
  -- Центр катания: только у дня вне каталога.
  center_lat       double precision,
  center_lon       double precision,
  vertical_m       integer not null,
  runs             integer not null,
  lifts            integer not null,
  top_speed_mps    double precision not null,
  -- Путь на спусках и весь путь дня (со спусками, подъёмами и перегонами, без дороги на машине).
  distance_m       integer not null,
  total_distance_m integer not null,
  moving_s         integer not null,
  -- Отпечаток исходных точек: запись меняется, только когда он изменился.
  source_count     integer not null,
  source_last      timestamptz not null,
  -- Чем посчитано: rules.version и PARSER_VERSION из src/archive.js.
  rules_version    integer not null,
  parser_version   integer not null,
  updated_at       timestamptz not null default now(),
  -- Он же индекс для списка дней и итогов сезона: профиль и диапазон дат.
  unique (rider_id, local_date, place),
  check ((place = 'off') = (center_lat is not null and center_lon is not null))
);

-- 2. Спуск или подъём внутри дня, по порядку времени.
create table if not exists ride_runs (
  day_id        uuid not null references ride_days (id) on delete cascade,
  seq           smallint not null,
  kind          text not null check (kind in ('run', 'lift')),
  started_at    timestamptz not null,
  ended_at      timestamptz not null,
  vertical_m    double precision not null,
  distance_m    double precision not null,
  top_speed_mps double precision not null,
  -- Только у подъёма, если лифт опознан.
  lift_name     text,
  lift_kind     text,
  primary key (day_id, seq)
);

-- 3. Пройденная трасса: у спуска их обычно одна или ни одной, изредка две подряд.
--    Номер, имя и длина трассы хранятся здесь, а не берутся из каталога при чтении:
--    каталог меняется, прошлое меняться не должно.
create table if not exists ride_trail_passes (
  day_id         uuid not null,
  seq            smallint not null,
  -- Порядок трасс внутри одного спуска.
  pass           smallint not null,
  trail_id       text not null,
  trail_label    text,
  trail_name     text,
  trail_length_m integer,
  started_at     timestamptz not null,
  ended_at       timestamptz not null,
  -- Зачётное время по створам.
  seconds        double precision not null,
  primary key (day_id, seq, pass),
  foreign key (day_id, seq) references ride_runs (day_id, seq) on delete cascade
);

-- История по трассе и лучшее время на ней.
create index if not exists ride_trail_passes_trail_idx on ride_trail_passes (trail_id, seconds);

// «Мои сезоны» (docs/spec-additions-profiles-2026-12.md): личная статистика профиля из архива катания.
// Кубок не нужен. Видит только владелец: каждый запрос читает записи профиля, чей ключ пришёл в заголовке.
// Читаются только таблицы архива (ride_days, ride_runs, ride_trail_passes) и точки трека для повтора дня.
// Форматы ответов описаны в API.md, раздел «Мои сезоны».

import { OFF_CATALOG } from "./archive.js";
import { createArchiveStore } from "./archive-store.js";
import { resortOf } from "./season.js";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const OFF_NAME = "Другое место"; // как в /v1/season
const ALL = "all";
// «Сегодня» для выбора текущего сезона: у профиля без кубка своего пояса нет.
const TODAY_ZONE = "Europe/Stockholm";
const REPLAY_STEP = 5;

const DAY_COLUMNS = `d.id, to_char(d.local_date, 'YYYY-MM-DD') as date, d.time_zone, d.place, d.center_lat, d.center_lon,
  d.vertical_m, d.runs, d.lifts, d.top_speed_mps, d.distance_m, d.total_distance_m, d.moving_s,
  extract(epoch from d.updated_at)::float8 as updated_at`;

/** Сезон личной статистики: зима с 1 июля по 30 июня. Идентификатор — год, в котором она началась. */
const seasonOfDate = (date) => (Number(date.slice(5, 7)) >= 7 ? Number(date.slice(0, 4)) : Number(date.slice(0, 4)) - 1);
const seasonJson = (year) => ({
  id: String(year),
  name: `${year}/${String((year + 1) % 100).padStart(2, "0")}`,
  from: `${year}-07-01`,
  to: `${year + 1}-06-30`,
});

/**
 * Подключает запись архива и запросы «Моих сезонов».
 * @returns хранилище архива: note(riderId, times) зовёт приём трека, остальное — тесты и запуск сервера.
 */
export function mountMySeasons(app, { db, rules, resorts, riderAuth, ApiError }) {
  const store = createArchiveStore({ db, resorts, rules });
  app.locals.archive = store;

  const resortInfo = new Map(resorts.map((resort) => [resort.id, resort]));
  const trailInfo = new Map(resorts.flatMap((resort) => resort.info.map((trail) => [trail.id, trail])));
  const placeName = (place) => (place === OFF_CATALOG ? OFF_NAME : resortInfo.get(place)?.name ?? place);
  const round = (value, digits) => Math.round(value * 10 ** digits) / 10 ** digits;

  const dayJson = (row) => ({
    id: row.id,
    date: row.date,
    timeZone: row.time_zone,
    resort: row.place === OFF_CATALOG ? null : row.place,
    place: placeName(row.place),
    lat: row.center_lat,
    lon: row.center_lon,
    vertical: row.vertical_m,
    runs: row.runs,
    lifts: row.lifts,
    topSpeed: row.top_speed_mps,
    distance: row.distance_m,
    totalDistance: row.total_distance_m,
    movingTime: row.moving_s,
    updatedAt: row.updated_at,
  });
  const dayRef = (row) => ({ id: row.id, date: row.date, resort: row.place === OFF_CATALOG ? null : row.place, place: placeName(row.place) });
  const totalsOf = (rows) => ({
    days: new Set(rows.map((row) => row.date)).size,
    vertical: rows.reduce((sum, row) => sum + row.vertical_m, 0),
    runs: rows.reduce((sum, row) => sum + row.runs, 0),
  });

  // Архив читается после того, как досчитано всё, что ждёт у этого профиля: только что отправленный трек уже виден.
  async function fresh(req, _res, next) {
    await store.flush(req.rider.id);
    next();
  }

  function seasonRange(value) {
    if (value === undefined || value === ALL) return { id: ALL, from: null, to: null };
    if (typeof value !== "string" || !/^\d{4}$/.test(value)) {
      throw new ApiError(400, "bad_season", "Сезон: год начала (2026 для 2026/27) или all");
    }
    return seasonJson(Number(value));
  }

  const loadDays = async (riderId, range) =>
    (
      await db.query(
        `select ${DAY_COLUMNS} from ride_days d
         where d.rider_id = $1 and ($2::date is null or d.local_date between $2::date and $3::date)
         order by d.local_date desc, d.updated_at desc`,
        [riderId, range.from, range.to],
      )
    ).rows;

  const PASS_COLUMNS = `p.trail_id, p.trail_label, p.trail_name, p.trail_length_m, p.seconds, p.seq,
    extract(epoch from p.started_at)::float8 as start, extract(epoch from p.ended_at)::float8 as "end",
    d.id, to_char(d.local_date, 'YYYY-MM-DD') as date, d.place`;

  // --- Список сезонов, в которых есть дни. Текущий сезон есть всегда, даже пустой.
  app.get("/v1/profile/seasons", riderAuth, fresh, async (req, res) => {
    const rows = await loadDays(req.rider.id, { from: null, to: null });
    const today = new Intl.DateTimeFormat("sv-SE", { timeZone: TODAY_ZONE, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
    const current = seasonOfDate(today);
    const years = new Set([current, ...rows.map((row) => seasonOfDate(row.date))]);
    res.json({
      current: String(current),
      seasons: [...years]
        .sort((a, b) => b - a)
        .map((year) => ({ ...seasonJson(year), ...totalsOf(rows.filter((row) => seasonOfDate(row.date) === year)) })),
      all: totalsOf(rows),
    });
  });

  // --- Один сезон или всё время: итоги, рекорды, дни, трассы.
  app.get("/v1/profile/seasons/:season", riderAuth, fresh, async (req, res) => {
    const range = seasonRange(req.params.season);
    const rows = await loadDays(req.rider.id, range);
    const passes = (
      await db.query(
        `select ${PASS_COLUMNS} from ride_trail_passes p join ride_days d on d.id = p.day_id
         where d.rider_id = $1 and ($2::date is null or d.local_date between $2::date and $3::date)
         order by p.started_at`,
        [req.rider.id, range.from, range.to],
      )
    ).rows;

    const best = (value) => rows.reduce((top, row) => (top === null || value(row) > value(top) ? row : top), null);
    const fastest = best((row) => row.top_speed_mps);
    const places = new Map();
    for (const row of rows) places.set(row.place, (places.get(row.place) ?? 0) + 1);

    // Трассы: число проходов и лучшее время на каждой.
    const trails = new Map();
    for (const pass of passes) {
      const trail = trails.get(pass.trail_id) ?? { passes: 0, best: null, last: pass };
      trail.passes += 1;
      trail.last = pass;
      if (!trail.best || pass.seconds < trail.best.seconds) trail.best = pass;
      trails.set(pass.trail_id, trail);
    }
    // Рекорд времени: трассы разной длины по секундам не сравнить, поэтому берётся проход
    // с наибольшей средней скоростью (длина трассы / время). Без длины — в конце, по времени.
    const pace = (pass) => (pass.trail_length_m ? pass.trail_length_m / pass.seconds : 0);
    const record = passes.reduce(
      (top, pass) => (top === null || pace(pass) > pace(top) || (pace(pass) === pace(top) && pass.seconds < top.seconds) ? pass : top),
      null,
    );
    const trailJson = (pass) => ({ id: pass.trail_id, label: pass.trail_label, name: pass.trail_name });

    res.json({
      season:
        range.id === ALL
          ? { id: ALL, name: "Всё время", from: rows.at(-1)?.date ?? null, to: rows[0]?.date ?? null }
          : { id: range.id, name: range.name, from: range.from, to: range.to },
      totals: {
        ...totalsOf(rows),
        lifts: rows.reduce((sum, row) => sum + row.lifts, 0),
        distance: rows.reduce((sum, row) => sum + row.distance_m, 0),
        totalDistance: rows.reduce((sum, row) => sum + row.total_distance_m, 0),
        movingTime: rows.reduce((sum, row) => sum + row.moving_s, 0),
        topSpeed: fastest?.top_speed_mps ?? 0,
        topSpeedDay: fastest ? dayRef(fastest) : null,
        resorts: [...places.entries()]
          .map(([place, days]) => ({ id: place === OFF_CATALOG ? null : place, name: placeName(place), days }))
          .sort((a, b) => b.days - a.days || a.name.localeCompare(b.name, "sv")),
      },
      records: {
        vertical: rows.length > 0 ? { value: best((row) => row.vertical_m).vertical_m, day: dayRef(best((row) => row.vertical_m)) } : null,
        runs: rows.length > 0 ? { value: best((row) => row.runs).runs, day: dayRef(best((row) => row.runs)) } : null,
        trailTime: record
          ? {
              seconds: record.seconds,
              speed: record.trail_length_m ? round(record.trail_length_m / record.seconds, 2) : null,
              trail: trailJson(record),
              start: record.start,
              day: dayRef(record),
            }
          : null,
      },
      days: rows.map(dayJson),
      trails: [...trails.values()]
        .map(({ passes: count, best: fast, last }) => ({
          ...trailJson(last),
          resort: last.place === OFF_CATALOG ? null : last.place,
          place: placeName(last.place),
          passes: count,
          best: fast.seconds,
          bestStart: fast.start,
          bestDay: dayRef(fast),
        }))
        .sort((a, b) => b.passes - a.passes || a.best - b.best),
    });
  });

  // --- Один день целиком: итог, спуски и подъёмы, трассы дня и трек для повтора на модели.
  app.get("/v1/profile/days/:day", riderAuth, fresh, async (req, res) => {
    if (!UUID.test(req.params.day)) throw new ApiError(404, "no_day", "Такого дня нет");
    // Чужой день отвечает так же, как несуществующий.
    const found = await db.query(`select ${DAY_COLUMNS} from ride_days d where d.id = $1 and d.rider_id = $2`, [req.params.day, req.rider.id]);
    if (found.rows.length === 0) throw new ApiError(404, "no_day", "Такого дня нет");
    const [row] = found.rows;

    const runs = await db.query(
      `select seq, kind, extract(epoch from started_at)::float8 as start, extract(epoch from ended_at)::float8 as "end",
              vertical_m, distance_m, top_speed_mps, lift_name, lift_kind
       from ride_runs where day_id = $1 order by seq`,
      [row.id],
    );
    const passes = await db.query(
      `select seq, trail_id, trail_label, trail_name, trail_length_m, seconds,
              extract(epoch from started_at)::float8 as start, extract(epoch from ended_at)::float8 as "end"
       from ride_trail_passes where day_id = $1 order by seq, pass`,
      [row.id],
    );
    const bySeq = new Map();
    const trails = new Map();
    for (const pass of passes.rows) {
      if (!bySeq.has(pass.seq)) bySeq.set(pass.seq, []);
      bySeq.get(pass.seq).push({ id: pass.trail_id, label: pass.trail_label, name: pass.trail_name, start: pass.start, end: pass.end, seconds: pass.seconds });
      const trail = trails.get(pass.trail_id) ?? { id: pass.trail_id, label: pass.trail_label, name: pass.trail_name, passes: 0, best: pass.seconds };
      trail.passes += 1;
      trail.best = Math.min(trail.best, pass.seconds);
      trails.set(pass.trail_id, trail);
    }
    let runNumber = 0;
    const segments = runs.rows.map((segment) => ({
      index: segment.seq,
      kind: segment.kind,
      // Какой по счёту спуск за день (с 1); у подъёма null.
      number: segment.kind === "run" ? (runNumber += 1) : null,
      start: segment.start,
      end: segment.end,
      vertical: segment.vertical_m,
      distance: segment.distance_m,
      topSpeed: segment.top_speed_mps,
      trails: segment.kind === "run" ? bySeq.get(segment.seq) ?? [] : [],
      lift: segment.kind === "lift" && (segment.lift_name || segment.lift_kind) ? { name: segment.lift_name, kind: segment.lift_kind } : null,
    }));
    const liftTime = segments.filter((segment) => segment.kind === "lift").reduce((sum, segment) => sum + segment.end - segment.start, 0);
    const bestRun = segments.filter((segment) => segment.kind === "run").reduce((top, segment) => (top && top.topSpeed >= segment.topSpeed ? top : segment), null);

    // Трек дня в этом месте: первая точка каждых пяти секунд, как в /v1/replay.
    const track = await db.query(
      `select distinct on (floor(extract(epoch from ts) / ${REPLAY_STEP})) extract(epoch from ts)::float8 as t, lat, lon
       from track_points
       where rider_id = $1 and ts >= ($2::date::timestamp at time zone $3) and ts < (($2::date + 1)::timestamp at time zone $3)
       order by floor(extract(epoch from ts) / ${REPLAY_STEP}), ts`,
      [req.rider.id, row.date, row.time_zone],
    );
    const here = row.place === OFF_CATALOG ? null : row.place;
    res.json({
      day: { ...dayJson(row), liftTime: Math.round(liftTime), bestRun: bestRun?.index ?? null },
      segments,
      trails: [...trails.values()].sort((a, b) => b.passes - a.passes || a.best - b.best),
      track: {
        step: REPLAY_STEP,
        points: track.rows
          .filter((point) => (resortOf(resorts, point)?.id ?? null) === here)
          .map((point) => [Math.round(point.t), round(point.lat, 6), round(point.lon, 6)]),
      },
    });
  });

  // --- История по трассе: сколько раз пройдена и как менялось время.
  app.get("/v1/profile/trails/:trail", riderAuth, fresh, async (req, res) => {
    const range = seasonRange(req.query.season);
    const found = await db.query(
      `select ${PASS_COLUMNS},
              (select count(*) from ride_runs r where r.day_id = p.day_id and r.kind = 'run' and r.seq <= p.seq)::int as run
       from ride_trail_passes p join ride_days d on d.id = p.day_id
       where d.rider_id = $1 and p.trail_id = $2 and ($3::date is null or d.local_date between $3::date and $4::date)
       order by p.started_at desc`,
      [req.rider.id, req.params.trail, range.from, range.to],
    );
    const known = trailInfo.get(req.params.trail);
    const [last] = found.rows;
    if (!last && !known) throw new ApiError(404, "no_trail", "Такой трассы нет");
    const place = last?.place ?? resorts.find((resort) => resort.info.some((trail) => trail.id === req.params.trail))?.id;
    const best = found.rows.reduce((top, pass) => (top === null || pass.seconds <= top.seconds ? pass : top), null);
    res.json({
      trail: {
        id: req.params.trail,
        // Номер, имя и длина — какими они были при последнем проходе; сложность — из нынешнего каталога.
        label: last?.trail_label ?? known?.label ?? null,
        name: last?.trail_name ?? known?.name ?? null,
        resort: place === OFF_CATALOG ? null : place ?? null,
        place: place ? placeName(place) : null,
        difficulty: known?.difficulty ?? null,
        length: last?.trail_length_m ?? known?.length ?? null,
      },
      season: range.id,
      passes: found.rows.length,
      best: best?.seconds ?? null,
      average: found.rows.length > 0 ? round(found.rows.reduce((sum, pass) => sum + pass.seconds, 0) / found.rows.length, 1) : null,
      list: found.rows.map((pass) => ({
        day: dayRef(pass),
        start: pass.start,
        end: pass.end,
        seconds: pass.seconds,
        run: pass.run,
        best: pass === best,
      })),
    });
  });

  return store;
}

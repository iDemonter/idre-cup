// Архив катания в базе: таблицы ride_days, ride_runs, ride_trail_passes (миграция 012).
// Записи строит archive.js из сырых точек; здесь — когда их пересчитывать и как класть в базу.
//
// Запись дня меняется, только когда изменились её исходные точки (отпечаток: их число и время последней).
// Смена правил, линий трасс или разбора прошлые дни не меняет: запись с прежним отпечатком не трогается.
// Исключение — явный пересчёт (force), это отдельная команда: node src/backfill-archive.js --recalculate.

import { OFF_CATALOG, archiveGroups, localDates, zoneByLongitude } from "./archive.js";

const DAY = 86_400;
// Местные сутки не длиннее 25 часов. С таким запасом вокруг отрезка новых точек в окно целиком попадают
// все местные сутки, которые этот отрезок задевает, в каком бы поясе ни было место.
const MARGIN = 26 * 3600;
const POINT_COLUMNS =
  "extract(epoch from ts)::float8 as t, lat, lon, coalesce(altitude_m, 0)::float8 as alt, coalesce(speed_mps, -1)::float8 as speed";

const sameSource = (stored, source) => stored.source_count === source.count && Math.abs(stored.source_last - source.last) < 1e-4;

/**
 * @param {object} options
 * @param {import("pg").Pool} options.db
 * @param {object[]} options.resorts каталог: loadResorts(rules)
 * @param {object} options.rules config/rules.json
 * @param {number} [options.delayMs] сколько ждать после новых точек перед пересчётом: пачки, пришедшие подряд,
 *   считаются одним разом
 * @param {(message: string, error?: unknown) => void} [options.log]
 */
export function createArchiveStore({ db, resorts, rules, delayMs = 20_000, log = console.error }) {
  // refresh и log зовутся через store: тесты подменяют их, чтобы проверить сбой пересчёта.
  const store = { delayMs, log, refresh, note, flush, idle, catchUp, backfill };
  // Пояс места вне каталога берётся по долготе точки: базы поясов по координатам у сервера нет.
  const options = { resorts, rules, timeZone: (point) => zoneByLongitude(point.lon) };
  const zones = new Map();
  const dateIn = (zone, t) => {
    if (!zones.has(zone)) zones.set(zone, localDates(zone));
    return zones.get(zone)(t);
  };
  const utcDate = (t) => new Date(t * 1000).toISOString().slice(0, 10);

  /**
   * Пересчитать записи профиля за дни, которые задевает отрезок времени [from, to] (секунды с 1970).
   * Пишет только то, что изменилось. Возвращает, сколько записей записано, удалено и оставлено как есть.
   */
  async function refresh(riderId, from, to, { force = false } = {}) {
    const total = { written: 0, removed: 0, unchanged: 0 };
    // По суткам: в памяти не больше трёх дней точек, каким бы длинным ни был отрезок.
    for (let start = from; ; start += DAY) {
      const end = Math.min(start + DAY, to);
      const part = await refreshPart(riderId, start, end, force);
      for (const key of Object.keys(total)) total[key] += part[key];
      if (end >= to) break;
    }
    return total;
  }

  async function refreshPart(riderId, from, to, force) {
    const result = { written: 0, removed: 0, unchanged: 0 };
    const loaded = await db.query(
      `select ${POINT_COLUMNS} from track_points
       where rider_id = $1 and ts >= to_timestamp($2) and ts <= to_timestamp($3) order by ts`,
      [riderId, from - MARGIN, to + MARGIN],
    );
    const { days, quiet } = archiveGroups(loaded.rows, options);
    // Целиком в окне только те сутки, которые задевает сам отрезок: записи на краях окна посчитаны по части суток.
    const touched = (date, zone) => date >= dateIn(zone, from) && date <= dateIn(zone, to);

    const client = await db.connect();
    try {
      await client.query("begin");
      // Как при приёме точек: удаление профиля дождётся конца записи, а запись после удаления ничего не сделает.
      const owner = await client.query("select 1 from riders where id = $1 and deleted_at is null for share", [riderId]);
      if (owner.rows.length === 0) {
        await client.query("rollback");
        return result;
      }
      const stored = await client.query(
        `select id, to_char(local_date, 'YYYY-MM-DD') as date, time_zone, place, source_count,
                extract(epoch from source_last)::float8 as source_last
         from ride_days where rider_id = $1 and local_date between $2::date - 2 and $3::date + 2`,
        [riderId, utcDate(from), utcDate(to)],
      );
      const known = new Map(stored.rows.map((row) => [`${row.date}|${row.place}`, row]));
      const seen = new Set();

      for (const day of days) {
        seen.add(day.key);
        if (!touched(day.date, day.timeZone)) continue;
        const before = known.get(day.key);
        if (before && !force && sameSource(before, day.source)) {
          result.unchanged += 1;
          continue;
        }
        if (await writeDay(client, riderId, day, force)) result.written += 1;
        else result.unchanged += 1;
      }
      // Точки записи изменились так, что спусков больше нет: дня катания тоже нет.
      for (const group of quiet) {
        seen.add(group.key);
        const before = known.get(group.key);
        if (!before || !touched(group.date, group.timeZone)) continue;
        if (!force && sameSource(before, group.source)) {
          result.unchanged += 1;
          continue;
        }
        await client.query("delete from ride_days where id = $1", [before.id]);
        result.removed += 1;
      }
      // Точек записи больше нет совсем: например, место вошло в каталог и они теперь относятся к курорту.
      for (const [key, before] of known) {
        if (seen.has(key) || !touched(before.date, before.time_zone)) continue;
        await client.query("delete from ride_days where id = $1", [before.id]);
        result.removed += 1;
      }
      await client.query("commit");
    } catch (error) {
      await client.query("rollback").catch(() => {});
      throw error;
    } finally {
      client.release();
    }
    return result;
  }

  /** Записать день и его спуски. false — в базе уже запись с тем же отпечатком (её успел положить другой процесс). */
  async function writeDay(client, riderId, day, force) {
    const saved = await client.query(
      `insert into ride_days (rider_id, local_date, time_zone, place, center_lat, center_lon, vertical_m, runs, lifts,
                              top_speed_mps, distance_m, total_distance_m, moving_s, source_count, source_last,
                              rules_version, parser_version)
       values ($1, $2::date, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, to_timestamp($15), $16, $17)
       on conflict (rider_id, local_date, place) do update set
         time_zone = excluded.time_zone, center_lat = excluded.center_lat, center_lon = excluded.center_lon,
         vertical_m = excluded.vertical_m, runs = excluded.runs, lifts = excluded.lifts,
         top_speed_mps = excluded.top_speed_mps, distance_m = excluded.distance_m,
         total_distance_m = excluded.total_distance_m, moving_s = excluded.moving_s,
         source_count = excluded.source_count, source_last = excluded.source_last,
         rules_version = excluded.rules_version, parser_version = excluded.parser_version, updated_at = now()
       where $18 or (ride_days.source_count, ride_days.source_last) is distinct from (excluded.source_count, excluded.source_last)
       returning id`,
      [
        riderId,
        day.date,
        day.timeZone,
        day.resort ?? OFF_CATALOG,
        day.lat,
        day.lon,
        day.vertical,
        day.runs,
        day.lifts,
        day.topSpeed,
        day.distance,
        day.totalDistance,
        day.movingTime,
        day.source.count,
        day.source.last,
        day.rulesVersion,
        day.parserVersion,
        force,
      ],
    );
    if (saved.rows.length === 0) return false;
    const dayId = saved.rows[0].id;

    // Спуски и подъёмы заменяются целиком; трассы уходят каскадом.
    await client.query("delete from ride_runs where day_id = $1", [dayId]);
    const column = (list, value) => list.map(value);
    const { segments } = day;
    await client.query(
      `insert into ride_runs (day_id, seq, kind, started_at, ended_at, vertical_m, distance_m, top_speed_mps, lift_name, lift_kind)
       select $1, u.seq, u.kind, to_timestamp(u.started), to_timestamp(u.ended), u.vertical, u.distance, u.speed, u.lift_name, u.lift_kind
       from unnest($2::smallint[], $3::text[], $4::double precision[], $5::double precision[], $6::double precision[],
                   $7::double precision[], $8::double precision[], $9::text[], $10::text[])
         as u(seq, kind, started, ended, vertical, distance, speed, lift_name, lift_kind)`,
      [
        dayId,
        column(segments, (segment) => segment.index),
        column(segments, (segment) => segment.kind),
        column(segments, (segment) => segment.start),
        column(segments, (segment) => segment.end),
        column(segments, (segment) => segment.vertical),
        column(segments, (segment) => segment.distance),
        column(segments, (segment) => segment.topSpeed),
        column(segments, (segment) => segment.lift?.name ?? null),
        column(segments, (segment) => segment.lift?.kind ?? null),
      ],
    );
    const passes = segments.flatMap((segment) => (segment.trails ?? []).map((trail, pass) => ({ seq: segment.index, pass, ...trail })));
    if (passes.length > 0) {
      await client.query(
        `insert into ride_trail_passes (day_id, seq, pass, trail_id, trail_label, trail_name, trail_length_m, started_at, ended_at, seconds)
         select $1, u.seq, u.pass, u.trail_id, u.label, u.name, u.length, to_timestamp(u.started), to_timestamp(u.ended), u.seconds
         from unnest($2::smallint[], $3::smallint[], $4::text[], $5::text[], $6::text[], $7::integer[],
                     $8::double precision[], $9::double precision[], $10::double precision[])
           as u(seq, pass, trail_id, label, name, length, started, ended, seconds)`,
        [
          dayId,
          column(passes, (pass) => pass.seq),
          column(passes, (pass) => pass.pass),
          column(passes, (pass) => String(pass.id)),
          column(passes, (pass) => pass.label),
          column(passes, (pass) => pass.name),
          column(passes, (pass) => (Number.isFinite(pass.length) ? Math.round(pass.length) : null)),
          column(passes, (pass) => pass.start),
          column(passes, (pass) => pass.end),
          column(passes, (pass) => pass.seconds),
        ],
      );
    }
    return true;
  }

  // --- Очередь: приём трека только отмечает, что пришли точки, и сразу отвечает телефону.
  // Пересчёт идёт после ответа, для одного профиля по одному за раз. Его ошибка приёму не мешает.
  const pending = new Map(); // профиль → { from, to, timer }
  const running = new Map(); // профиль → обещание идущего пересчёта

  /** Пришли новые точки профиля: times — их время, секунды с 1970. */
  function note(riderId, times) {
    if (!times || times.length === 0) return;
    let from = Infinity;
    let to = -Infinity;
    for (const t of times) {
      if (t < from) from = t;
      if (t > to) to = t;
    }
    const waiting = pending.get(riderId);
    if (waiting) {
      waiting.from = Math.min(waiting.from, from);
      waiting.to = Math.max(waiting.to, to);
      return;
    }
    const entry = { from, to, timer: null };
    pending.set(riderId, entry);
    entry.timer = setTimeout(() => start(riderId), store.delayMs);
    // Ожидание пересчёта не держит процесс: при остановке сервера недосчитанное подберёт catchUp.
    entry.timer.unref?.();
  }

  function start(riderId) {
    const entry = pending.get(riderId);
    const previous = running.get(riderId) ?? Promise.resolve();
    if (!entry) return previous;
    pending.delete(riderId);
    clearTimeout(entry.timer);
    const job = previous
      .then(() => store.refresh(riderId, entry.from, entry.to))
      .catch((error) => store.log(`Архив катания: пересчёт профиля ${riderId} не удался`, error))
      .finally(() => {
        if (running.get(riderId) === job) running.delete(riderId);
      });
    running.set(riderId, job);
    return job;
  }

  /** Досчитать то, что ждёт у этого профиля, и дождаться: перед чтением архива. */
  async function flush(riderId) {
    await start(riderId);
  }

  /** Досчитать всё, что ждёт, у всех. */
  async function idle() {
    while (pending.size > 0 || running.size > 0) {
      await Promise.all([...new Set([...pending.keys(), ...running.keys()])].map((riderId) => start(riderId)));
    }
  }

  /**
   * После запуска сервера: пересчитать последние дни у всех, у кого есть точки. Сервер перезапускается сам
   * при обновлении, и пересчёт, ждавший в очереди, при этом теряется. Записи с прежним отпечатком не меняются.
   */
  async function catchUp(days = 3) {
    const found = await db.query(
      `select rider_id, extract(epoch from min(ts))::float8 as first, extract(epoch from max(ts))::float8 as last
       from track_points where ts > now() - make_interval(days => $1) group by rider_id`,
      [days],
    );
    for (const row of found.rows) {
      try {
        await refresh(row.rider_id, row.first, row.last);
      } catch (error) {
        log(`Архив катания: пересчёт профиля ${row.rider_id} после запуска не удался`, error);
      }
    }
  }

  /**
   * Заполнить прошлое: записи для всех дней, по которым есть сырые точки. Повторный запуск ничего не меняет.
   * force — пересчитать и те записи, чьи точки не менялись (нынешними правилами и разбором).
   * @returns {Promise<{riders:number, written:number, removed:number, unchanged:number, failed:number}>}
   */
  async function backfill({ riderId = null, force = false, report = () => {} } = {}) {
    const riders = await db.query(
      "select id from riders where deleted_at is null and ($1::uuid is null or id = $1) order by created_at, id",
      [riderId],
    );
    const total = { riders: 0, written: 0, removed: 0, unchanged: 0, failed: 0 };
    for (const rider of riders.rows) {
      const found = await db.query(
        "select distinct floor(extract(epoch from ts) / 86400)::int as day from track_points where rider_id = $1 order by 1",
        [rider.id],
      );
      if (found.rows.length === 0) continue;
      total.riders += 1;
      const mine = { written: 0, removed: 0, unchanged: 0, failed: 0 };
      for (const { day } of found.rows) {
        try {
          const part = await refreshPart(rider.id, day * DAY, (day + 1) * DAY, force);
          for (const key of Object.keys(part)) mine[key] += part[key];
        } catch (error) {
          mine.failed += 1;
          log(`Архив катания: сутки ${utcDate(day * DAY)} профиля ${rider.id} не посчитаны`, error);
        }
      }
      for (const key of Object.keys(mine)) total[key] += mine[key];
      report(rider.id, mine);
    }
    return total;
  }

  return store;
}

// Архив катания: из точек трека одного человека собирает записи, которые сервер будет хранить, —
// день катания и каждый спуск и подъём отдельно (docs/spec-additions-profiles-2026-12.md, «Дни и спуски»).
//
// Чистые функции, без базы. Разбор тот же, что у зачёта сезона: analyze (analyzer.js), resortOf (season.js),
// matchRun (trails.js). Точки делятся и трассы ищутся так же, как в seasonDay (season.js), поэтому суммы
// по записям совпадают с тем, что отдаёт seasonDay для тех же точек: это проверяет test/archive.test.js.
//
// Отличия от seasonDay:
//   - точки делятся ещё и по местной дате места, так что на вход можно дать несколько дней сразу;
//   - точки вне кругов курортов не выбрасываются: это день «вне каталога» с координатами центра катания;
//   - спуски и подъёмы отдаются по одному, у подъёма опознаётся лифт.
//
// В базу записи кладёт archive-store.js.

import { analyze } from "./analyzer.js";
import { resortOf } from "./season.js";
import { matchRun, toMeters } from "./trails.js";

/**
 * Версия разбора. Вместе с rules.version стоит у каждой записи дня: по ним видно, чем она посчитана.
 * Увеличивать, когда меняется то, что влияет на записи: analyze, matchRun, деление точек или этот файл.
 */
export const PARSER_VERSION = 1;

/** Пояс курортов каталога, пока он не задан у курорта (поле timezone). */
export const DEFAULT_TIME_ZONE = "Europe/Stockholm";

/** Место записи дня вне каталога: в ключе записи стоит вместо идентификатора курорта. */
export const OFF_CATALOG = "off";

// Точки вокруг спуска, по которым ищется трасса: как в seasonDay.
const RUN_LEAD = 20;
const RUN_TAIL = 5;
// Подъём: по столько секунд до и после, чтобы обе станции лифта попали в окно.
const LIFT_MARGIN = 20;

/** Пороги разбора трека из config/rules.json: те же, что собирает mountApi в api.js. */
export function trackRulesOf(rules) {
  return {
    holdSeconds: rules.day.speedHoldSeconds,
    reversal: rules.track.reversalMeters,
    minVertical: rules.track.minVerticalMeters,
    gap: rules.track.gapSeconds,
    movingSpeed: rules.track.movingSpeed,
  };
}

/** Отпечаток исходных точек: их число и время последней. Изменился — запись пора обновить. */
export function fingerprint(points) {
  let last = null;
  for (const point of points) {
    if (last === null || point.t > last) last = point.t;
  }
  return { count: points.length, last };
}

/**
 * Местная дата (ГГГГ-ММ-ДД) по времени в секундах с 1970.
 * Возвращает функцию: у неё своя память на четверти часа, границы суток у всех поясов кратны им.
 */
export function localDates(timeZone) {
  const format = new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" });
  const known = new Map();
  return (t) => {
    const slot = Math.floor(t / 900);
    let date = known.get(slot);
    if (!date) {
      const parts = Object.fromEntries(format.formatToParts(t * 1000).map((part) => [part.type, part.value]));
      date = `${parts.year}-${parts.month}-${parts.day}`;
      known.set(slot, date);
    }
    return date;
  };
}

/**
 * Пояс по долготе для места вне каталога: целое число часов от UTC, без летнего времени и границ стран.
 * Для местной даты дня катания этого хватает: граница суток сдвигается на час-два ночью.
 * Имена поясов Etc/GMT идут с обратным знаком: Etc/GMT-1 — это UTC+1.
 */
export function zoneByLongitude(lon) {
  const hours = Math.max(-12, Math.min(12, Math.round(lon / 15)));
  if (hours === 0) return "Etc/GMT";
  return `Etc/GMT${hours > 0 ? "-" : "+"}${Math.abs(hours)}`;
}

const tenth = (value) => Math.round(value * 10) / 10;

const between = (points, from, to) => points.filter((point) => point.t >= from && point.t <= to);

const flat = (resort, points) =>
  points.map((point) => {
    const [x, y] = toMeters(resort.origin, point.lat, point.lon);
    return { t: point.t, x, y };
  });

/** Линии лифтов курорта в метрах, в обе стороны: направление линии в OpenStreetMap не всегда снизу вверх. */
const liftLines = new WeakMap();
function linesOf(resort) {
  if (!liftLines.has(resort)) {
    const lines = [];
    for (const lift of resort.lifts ?? []) {
      if ((lift.coords?.length ?? 0) < 2) continue;
      const line = lift.coords.map(([lat, lon]) => toMeters(resort.origin, lat, lon));
      let length = 0;
      for (let i = 1; i < line.length; i += 1) length += Math.hypot(line[i][0] - line[i - 1][0], line[i][1] - line[i - 1][1]);
      lines.push({ lift, both: [{ number: 0, length, line }, { number: 0, length, line: [...line].reverse() }] });
    }
    liftLines.set(resort, lines);
  }
  return liftLines.get(resort);
}

/**
 * Лифт подъёма: тот, вдоль линии которого трек прошёл от станции до станции (та же проверка, что у трасс).
 * null, если линий лифтов у курорта нет, ни одна не подошла или подошли разные: параллельные лифты
 * по точкам телефона надёжно не различить.
 */
function liftOf(resort, track) {
  let found = null;
  for (const { lift, both } of linesOf(resort)) {
    if (matchRun(track, both).length === 0) continue;
    if (found && (!found.name || found.name !== lift.name || found.kind !== lift.kind)) return null;
    found = lift;
  }
  return found ? { name: found.name ?? null, kind: found.kind ?? null } : null;
}

/** Центр катания: среднее место точек на спусках. */
function ridingCenter(points, runs) {
  let lat = 0;
  let lon = 0;
  let count = 0;
  let current = 0;
  for (const point of points) {
    while (current < runs.length && point.t > runs[current].end) current += 1;
    if (current === runs.length) break;
    if (point.t < runs[current].start) continue;
    lat += point.lat;
    lon += point.lon;
    count += 1;
  }
  if (count === 0) return { lat: null, lon: null };
  return { lat: Math.round((lat / count) * 1e5) / 1e5, lon: Math.round((lon / count) * 1e5) / 1e5 };
}

/**
 * Записи архива по точкам одного человека.
 *
 * @param {{t:number,lat:number,lon:number,alt:number,speed:number}[]} points по возрастанию времени, как для seasonDay;
 *   можно один день, можно несколько
 * @param {object} options
 * @param {object[]} options.resorts каталог: loadResorts(rules). Пояс курорта — его поле timezone,
 *   без него DEFAULT_TIME_ZONE
 * @param {object} options.rules config/rules.json целиком: пороги разбора и version
 * @param {string | ((point: object) => string)} [options.timeZone] пояс для точек вне каталога:
 *   имя пояса или функция от точки (например, zoneByLongitude по её долготе)
 * @returns {object[]} записи дней, по одной на пару «местная дата + место», по порядку дат. В записи:
 *   key        — `${date}|${resort ?? "off"}`: одна запись на человека с таким ключом
 *   date       — местная дата места, ГГГГ-ММ-ДД; timeZone — пояс, по которому она взята
 *   resort     — идентификатор курорта каталога или null (вне каталога)
 *   lat, lon   — центр катания для дня вне каталога, у курорта null
 *   vertical   — перепад на спусках, м; runs, lifts — число спусков и подъёмов
 *   topSpeed   — максимальная скорость на спусках, м/с; distance — путь на спусках, м
 *   totalDistance — весь путь дня без дороги на машине, м; movingTime — время в движении, с
 *   source     — отпечаток точек этой записи: { count, last }
 *   rulesVersion, parserVersion — чем посчитано
 *   segments   — спуски и подъёмы по времени: { index, kind: "run" | "lift", start, end, vertical, distance, topSpeed }
 *                и у спуска trails: [{ id, label, name, length, start, end, seconds }] — пройденные трассы
 *                с зачётным временем по створам (обычно одна или ни одной),
 *                у подъёма lift: { name, kind } или null
 */
export function archiveDays(points, options) {
  return archiveGroups(points, options).days;
}

/**
 * То же, что archiveDays, и ещё quiet: группы точек «дата + место», в которых спусков нет.
 * У них только { key, date, timeZone, resort, source }. По ним хранилище видит, что точки записи
 * изменились так, что дня катания больше нет, и отличает это от «точки те же, изменились правила».
 */
export function archiveGroups(points, { resorts, rules, timeZone = DEFAULT_TIME_ZONE }) {
  const offZone = typeof timeZone === "function" ? timeZone : () => timeZone;
  const trackRules = trackRulesOf(rules);
  const readers = new Map();
  const dateIn = (zone, t) => {
    if (!readers.has(zone)) readers.set(zone, localDates(zone));
    return readers.get(zone)(t);
  };

  // Как в seasonDay: точка относится к курорту, в круг которого попала. Плюс местная дата места.
  const groups = new Map();
  for (const point of points) {
    const resort = resortOf(resorts, point);
    const zone = resort ? resort.timezone ?? DEFAULT_TIME_ZONE : offZone(point);
    const date = dateIn(zone, point.t);
    const key = `${date}|${resort?.id ?? OFF_CATALOG}`;
    if (!groups.has(key)) groups.set(key, { key, date, zone, resort, points: [] });
    groups.get(key).points.push(point);
  }

  const days = [];
  const quiet = [];
  for (const group of groups.values()) {
    const stats = analyze(group.points, trackRules);
    const { resort } = group;
    // День без единого спуска — не день катания: так же считает seasonDay.
    if (stats.runs === 0) {
      quiet.push({ key: group.key, date: group.date, timeZone: group.zone, resort: resort?.id ?? null, source: fingerprint(group.points) });
      continue;
    }
    const trailInfo = new Map((resort?.info ?? []).map((trail) => [trail.id, trail]));

    const segments = stats.segments.map((segment, index) => {
      const record = {
        index,
        kind: segment.kind,
        start: segment.start,
        end: segment.end,
        vertical: tenth(segment.vertical),
        distance: tenth(segment.distance),
        topSpeed: segment.topSpeed,
      };
      if (segment.kind === "run") {
        const track = resort ? flat(resort, between(group.points, segment.start - RUN_LEAD, segment.end + RUN_TAIL)) : [];
        record.trails = (resort ? matchRun(track, resort.match) : []).map(({ number, start, end, seconds }) => ({
          id: number,
          label: trailInfo.get(number)?.label ?? null,
          name: trailInfo.get(number)?.name ?? null,
          length: trailInfo.get(number)?.length ?? null,
          start,
          end,
          seconds,
        }));
      } else {
        record.lift = resort?.lifts?.length
          ? liftOf(resort, flat(resort, between(group.points, segment.start - LIFT_MARGIN, segment.end + LIFT_MARGIN)))
          : null;
      }
      return record;
    });

    const center = resort ? { lat: null, lon: null } : ridingCenter(group.points, stats.segments.filter((segment) => segment.kind === "run"));
    days.push({
      key: group.key,
      date: group.date,
      timeZone: group.zone,
      resort: resort?.id ?? null,
      lat: center.lat,
      lon: center.lon,
      vertical: Math.round(stats.vertical),
      runs: stats.runs,
      lifts: stats.segments.length - stats.runs,
      topSpeed: stats.topSpeed,
      distance: Math.round(stats.runDistance),
      totalDistance: Math.round(stats.totalDistance),
      movingTime: Math.round(stats.movingTime),
      source: fingerprint(group.points),
      rulesVersion: rules.version,
      parserVersion: PARSER_VERSION,
      segments,
    });
  }
  days.sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : a.segments[0].start - b.segments[0].start));
  return { days, quiet };
}

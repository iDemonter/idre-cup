// Архив катания (src/archive.js): записи дней, спусков и подъёмов из точек трека.
// Главная проверка: суммы по записям совпадают с тем, что отдаёт seasonDay для тех же точек.
// Настоящих записей со склона пока нет: дни выдуманные (day-sim.js), на настоящих линиях и рельефе.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { DEFAULT_TIME_ZONE, PARSER_VERSION, archiveDays, archiveGroups, fingerprint, localDates, trackRulesOf, zoneByLongitude } from "../src/archive.js";
import { loadResorts, seasonDay } from "../src/season.js";
import { Phone, drive, loadHill, ski } from "./day-sim.js";

const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8"));
const resorts = loadResorts(rules);
const trackRules = trackRulesOf(rules);
const archive = (points, options = {}) => archiveDays(points, { resorts, rules, ...options });

const idre = loadHill();
const are = loadHill("-are");
const bjornrike = loadHill("-bjornrike");
// Та же гора Idre, сдвинутая на пять градусов к востоку: там курортов каталога нет.
const nowhere = { ...idre, world: (place) => idre.world(place).map((value, index) => value + (index === 1 ? 5 : 0)) };

const at = (hour, minute = 0, day = 28) => Date.UTC(2026, 11, day, hour, minute) / 1000;

/** День на горе: от нижней станции большого лифта, laps кругов. */
function skiDay(hill, { seed = 1, start = at(8), laps = 8, lift = 0 } = {}) {
  const phone = new Phone(hill, { seed, start });
  const big = hill.data.lifts.filter((item) => item.length > 450);
  phone.place = hill.oriented(big[lift % big.length].coords, false)[0];
  ski(phone, laps);
  return phone;
}

/** Зимой в Швеции время на час впереди UTC: дата без Intl, чтобы проверять модуль не им самим. */
const swedishDate = (t) => new Date((t + 3600) * 1000).toISOString().slice(0, 10);

const runsOf = (day) => day.segments.filter((segment) => segment.kind === "run");
const liftsOf = (day) => day.segments.filter((segment) => segment.kind === "lift");
const sum = (list, value) => list.reduce((total, item) => total + value(item), 0);

/**
 * Записи модуля против seasonDay: по каждому месту и в сумме за день.
 * seasonDay получает точки одной даты, как в api.js; места вне каталога у него называются "other".
 */
function assertMatchesSeason(points, days, label = "") {
  const dates = [...new Set(points.map((point) => swedishDate(point.t)))];
  const seen = new Set();
  for (const date of dates) {
    const season = seasonDay(points.filter((point) => swedishDate(point.t) === date), resorts, trackRules, true);
    const mine = days.filter((day) => day.date === date);
    assert.equal(mine.length, season.places.length, `${label} ${date}: число мест`);
    for (const place of season.places) {
      const day = mine.find((item) => (item.resort ?? "other") === place.resort);
      assert.ok(day, `${label} ${date}: есть запись для ${place.resort}`);
      seen.add(day.key);
      assert.equal(day.vertical, place.vertical, `${label} ${date} ${place.resort}: перепад`);
      assert.equal(day.runs, place.runs, `${label} ${date} ${place.resort}: спуски`);
      assert.equal(day.topSpeed, place.topSpeed, `${label} ${date} ${place.resort}: скорость`);
      assert.equal(day.distance, place.distance, `${label} ${date} ${place.resort}: путь`);
      const passed = runsOf(day).flatMap((run) => run.trails.map(({ id, start, end, seconds }) => ({ trail: id, start, end, seconds })));
      assert.deepEqual(passed, place.trailRuns, `${label} ${date} ${place.resort}: пройденные трассы`);
    }
    assert.equal(sum(mine, (day) => day.vertical), season.vertical, `${label} ${date}: перепад за день`);
    assert.equal(sum(mine, (day) => day.runs), season.runs, `${label} ${date}: спуски за день`);
    assert.equal(Math.max(0, ...mine.map((day) => day.topSpeed)), season.topSpeed, `${label} ${date}: скорость за день`);
  }
  assert.equal(seen.size, days.length, `${label}: лишних записей нет`);
}

/** Запись дня сходится со своими спусками и подъёмами. */
function assertConsistent(day) {
  const runs = runsOf(day);
  const lifts = liftsOf(day);
  assert.equal(day.runs, runs.length);
  assert.equal(day.lifts, lifts.length);
  assert.equal(day.segments.length, runs.length + lifts.length);
  // Отдельные записи округлены до 0,1 м, день — до метра.
  assert.ok(Math.abs(sum(runs, (run) => run.vertical) - day.vertical) <= 0.5 + runs.length * 0.05, "перепад = сумма спусков");
  assert.ok(Math.abs(sum(runs, (run) => run.distance) - day.distance) <= 0.5 + runs.length * 0.05, "путь = сумма спусков");
  assert.equal(day.topSpeed, Math.max(...runs.map((run) => run.topSpeed)));
  assert.equal(day.key, `${day.date}|${day.resort ?? "off"}`);
  assert.equal(day.rulesVersion, rules.version);
  assert.equal(day.parserVersion, PARSER_VERSION);
  assert.ok(day.movingTime > 0 && day.movingTime <= day.source.last - day.segments[0].start + 3600);
  // Весь путь дня — спуски, подъёмы и перегоны: не меньше пути на спусках и подъёмах вместе.
  assert.ok(day.totalDistance >= Math.floor(sum(day.segments, (segment) => segment.distance)), "весь путь");
  day.segments.forEach((segment, index) => {
    assert.equal(segment.index, index);
    assert.ok(segment.end > segment.start && segment.vertical >= rules.track.minVerticalMeters);
    if (index > 0) assert.ok(segment.start >= day.segments[index - 1].end, "по времени, без наложений");
    assert.equal("trails" in segment, segment.kind === "run");
    assert.equal("lift" in segment, segment.kind === "lift");
  });
}

test("архив: день на Idre Fjäll совпадает с зачётом сезона", () => {
  for (const seed of [1, 2, 3, 4]) {
    const phone = skiDay(idre, { seed, laps: 12 });
    const days = archive(phone.points);
    assert.equal(days.length, 1, `зерно ${seed}`);
    const [day] = days;
    assert.equal(day.resort, "idre-fjall");
    assert.equal(day.date, "2026-12-28");
    assert.equal(day.timeZone, DEFAULT_TIME_ZONE);
    assert.equal(day.lat, null);
    assert.deepEqual(day.source, { count: phone.points.length, last: phone.points.at(-1).t });
    assert.ok(day.runs >= 11 && day.lifts >= 11, `зерно ${seed}: спусков ${day.runs}, подъёмов ${day.lifts}`);
    assertConsistent(day);
    assertMatchesSeason(phone.points, days, `зерно ${seed}`);
  }
});

test("архив: курорты каталога совпадают с зачётом сезона, у спуска бывает и две трассы", () => {
  let most = 0;
  for (const [name, hill] of [["are", are], ["bjornrike", bjornrike]]) {
    for (const seed of [3, 5]) {
      const phone = skiDay(hill, { seed, laps: 10, lift: seed });
      const days = archive(phone.points);
      assert.deepEqual(days.map((day) => day.resort), [name], `${name}, зерно ${seed}`);
      assertConsistent(days[0]);
      assertMatchesSeason(phone.points, days, `${name}, зерно ${seed}`);
      most = Math.max(most, ...runsOf(days[0]).map((run) => run.trails.length));
    }
  }
  assert.equal(most, 2, "один спуск прошёл две трассы подряд");
});

test("архив: целый день с дорогой и обедом — одна запись, дорога вне каталога дня не даёт", () => {
  const road = [[-5500, -3000], [-4200, -2400], [-3000, -1500], [-1800, -900], [-1239, -389]];
  const phone = new Phone(idre, { seed: 11 });
  phone.place = road[0];
  drive(phone, road);
  phone.wait(600);
  ski(phone, 5);
  phone.travel([phone.place, road.at(-1)], 3);
  phone.wait(2400, { indoor: true });
  ski(phone, 5);
  phone.travel([phone.place, road.at(-1)], 3);
  drive(phone, [...road].reverse());
  const days = archive(phone.points);
  assert.deepEqual(days.map((day) => day.key), ["2026-12-28|idre-fjall"]);
  assert.ok(days[0].source.count < phone.points.length, "точки дороги вне круга курорта в отпечаток записи не входят");
  assertConsistent(days[0]);
  assertMatchesSeason(phone.points, days);
});

test("архив: трасса у спуска — идентификатор, номер, имя и время по створам", () => {
  const piste = idre.data.pistes.find((item) => item.number === 1);
  const phone = new Phone(idre, { seed: 2, noise: 0 });
  const line = idre.oriented(piste.coords, true);
  phone.place = line[0];
  // Без стояния у верхнего створа: время по створам идёт от точки, ближайшей к нему.
  phone.travel(line, 9, { kind: "run" });
  phone.wait(30);
  const [day] = archive(phone.points);
  const [run] = runsOf(day);
  assert.equal(day.runs, 1);
  assert.equal(run.trails.length, 1);
  const [trail] = run.trails;
  assert.deepEqual({ id: trail.id, label: trail.label, name: trail.name, length: trail.length }, { id: "idre:1", label: "1", name: piste.name, length: 875 });
  assert.ok(Math.abs(trail.seconds - piste.length / 9) < 5, `время ${trail.seconds} с на ${piste.length} м`);
  assert.equal(trail.seconds, Math.round((trail.end - trail.start) * 10) / 10);
  assert.ok(trail.start >= run.start - 20 && trail.end <= run.end + 5);
});

test("архив: день на двух курортах — две записи", () => {
  const morning = skiDay(idre, { seed: 6, laps: 5 });
  const evening = skiDay(are, { seed: 7, laps: 5, start: at(14) });
  const points = [...morning.points, ...evening.points];
  const days = archive(points);
  assert.deepEqual(days.map((day) => day.key), ["2026-12-28|idre-fjall", "2026-12-28|are"]);
  assert.equal(days[0].source.count, morning.points.length);
  assert.equal(days[1].source.count, evening.points.length);
  days.forEach(assertConsistent);
  assertMatchesSeason(points, days);
  // Каждая запись та же, что и без второго курорта.
  assert.deepEqual(days[0], archive(morning.points)[0]);
  assert.deepEqual(days[1], archive(evening.points)[0]);
});

test("архив: день вне каталога не теряется — запись с координатами центра катания", () => {
  const phone = skiDay(nowhere, { seed: 4, laps: 8 });
  const days = archive(phone.points);
  assert.equal(days.length, 1);
  const [day] = days;
  assert.equal(day.resort, null);
  assert.equal(day.key, "2026-12-28|off");
  assert.ok(day.runs >= 7);
  // Центр — на горе: в пределах её размера от вершины.
  const [lat, lon] = nowhere.world([0, 0]);
  assert.ok(Math.abs(day.lat - lat) < 0.03 && Math.abs(day.lon - lon) < 0.06, `центр ${day.lat}, ${day.lon}`);
  assert.ok(runsOf(day).every((run) => run.trails.length === 0), "трасс вне каталога нет");
  assert.ok(liftsOf(day).every((lift) => lift.lift === null), "лифтов вне каталога нет");
  assertConsistent(day);
  assertMatchesSeason(phone.points, days);
  // seasonDay без пробного режима такие точки выбрасывает, архив — нет.
  assert.equal(seasonDay(phone.points, resorts, trackRules).places.length, 0);
});

test("архив: катание через полночь делится по местной дате", () => {
  // 23:10 по шведскому времени: первые круги до полуночи, остальные после.
  const phone = skiDay(idre, { seed: 5, laps: 8, start: at(22, 10) });
  assert.ok(phone.points.at(-1).t > at(23) + 900, "день дошёл до следующей даты");
  const days = archive(phone.points);
  assert.deepEqual(days.map((day) => day.key), ["2026-12-28|idre-fjall", "2026-12-29|idre-fjall"]);
  const before = phone.points.filter((point) => point.t < at(23));
  assert.deepEqual(days[0].source, { count: before.length, last: before.at(-1).t });
  assert.equal(days[1].source.count, phone.points.length - before.length);
  assert.ok(days[0].segments.every((segment) => segment.end < at(23)));
  assert.ok(days[1].segments.every((segment) => segment.start >= at(23)));
  days.forEach(assertConsistent);
  assertMatchesSeason(phone.points, days);
  // Каждая дата считается так же, как если бы её точки пришли отдельно.
  assert.deepEqual(archive(before), [days[0]]);
});

test("архив: пояс вне каталога приходит параметром, у курорта задаётся полем timezone", () => {
  // 23:30 UTC 10 января: в Швеции уже 11-е, в Денвере ещё 10-е.
  const start = Date.UTC(2027, 0, 10, 23, 30) / 1000;
  const off = skiDay(nowhere, { seed: 3, laps: 2, start });
  assert.deepEqual(archive(off.points).map((day) => [day.date, day.timeZone]), [["2027-01-11", "Europe/Stockholm"]]);
  assert.deepEqual(archive(off.points, { timeZone: "America/Denver" }).map((day) => [day.date, day.timeZone]), [["2027-01-10", "America/Denver"]]);

  const here = skiDay(idre, { seed: 3, laps: 2, start });
  assert.deepEqual(archive(here.points, { timeZone: "America/Denver" }).map((day) => day.date), ["2027-01-11"], "у курорта свой пояс, параметр его не меняет");
  const moved = resorts.map((resort) => (resort.id === "idre-fjall" ? { ...resort, timezone: "America/Denver" } : resort));
  assert.deepEqual(archive(here.points, { resorts: moved }).map((day) => [day.date, day.timeZone]), [["2027-01-10", "America/Denver"]]);
  assert.throws(() => archive(off.points, { timeZone: "Nowhere/Nothing" }), RangeError);
});

test("архив: пояс вне каталога по долготе — функцией от точки", () => {
  assert.deepEqual([18.07, 12.86, 0, -3, 139.7, -105.9, 179, -179].map(zoneByLongitude), [
    "Etc/GMT-1", "Etc/GMT-1", "Etc/GMT", "Etc/GMT", "Etc/GMT-9", "Etc/GMT+7", "Etc/GMT-12", "Etc/GMT+12",
  ]);
  // 20:30 UTC: на долготе 17,9° (UTC+1) ещё 10 января, а в поясе UTC+9 уже 11-е.
  const phone = skiDay(nowhere, { seed: 3, laps: 2, start: Date.UTC(2027, 0, 10, 20, 30) / 1000 });
  const byPoint = archive(phone.points, { timeZone: (point) => zoneByLongitude(point.lon) });
  assert.deepEqual(byPoint.map((day) => [day.date, day.timeZone]), [["2027-01-10", "Etc/GMT-1"]]);
  assert.deepEqual(archive(phone.points, { timeZone: () => "Etc/GMT-9" }).map((day) => day.date), ["2027-01-11"]);
  assert.deepEqual(byPoint[0].segments, archive(phone.points, { timeZone: "Etc/GMT-1" })[0].segments);
});

test("архив: группы без спусков видны отдельно, со своим отпечатком", () => {
  // Утро на Åre со спусками, вечером только подъём на Idre.
  const morning = skiDay(are, { seed: 7, laps: 3 });
  const line = idre.oriented(idre.data.lifts.find((lift) => lift.length > 450).coords, false);
  const evening = new Phone(idre, { seed: 6, start: at(15) });
  evening.place = line[0];
  evening.wait(60);
  evening.travel(line, 4.8);
  evening.wait(60);
  const { days, quiet } = archiveGroups([...morning.points, ...evening.points], { resorts, rules });
  assert.deepEqual(days.map((day) => day.key), ["2026-12-28|are"]);
  assert.deepEqual(quiet, [
    { key: "2026-12-28|idre-fjall", date: "2026-12-28", timeZone: DEFAULT_TIME_ZONE, resort: "idre-fjall", source: fingerprint(evening.points) },
  ]);
  assert.deepEqual(days, archive([...morning.points, ...evening.points]));
});

test("архив: местная дата знает про летнее время", () => {
  const stockholm = localDates("Europe/Stockholm");
  assert.equal(stockholm(Date.UTC(2026, 11, 28, 22, 59, 59) / 1000), "2026-12-28");
  assert.equal(stockholm(Date.UTC(2026, 11, 28, 23, 0) / 1000), "2026-12-29");
  // В апреле в Швеции летнее время, на два часа впереди UTC.
  assert.equal(stockholm(Date.UTC(2027, 3, 10, 21, 59, 59) / 1000), "2027-04-10");
  assert.equal(stockholm(Date.UTC(2027, 3, 10, 22, 0) / 1000), "2027-04-11");
  assert.equal(localDates("Asia/Tokyo")(Date.UTC(2027, 0, 10, 15, 0) / 1000), "2027-01-11");
});

test("архив: те же точки — те же записи и тот же отпечаток", () => {
  const phone = skiDay(are, { seed: 9, laps: 6 });
  const first = archive(phone.points);
  const second = archive(phone.points);
  assert.deepEqual(second, first);
  // И для копии точек, пришедшей из базы заново, и в виде JSON: запись хранится как есть.
  const again = archive(phone.points.map((point) => ({ ...point })));
  assert.deepEqual(again, first);
  assert.equal(JSON.stringify(again), JSON.stringify(first));
  assert.deepEqual(first[0].source, fingerprint(phone.points));
});

test("архив: новые точки меняют отпечаток только своей записи", () => {
  const monday = skiDay(idre, { seed: 1, laps: 4 });
  const tuesday = skiDay(idre, { seed: 2, laps: 4, start: at(8, 0, 29) });
  const half = Math.floor(tuesday.points.length / 2);
  const early = archive([...monday.points, ...tuesday.points.slice(0, half)]);
  const late = archive([...monday.points, ...tuesday.points]);
  assert.deepEqual(late.map((day) => day.date), ["2026-12-28", "2026-12-29"]);
  assert.deepEqual(late[0], early[0], "вчерашняя запись не изменилась");
  assert.notDeepEqual(late[1].source, early[1].source);
  assert.equal(late[1].source.count, tuesday.points.length);
  assert.ok(late[1].source.last > early[1].source.last);
  assert.ok(late[1].runs > early[1].runs);
  // Одна новая точка — уже другой отпечаток.
  const one = archive([...monday.points, ...tuesday.points.slice(0, half + 1)]);
  assert.equal(one[1].source.count, early[1].source.count + 1);
  assert.deepEqual(fingerprint([]), { count: 0, last: null });
});

test("архив: лифт опознан по линиям каталога и ни разу не перепутан; у Idre линий лифтов на сервере нет", () => {
  let named = 0;
  let total = 0;
  for (const [hill, seed] of [[are, 1], [are, 2], [bjornrike, 1], [loadHill("-vemdalsskalet"), 1]]) {
    const phone = skiDay(hill, { seed, laps: 10 });
    const rides = phone.truth.filter((item) => item.kind === "lift");
    for (const segment of liftsOf(archive(phone.points)[0])) {
      total += 1;
      if (!segment.lift) continue;
      named += 1;
      const real = rides.filter((ride) => Math.min(ride.end, segment.end) > Math.max(ride.start, segment.start)).map((ride) => ride.name);
      // В каталоге имя лифта с номером («H23 - Gondolen»), в модели горы без него.
      assert.ok(real.some((name) => segment.lift.name.endsWith(name)), `${segment.lift.name} вместо ${real}`);
      assert.ok(segment.lift.kind);
    }
  }
  assert.ok(named >= total * 0.6, `опознано ${named} из ${total}`);
  const idreDay = archive(skiDay(idre, { seed: 1, laps: 4 }).points)[0];
  assert.ok(liftsOf(idreDay).length >= 4 && liftsOf(idreDay).every((segment) => segment.lift === null));
});

test("архив: без катания записей нет", () => {
  assert.deepEqual(archive([]), []);
  const phone = new Phone(idre, { seed: 5 });
  phone.place = [-1239, -389];
  phone.wait(1800, { indoor: true });
  assert.deepEqual(archive(phone.points), []);
  // Только подъём, без спуска: не день катания, как и в зачёте сезона.
  const lift = idre.data.lifts.find((item) => item.length > 450);
  const up = new Phone(idre, { seed: 6 });
  up.place = idre.oriented(lift.coords, false)[0];
  up.wait(60);
  up.travel(idre.oriented(lift.coords, false), 4.8);
  up.wait(60);
  assert.deepEqual(archive(up.points), []);
  assert.equal(seasonDay(up.points, resorts, trackRules, true).places.length, 0);
});

test("архив: целый день считается быстро", () => {
  const phone = skiDay(idre, { seed: 9, laps: 45 });
  assert.ok(phone.points.length > 20_000);
  const started = performance.now();
  const days = archive(phone.points);
  assert.ok(performance.now() - started < 2000);
  assertMatchesSeason(phone.points, days);
});

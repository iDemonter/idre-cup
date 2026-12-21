// Архив катания в базе и «Мои сезоны»: миграция 012 на живых данных, заполнение прошлого,
// обновление по отпечатку, совпадение с /v1/season, доступ только владельца, профиль без кубка.
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { PARSER_VERSION, zoneByLongitude } from "../src/archive.js";
import { createArchiveStore } from "../src/archive-store.js";
import { migrate } from "../src/migrate.js";
import { loadResorts } from "../src/season.js";
import { Phone, loadHill, ski } from "./day-sim.js";
import { databaseUrl, freshDb, options, startServer } from "./support.js";

const folder = new URL("../db/migrations/", import.meta.url);
const sqlOf = (file) => readFileSync(new URL(file, folder), "utf8");
const rollback012 = readFileSync(new URL("../db/rollback/012-ride-archive.sql", import.meta.url), "utf8");
const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8"));
const hash = (token) => createHash("sha256").update(token).digest("hex");
const idre = loadHill();

/** Выдуманный день на Idre Fjäll в виде, в котором точки шлёт телефон. */
function skiDay(start, { seed = 1, laps = 5 } = {}) {
  const phone = new Phone(idre, { seed, start });
  const big = idre.data.lifts.filter((item) => item.length > 450);
  phone.place = idre.oriented(big[0].coords, false)[0];
  ski(phone, laps);
  return phone.points.map((point) => [point.t, point.lat, point.lon, point.alt, point.speed, point.acc]);
}
/** Только подъём, без спуска: не день катания. */
function liftOnly(start) {
  const phone = new Phone(idre, { seed: 3, start });
  const line = idre.oriented(idre.data.lifts.find((item) => item.length > 450).coords, false);
  phone.place = line[0];
  phone.wait(60);
  phone.travel(line, 4.8);
  phone.wait(60);
  return phone.points.map((point) => [point.t, point.lat, point.lon, point.alt, point.speed, point.acc]);
}

const utc = (date, hour = 9) => Date.parse(`${date}T${String(hour).padStart(2, "0")}:00:00Z`) / 1000;
const isoDate = (t) => new Date(t * 1000).toISOString().slice(0, 10);
const seasonOf = (date) => String(Number(date.slice(5, 7)) >= 7 ? Number(date.slice(0, 4)) : Number(date.slice(0, 4)) - 1);
// Вчера и позавчера в 9:00 UTC: в Швеции это утро той же даты, и точки не из будущего.
const NOW = Math.floor(Date.now() / 1000);
const YESTERDAY = isoDate(NOW - 86_400);
const EARLIER = isoDate(NOW - 2 * 86_400);

let db;
let server;
let call;
let archive;
const ids = {};
const keys = { ivan: "old-key-ivan", oleg: "old-key-oleg" };
// Прошлое, записанное ещё прежним сервером: два сезона назад, прошлый сезон и день без спусков.
const past = {
  "2025-03-10": skiDay(utc("2025-03-10"), { seed: 1 }),
  "2026-02-14": skiDay(utc("2026-02-14"), { seed: 2 }),
  "2026-02-15": liftOnly(utc("2026-02-15")),
};

// Адрес той же схемы для команд, которые запускаются отдельным процессом.
const schemaUrl = databaseUrl && `${databaseUrl}${databaseUrl.includes("?") ? "&" : "?"}options=-c%20search_path%3Dmy_seasons_test`;
const count = async (table) => (await db.query(`select count(*)::int as count from ${table}`)).rows[0].count;
const daysOf = async (riderId) =>
  (
    await db.query(
      `select id, to_char(local_date, 'YYYY-MM-DD') as date, place, time_zone, vertical_m, runs, lifts, source_count,
              rules_version, parser_version, extract(epoch from updated_at)::float8 as updated_at
       from ride_days where rider_id = $1 order by local_date`,
      [riderId],
    )
  ).rows;
const riderOf = async (participantId) => (await db.query("select rider_id from participants where id = $1", [participantId])).rows[0].rider_id;
const send = (token, points) => call("POST", "/v1/tracks", { token, body: { points } });

async function insertOldPoints(participantId, points) {
  await db.query(
    `insert into track_points (participant_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
     select $1, to_timestamp(u.t), u.lat, u.lon, u.alt, u.speed, u.acc
     from unnest($2::double precision[], $3::double precision[], $4::double precision[], $5::real[], $6::real[], $7::real[])
       as u(t, lat, lon, alt, speed, acc)`,
    [participantId, ...[0, 1, 2, 3, 4, 5].map((index) => points.map((point) => point[index]))],
  );
}

before(async () => {
  if (options.skip) return;
  db = await freshDb("my_seasons_test");

  // Схема до профилей (001–010) с кубком, двумя участниками и точками, как на нынешнем сервере.
  await db.query("create table schema_migrations (name text primary key, applied_at timestamptz not null default now())");
  for (const file of readdirSync(folder).filter((name) => name.endsWith(".sql") && name < "011").sort()) {
    await db.query(sqlOf(file));
    await db.query("insert into schema_migrations (name) values ($1)", [file]);
  }
  const cup = await db.query("insert into cups (name, invite_code, starts_on) values ('Старый кубок', 'OLDCUP', current_date) returning id");
  const person = async (name, key, admin) =>
    (
      await db.query("insert into participants (cup_id, name, device_token_hash, is_admin) values ($1, $2, $3, $4) returning id", [
        cup.rows[0].id,
        name,
        hash(key),
        admin,
      ])
    ).rows[0].id;
  ids.ivan = await person("Иван", keys.ivan, true);
  ids.oleg = await person("Олег", keys.oleg, false);
  for (const points of Object.values(past)) await insertOldPoints(ids.ivan, points);
  await insertOldPoints(ids.oleg, past["2026-02-14"]);

  // 011 и 012 применяет сам сервер при запуске.
  await migrate(db, () => {});
  ids.ivanRider = await riderOf(ids.ivan);
  ids.olegRider = await riderOf(ids.oleg);
  server = await startServer(db);
  call = server.call;
  archive = server.app.locals.archive;
});

after(async () => {
  await archive?.idle();
  server?.close();
  await db?.end();
});

test("миграция 012: новые таблицы пустые, прежние данные и запросы на месте, повтор ничего не меняет", options, async () => {
  assert.deepEqual([await count("ride_days"), await count("ride_runs"), await count("ride_trail_passes")], [0, 0, 0]);
  const points = await count("track_points");
  assert.equal(points, Object.values(past).reduce((sum, list) => sum + list.length, 0) + past["2026-02-14"].length);
  await db.query(sqlOf("012-ride-archive.sql"));
  await db.query(sqlOf("012-ride-archive.sql"));
  assert.equal(await count("track_points"), points);
  // Нынешнее приложение работает прежними ключами.
  const me = await call("GET", "/v1/me", { token: keys.ivan });
  assert.equal(me.body.me.id, ids.ivan);
  for (const path of ["/v1/day", "/v1/standings", "/v1/season", "/v1/crowns"]) {
    assert.equal((await call("GET", path, { token: keys.ivan })).status, 200, path);
  }
  // До заполнения прошлого «Мои сезоны» отвечают пустым списком, а не ошибкой.
  const empty = await call("GET", "/v1/profile/seasons/all", { token: keys.ivan });
  assert.equal(empty.status, 200);
  assert.deepEqual(empty.body.days, []);
  assert.equal(empty.body.totals.days, 0);
  assert.deepEqual(empty.body.records, { vertical: null, runs: null, trailTime: null });
});

test("заполнение прошлого: записи из сырых точек у каждого профиля, повторный запуск ничего не пишет", options, async () => {
  const store = createArchiveStore({ db, resorts: loadResorts(rules), rules });
  const reports = [];
  const first = await store.backfill({ report: (id, counts) => reports.push([id, counts.written]) });
  assert.equal(first.riders, 2);
  assert.equal(first.written, 3, "два дня Ивана и один Олега; день без спусков записи не даёт");
  assert.equal(first.failed, 0);
  assert.deepEqual(new Map(reports), new Map([[ids.ivanRider, 2], [ids.olegRider, 1]]));

  const mine = await daysOf(ids.ivanRider);
  assert.deepEqual(mine.map((day) => [day.date, day.place, day.time_zone]), [
    ["2025-03-10", "idre-fjall", "Europe/Stockholm"],
    ["2026-02-14", "idre-fjall", "Europe/Stockholm"],
  ]);
  for (const day of mine) {
    assert.equal(day.source_count, past[day.date].length, "отпечаток — все точки дня");
    assert.ok(day.runs >= 4 && day.lifts >= 4 && day.vertical_m > 500);
    assert.equal(day.rules_version, rules.version);
    assert.equal(day.parser_version, PARSER_VERSION);
    const runs = await db.query("select kind, count(*)::int as count from ride_runs where day_id = $1 group by kind", [day.id]);
    assert.deepEqual(Object.fromEntries(runs.rows.map((row) => [row.kind, row.count])), { run: day.runs, lift: day.lifts });
  }
  assert.ok((await count("ride_trail_passes")) > 0, "пройденные трассы записаны");

  const before = JSON.stringify([await daysOf(ids.ivanRider), await daysOf(ids.olegRider)]);
  const second = await store.backfill();
  assert.deepEqual([second.written, second.removed, second.failed], [0, 0, 0]);
  assert.equal(JSON.stringify([await daysOf(ids.ivanRider), await daysOf(ids.olegRider)]), before, "ни одна запись не переписана");
  // Один профиль отдельно.
  assert.equal((await store.backfill({ riderId: ids.olegRider })).riders, 1);
});

test("сезоны: с 1 июля по 30 июня, текущий сезон есть всегда", options, async () => {
  const list = await call("GET", "/v1/profile/seasons", { token: keys.ivan });
  assert.equal(list.status, 200);
  const current = seasonOf(isoDate(NOW));
  assert.equal(list.body.current, current);
  const byId = new Map(list.body.seasons.map((season) => [season.id, season]));
  assert.deepEqual(list.body.seasons.map((season) => season.id), [...new Set([current, "2025", "2024"])].sort().reverse());
  assert.deepEqual(
    { name: byId.get("2025").name, from: byId.get("2025").from, to: byId.get("2025").to, days: byId.get("2025").days },
    { name: "2025/26", from: "2025-07-01", to: "2026-06-30", days: 1 },
  );
  assert.equal(byId.get("2024").days, 1, "10 марта 2025 — сезон 2024/25");
  assert.equal(list.body.all.days, 2);
  assert.equal(list.body.all.vertical, byId.get("2025").vertical + byId.get("2024").vertical);

  const season = await call("GET", "/v1/profile/seasons/2025", { token: keys.ivan });
  assert.deepEqual(season.body.season, { id: "2025", name: "2025/26", from: "2025-07-01", to: "2026-06-30" });
  assert.deepEqual(season.body.days.map((day) => day.date), ["2026-02-14"]);
  assert.equal((await call("GET", "/v1/profile/seasons/2020", { token: keys.ivan })).body.days.length, 0);
  assert.equal((await call("GET", "/v1/profile/seasons/зима", { token: keys.ivan })).body.error, "bad_season");
});

test("приём трека: записи появляются сами, тот же трек ничего не меняет, новые точки обновляют день", options, async () => {
  const day = skiDay(utc(YESTERDAY), { seed: 4, laps: 6 });
  const half = Math.floor(day.length / 2);
  const sent = await send(keys.ivan, day.slice(0, half));
  assert.equal(sent.status, 200);
  assert.equal(sent.body.saved, half);
  // Запрос «Моих сезонов» сам дожидается пересчёта: только что отправленный трек уже виден.
  const early = (await call("GET", "/v1/profile/seasons/all", { token: keys.ivan })).body.days.find((item) => item.date === YESTERDAY);
  assert.ok(early, "запись дня появилась");
  const stored = (await daysOf(ids.ivanRider)).find((item) => item.date === YESTERDAY);
  assert.equal(stored.source_count, half);

  // Повтор тех же точек: сервер их не сохраняет и архив не трогает.
  assert.equal((await send(keys.ivan, day.slice(0, half))).body.saved, 0);
  await archive.idle();
  // И прямой пересчёт с теми же точками запись не переписывает.
  const again = await archive.refresh(ids.ivanRider, day[0][0], day[half - 1][0]);
  assert.deepEqual([again.written, again.removed], [0, 0]);
  assert.equal((await daysOf(ids.ivanRider)).find((item) => item.date === YESTERDAY).updated_at, stored.updated_at);

  // Остальные точки дня: отпечаток другой, запись обновлена, это та же строка.
  assert.equal((await send(keys.ivan, day.slice(half))).body.saved, day.length - half);
  await archive.idle();
  const full = (await daysOf(ids.ivanRider)).find((item) => item.date === YESTERDAY);
  assert.equal(full.id, stored.id, "день обновлён, а не продублирован");
  assert.equal(full.source_count, day.length);
  assert.ok(full.runs > stored.runs && full.updated_at > stored.updated_at);
  // Прошлые дни при этом не тронуты.
  const old = (await daysOf(ids.ivanRider)).find((item) => item.date === "2026-02-14");
  assert.equal(old.source_count, past["2026-02-14"].length);
  ids.yesterday = full.id;
});

test("смена правил прошлый день не меняет: запись переписывает только пересчёт", options, async () => {
  const day = past["2025-03-10"];
  // Запись как будто посчитана прежними правилами и разбором.
  await db.query("update ride_days set rules_version = 1, parser_version = 0, vertical_m = 1 where rider_id = $1 and local_date = '2025-03-10'", [ids.ivanRider]);
  const kept = await archive.refresh(ids.ivanRider, day[0][0], day.at(-1)[0]);
  assert.deepEqual([kept.written, kept.removed], [0, 0]);
  const before = (await daysOf(ids.ivanRider)).find((item) => item.date === "2025-03-10");
  assert.deepEqual([before.rules_version, before.parser_version, before.vertical_m], [1, 0, 1]);

  const forced = await archive.refresh(ids.ivanRider, day[0][0], day.at(-1)[0], { force: true });
  assert.equal(forced.written, 1);
  const after = (await daysOf(ids.ivanRider)).find((item) => item.date === "2025-03-10");
  assert.deepEqual([after.rules_version, after.parser_version], [rules.version, PARSER_VERSION]);
  assert.ok(after.vertical_m > 500);
  assert.equal(after.id, before.id);
});

test("запись без спусков: остаётся, пока её точки те же, и уходит, когда они изменились", options, async () => {
  const quiet = past["2026-02-15"];
  const [from, to] = [quiet[0][0], quiet.at(-1)[0]];
  const fake = (sourceCount) =>
    db.query(
      `insert into ride_days (rider_id, local_date, time_zone, place, vertical_m, runs, lifts, top_speed_mps, distance_m,
                              total_distance_m, moving_s, source_count, source_last, rules_version, parser_version)
       values ($1, '2026-02-15', 'Europe/Stockholm', 'idre-fjall', 300, 1, 1, 12, 900, 2000, 600, $2, to_timestamp($3), 1, 0)
       on conflict (rider_id, local_date, place) do update set source_count = excluded.source_count`,
      [ids.ivanRider, sourceCount, to],
    );
  // Прежние правила видели здесь спуск, нынешние нет, а точки те же: прошлое не меняется.
  await fake(quiet.length);
  const kept = await archive.refresh(ids.ivanRider, from, to);
  assert.deepEqual([kept.written, kept.removed, kept.unchanged], [0, 0, 1]);
  assert.equal((await daysOf(ids.ivanRider)).filter((item) => item.date === "2026-02-15").length, 1);
  // Точки изменились (их стало больше, чем было при записи), спусков по-прежнему нет: дня катания нет.
  await fake(quiet.length - 10);
  assert.equal((await archive.refresh(ids.ivanRider, from, to)).removed, 1);
  assert.equal((await daysOf(ids.ivanRider)).filter((item) => item.date === "2026-02-15").length, 0);
  // Точек у записи не осталось совсем: она тоже уходит.
  await db.query(
    `insert into ride_days (rider_id, local_date, time_zone, place, vertical_m, runs, lifts, top_speed_mps, distance_m,
                            total_distance_m, moving_s, source_count, source_last, rules_version, parser_version)
     values ($1, '2026-02-15', 'Europe/Stockholm', 'are', 300, 1, 1, 12, 900, 2000, 600, 50, to_timestamp($2), 1, 0)`,
    [ids.ivanRider, to],
  );
  assert.equal((await archive.refresh(ids.ivanRider, from, to)).removed, 1);
  // Соседние дни пересчёт не задел.
  assert.deepEqual(
    (await daysOf(ids.ivanRider)).map((item) => item.date).filter((date) => date.startsWith("2026-02")),
    ["2026-02-14"],
  );
});

test("сбой архива приём трека не роняет: точки сохранены, следующий пересчёт всё исправляет", options, async () => {
  const day = skiDay(utc(EARLIER), { seed: 7, laps: 4 });
  const { refresh, log, delayMs } = archive;
  const logged = [];
  archive.delayMs = 0;
  archive.log = (message, error) => logged.push([message, error?.message]);
  archive.refresh = async () => {
    throw new Error("сбой расчёта");
  };
  try {
    const sent = await send(keys.oleg, day);
    assert.equal(sent.status, 200);
    assert.equal(sent.body.saved, day.length);
    await archive.idle();
  } finally {
    Object.assign(archive, { refresh, log, delayMs });
  }
  assert.equal(logged.length, 1);
  assert.equal(logged[0][1], "сбой расчёта");
  assert.equal((await daysOf(ids.olegRider)).filter((item) => item.date === EARLIER).length, 0);
  // То, что не посчиталось, подбирает пересчёт после запуска сервера.
  await archive.catchUp();
  assert.equal((await daysOf(ids.olegRider)).filter((item) => item.date === EARLIER).length, 1);
});

test("итоги архива совпадают с /v1/season за те же дни", options, async () => {
  const second = skiDay(utc(EARLIER), { seed: 9, laps: 5 });
  assert.equal((await send(keys.ivan, second)).body.saved, second.length);
  // Сезон кубка накрывает оба дня, какое бы число ни было сегодня.
  const cup = await call("PATCH", "/v1/cup", { token: keys.ivan, body: { seasonFrom: isoDate(NOW - 30 * 86_400), seasonTo: isoDate(NOW + 86_400) } });
  assert.equal(cup.status, 200);

  const season = await call("GET", "/v1/season", { token: keys.ivan });
  const row = season.body.rows.find((item) => item.id === ids.ivan);
  const mine = await call("GET", "/v1/profile/seasons/all", { token: keys.ivan });
  const recent = mine.body.days.filter((day) => day.date === YESTERDAY || day.date === EARLIER);
  assert.equal(row.days, 2);
  assert.deepEqual(
    recent.map((day) => ({ date: day.date, resorts: [day.place], vertical: day.vertical, runs: day.runs, topSpeed: day.topSpeed })),
    row.history.map(({ date, resorts, vertical, runs, topSpeed }) => ({ date, resorts, vertical, runs, topSpeed })),
  );
  assert.equal(recent.reduce((sum, day) => sum + day.vertical, 0), row.vertical);
  assert.equal(recent.reduce((sum, day) => sum + day.runs, 0), row.runs);
  assert.equal(Math.max(...recent.map((day) => day.topSpeed)), row.topSpeed);
  assert.equal(Math.max(...recent.map((day) => day.vertical)), row.bestDay);

  // Лучшее время на трассе в архиве — то же, что «моё время» в коронах сезона.
  const myTimes = new Map(season.body.crowns.filter((crown) => crown.mine !== null).map((crown) => [crown.trail, crown.mine]));
  const current = await call("GET", `/v1/profile/seasons/${seasonOf(YESTERDAY)}`, { token: keys.ivan });
  const recentTrails = new Map();
  for (const day of recent) {
    for (const trail of (await call("GET", `/v1/profile/days/${day.id}`, { token: keys.ivan })).body.trails) {
      recentTrails.set(trail.id, Math.min(recentTrails.get(trail.id) ?? Infinity, trail.best));
    }
  }
  assert.ok(recentTrails.size > 0);
  assert.deepEqual(new Map([...recentTrails].sort()), new Map([...myTimes].sort()));
  assert.ok(current.body.trails.length >= recentTrails.size);
});

test("сезон целиком: итоги, рекорды, дни и трассы сходятся между собой", options, async () => {
  const { body } = await call("GET", "/v1/profile/seasons/all", { token: keys.ivan });
  const { totals, records, days, trails } = body;
  assert.equal(body.season.id, "all");
  assert.deepEqual([body.season.from, body.season.to], ["2025-03-10", YESTERDAY]);
  assert.equal(days.length, 4);
  assert.deepEqual(days.map((day) => day.date), [YESTERDAY, EARLIER, "2026-02-14", "2025-03-10"], "новые сверху");
  assert.equal(totals.days, 4);
  for (const [total, field] of [["vertical", "vertical"], ["runs", "runs"], ["lifts", "lifts"], ["distance", "distance"], ["totalDistance", "totalDistance"], ["movingTime", "movingTime"]]) {
    assert.equal(totals[total], days.reduce((sum, day) => sum + day[field], 0), total);
  }
  assert.equal(totals.topSpeed, Math.max(...days.map((day) => day.topSpeed)));
  assert.equal(days.find((day) => day.id === totals.topSpeedDay.id).topSpeed, totals.topSpeed);
  assert.deepEqual(totals.resorts, [{ id: "idre-fjall", name: "Idre Fjäll", days: 4 }]);
  for (const day of days) {
    assert.deepEqual([day.resort, day.place, day.lat, day.lon, day.timeZone], ["idre-fjall", "Idre Fjäll", null, null, "Europe/Stockholm"]);
    assert.ok(day.totalDistance >= day.distance && day.movingTime > 0 && day.topSpeed > 0);
  }

  assert.equal(records.vertical.value, Math.max(...days.map((day) => day.vertical)));
  assert.equal(days.find((day) => day.id === records.vertical.day.id).vertical, records.vertical.value);
  assert.equal(records.runs.value, Math.max(...days.map((day) => day.runs)));
  assert.deepEqual(Object.keys(records.vertical.day), ["id", "date", "resort", "place"]);
  // Рекорд времени — проход с наибольшей средней скоростью; он есть среди трасс.
  const recordTrail = trails.find((trail) => trail.id === records.trailTime.trail.id);
  assert.ok(recordTrail && recordTrail.best <= records.trailTime.seconds);
  assert.ok(records.trailTime.speed > 3 && records.trailTime.speed < 40);

  assert.ok(trails.length > 0);
  for (const trail of trails) {
    assert.match(trail.id, /^idre:\d+$/);
    assert.ok(trail.label && trail.name && trail.passes >= 1 && trail.best > 5);
    assert.equal(trail.place, "Idre Fjäll");
    assert.ok(days.some((day) => day.id === trail.bestDay.id));
  }
  assert.deepEqual(trails.map((trail) => trail.passes), trails.map((trail) => trail.passes).sort((a, b) => b - a), "чаще пройденные сверху");
});

test("один день: спуски и подъёмы по времени, трассы и трек для повтора", options, async () => {
  const { status, body } = await call("GET", `/v1/profile/days/${ids.yesterday}`, { token: keys.ivan });
  assert.equal(status, 200);
  const { day, segments, trails, track } = body;
  assert.deepEqual([day.id, day.date, day.place], [ids.yesterday, YESTERDAY, "Idre Fjäll"]);
  const runs = segments.filter((segment) => segment.kind === "run");
  const lifts = segments.filter((segment) => segment.kind === "lift");
  assert.deepEqual([runs.length, lifts.length], [day.runs, day.lifts]);
  assert.deepEqual(segments.map((segment) => segment.index), segments.map((_, index) => index));
  assert.deepEqual(runs.map((run) => run.number), runs.map((_, index) => index + 1));
  assert.ok(lifts.every((lift) => lift.number === null && lift.lift === null && lift.trails.length === 0), "у Idre линий лифтов на сервере нет");
  assert.ok(Math.abs(runs.reduce((sum, run) => sum + run.vertical, 0) - day.vertical) <= 1);
  assert.equal(Math.max(...runs.map((run) => run.topSpeed)), day.topSpeed);
  assert.equal(segments[day.bestRun].topSpeed, day.topSpeed);
  assert.equal(day.liftTime, Math.round(lifts.reduce((sum, lift) => sum + lift.end - lift.start, 0)));
  for (let index = 1; index < segments.length; index += 1) assert.ok(segments[index].start >= segments[index - 1].end);

  const passed = runs.flatMap((run) => run.trails);
  assert.ok(passed.length > 0);
  assert.equal(trails.reduce((sum, trail) => sum + trail.passes, 0), passed.length);
  for (const trail of trails) {
    assert.equal(trail.best, Math.min(...passed.filter((pass) => pass.id === trail.id).map((pass) => pass.seconds)));
  }

  // Трек: точка раз в пять секунд, по времени, только этот день.
  assert.equal(track.step, 5);
  assert.ok(track.points.length > 300 && track.points.every((point) => point.length === 3));
  assert.ok(track.points.every((point, index) => index === 0 || point[0] > track.points[index - 1][0]));
  assert.ok(track.points[0][0] >= utc(YESTERDAY) && track.points.at(-1)[0] <= segments.at(-1).end + 600);
  assert.ok(Math.abs(track.points[0][1] - 61.89) < 0.1 && Math.abs(track.points[0][2] - 12.85) < 0.2);
});

test("история по трассе: проходы, лучшее и среднее время, какой по счёту спуск", options, async () => {
  const all = (await call("GET", "/v1/profile/seasons/all", { token: keys.ivan })).body;
  const [top] = all.trails;
  const { status, body } = await call("GET", `/v1/profile/trails/${encodeURIComponent(top.id)}`, { token: keys.ivan });
  assert.equal(status, 200);
  assert.deepEqual([body.trail.id, body.trail.label, body.trail.name, body.trail.place], [top.id, top.label, top.name, "Idre Fjäll"]);
  assert.ok(body.trail.length > 100);
  assert.equal(body.season, "all");
  assert.equal(body.passes, top.passes);
  assert.equal(body.list.length, top.passes);
  assert.equal(body.best, top.best);
  assert.equal(body.best, Math.min(...body.list.map((pass) => pass.seconds)));
  assert.equal(body.average, Math.round((body.list.reduce((sum, pass) => sum + pass.seconds, 0) / body.list.length) * 10) / 10);
  assert.equal(body.list.filter((pass) => pass.best).length, 1);
  assert.equal(body.list.find((pass) => pass.best).seconds, body.best);
  assert.ok(body.list.every((pass, index) => index === 0 || pass.start < body.list[index - 1].start), "новые сверху");
  for (const pass of body.list) {
    assert.ok(pass.run >= 1 && pass.end > pass.start);
    assert.ok(all.days.some((day) => day.id === pass.day.id && day.date === pass.day.date));
  }
  // Номер спуска совпадает с тем, что показывает день.
  const [recent] = body.list;
  const dayBody = (await call("GET", `/v1/profile/days/${recent.day.id}`, { token: keys.ivan })).body;
  const run = dayBody.segments.find((segment) => segment.trails.some((trail) => trail.id === top.id && trail.start === recent.start));
  assert.equal(run.number, recent.run);

  // По сезону — только его проходы; трасса каталога без проходов — пустой список; неизвестная — 404.
  const old = await call("GET", `/v1/profile/trails/${encodeURIComponent(top.id)}?season=2019`, { token: keys.ivan });
  assert.deepEqual([old.body.passes, old.body.best, old.body.average, old.body.list], [0, null, null, []]);
  const never = await call("GET", "/v1/profile/trails/are%3A31", { token: keys.ivan });
  assert.deepEqual([never.status, never.body.passes, never.body.trail.place, never.body.trail.difficulty], [200, 0, "Åre", "green"]);
  assert.equal((await call("GET", "/v1/profile/trails/nowhere%3A1", { token: keys.ivan })).body.error, "no_trail");
});

test("доступ только владельца: чужие дни и трассы не видны, без ключа — отказ", options, async () => {
  for (const path of ["/v1/profile/seasons", "/v1/profile/seasons/all", `/v1/profile/days/${ids.yesterday}`, "/v1/profile/trails/idre%3A1"]) {
    assert.equal((await call("GET", path)).status, 401, path);
    assert.equal((await call("GET", path, { token: "wrong-key" })).status, 401, path);
  }
  // Олег в том же кубке, но день Ивана ему не отдаётся: ответ тот же, что у несуществующего дня.
  const foreign = await call("GET", `/v1/profile/days/${ids.yesterday}`, { token: keys.oleg });
  assert.deepEqual([foreign.status, foreign.body.error], [404, "no_day"]);
  assert.equal((await call("GET", "/v1/profile/days/00000000-0000-4000-8000-000000000000", { token: keys.oleg })).status, 404);
  assert.equal((await call("GET", "/v1/profile/days/не-день", { token: keys.oleg })).status, 404);
  // В своих списках у Олега только свои дни.
  const oleg = (await call("GET", "/v1/profile/seasons/all", { token: keys.oleg })).body;
  assert.deepEqual(oleg.days.map((day) => day.date), [EARLIER, "2026-02-14"]);
  const ivan = (await call("GET", "/v1/profile/seasons/all", { token: keys.ivan })).body;
  assert.ok(oleg.days.every((day) => !ivan.days.some((other) => other.id === day.id)));
  // История по трассе — тоже только свои проходы.
  const [trail] = ivan.trails;
  const olegPasses = (await call("GET", `/v1/profile/trails/${encodeURIComponent(trail.id)}`, { token: keys.oleg })).body;
  const olegDays = new Set(oleg.days.map((day) => day.id));
  assert.ok(olegPasses.list.every((pass) => olegDays.has(pass.day.id)));
});

test("профиль без кубка: трек принимается, «Мои сезоны» работают, день вне каталога не теряется", options, async () => {
  const created = await call("POST", "/v1/profile", { body: { name: "Без кубка" } });
  assert.equal(created.status, 201);
  const { token } = created.body;
  assert.equal((await call("GET", "/v1/season", { token })).body.error, "no_active_cup");
  const empty = await call("GET", "/v1/profile/seasons", { token });
  assert.deepEqual([empty.status, empty.body.seasons.length, empty.body.seasons[0].days, empty.body.all.days], [200, 1, 0, 0]);

  // Тот же склон, сдвинутый на пять градусов к востоку: курортов каталога там нет.
  const off = skiDay(utc(YESTERDAY), { seed: 5, laps: 4 }).map(([t, lat, lon, ...rest]) => [t, lat, lon + 5, ...rest]);
  assert.equal((await send(token, off)).body.saved, off.length);
  const mine = await call("GET", "/v1/profile/seasons/all", { token });
  assert.equal(mine.body.days.length, 1);
  const [day] = mine.body.days;
  assert.deepEqual([day.date, day.resort, day.place, day.timeZone], [YESTERDAY, null, "Другое место", zoneByLongitude(off[0][2])]);
  assert.equal(day.timeZone, "Etc/GMT-1", "пояс вне каталога — по долготе");
  assert.ok(Math.abs(day.lat - 61.89) < 0.05 && Math.abs(day.lon - 17.85) < 0.1, `центр катания ${day.lat}, ${day.lon}`);
  assert.ok(day.runs >= 3);
  assert.deepEqual(mine.body.totals.resorts, [{ id: null, name: "Другое место", days: 1 }]);
  assert.deepEqual([mine.body.trails, mine.body.records.trailTime], [[], null]);
  const full = await call("GET", `/v1/profile/days/${day.id}`, { token });
  assert.equal(full.status, 200);
  assert.ok(full.body.track.points.length > 300 && full.body.segments.length >= 6);

  // Удаление профиля уносит и архив.
  const riderId = created.body.profile.id;
  assert.equal((await daysOf(riderId)).length, 1);
  assert.equal((await call("DELETE", "/v1/profile", { token })).status, 200);
  assert.equal((await daysOf(riderId)).length, 0);
  const orphans = await db.query("select count(*)::int as count from ride_runs r where not exists (select 1 from ride_days d where d.id = r.day_id)");
  assert.equal(orphans.rows[0].count, 0);
});

test("команда заполнения: запускается как на сервере, возвращает пропавшую запись и ничего не печатает о людях", options, async () => {
  await archive.idle();
  await db.query("delete from ride_days where rider_id = $1 and local_date = '2026-02-14'", [ids.olegRider]);
  const run = (...args) =>
    promisify(execFile)(process.execPath, [fileURLToPath(new URL("../src/backfill-archive.js", import.meta.url)), ...args], {
      env: { ...process.env, DATABASE_URL: schemaUrl },
    });
  const first = await run();
  assert.match(first.stdout, new RegExp(`${ids.olegRider}: записано 1, удалено 0`));
  assert.match(first.stdout, /записей дня записано: 1, удалено: 0/);
  assert.ok(!/Иван|Олег|61\.\d|12\.\d{3}/.test(first.stdout + first.stderr), "ни имён, ни координат");
  assert.equal((await daysOf(ids.olegRider)).filter((day) => day.date === "2026-02-14").length, 1);
  const second = await run("--rider", ids.olegRider);
  assert.match(second.stdout, /Профилей с точками: 1, записей дня записано: 0, удалено: 0/);
  await assert.rejects(run("--rider", "не-профиль"), (error) => error.code === 2);
});

test("откат 012: таблиц архива нет, приём трека и прежние запросы работают; 012 и заполнение возвращают записи", options, async () => {
  const before = (await daysOf(ids.ivanRider)).map((day) => [day.date, day.place, day.vertical_m, day.runs, day.source_count]);
  await archive.idle();
  await db.query(rollback012);
  const tables = await db.query("select table_name from information_schema.tables where table_schema = current_schema() and table_name in ('ride_days', 'ride_runs', 'ride_trail_passes')");
  assert.equal(tables.rows.length, 0);
  assert.equal((await db.query("select 1 from schema_migrations where name = '012-ride-archive.sql'")).rows.length, 0);

  // Новый код на базе без таблиц архива: точки сохраняются, кубок работает.
  const { log, delayMs } = archive;
  const logged = [];
  Object.assign(archive, { delayMs: 0, log: (message) => logged.push(message) });
  const extra = skiDay(utc(YESTERDAY, 14), { seed: 8, laps: 2 });
  try {
    assert.equal((await send(keys.ivan, extra)).body.saved, extra.length);
    await archive.idle();
  } finally {
    Object.assign(archive, { log, delayMs });
  }
  assert.equal(logged.length, 1);
  assert.equal((await call("GET", "/v1/day", { token: keys.ivan })).status, 200);
  assert.equal((await call("GET", "/v1/season", { token: keys.ivan })).status, 200);

  // Миграция применяется заново, заполнение возвращает записи; прошлые дни — те же.
  await migrate(db, () => {});
  const store = createArchiveStore({ db, resorts: loadResorts(rules), rules });
  const refilled = await store.backfill({ riderId: ids.ivanRider });
  assert.equal(refilled.written, before.length);
  const after = (await daysOf(ids.ivanRider)).map((day) => [day.date, day.place, day.vertical_m, day.runs, day.source_count]);
  assert.deepEqual(after.slice(0, 2), before.slice(0, 2));
  assert.equal(after.length, before.length);
  assert.ok(after.at(-1)[4] > before.at(-1)[4], "во вчерашнем дне прибавились точки, принятые без архива");
});

test("демо-кубок: после tools/seed-demo.js у участников в архиве уже есть дни, спуски и трассы", options, async () => {
  // Как в сборке приложения: сид идёт по HTTP к работающему серверу, а время дуэлей и событий сдвигает в его базе.
  const { stdout } = await promisify(execFile)(process.execPath, [fileURLToPath(new URL("../tools/seed-demo.js", import.meta.url)), server.base], {
    env: { ...process.env, DATABASE_URL: schemaUrl },
  });
  const demo = JSON.parse(stdout);
  assert.deepEqual(Object.keys(demo).sort(), ["code", "server", "tokens"], "вывод сида прежний: его читает сборка приложения");

  // Записи лежат в базе сразу после сида, до первого запроса приложения.
  const stored = await db.query(
    `select count(*)::int as days, coalesce(sum(d.runs), 0)::int as runs, count(distinct d.rider_id)::int as riders
       from ride_days d join participants p on p.rider_id = d.rider_id join cups c on c.id = p.cup_id
      where c.invite_code = $1`,
    [demo.code],
  );
  // Обычно 18 дней и 61 спуск; запас — на запуск около полуночи, когда круги делятся между датами.
  assert.equal(stored.rows[0].riders, 5);
  assert.ok(stored.rows[0].days >= 15 && stored.rows[0].runs >= 50, JSON.stringify(stored.rows[0]));

  const token = demo.tokens["Иван"];
  const list = await call("GET", "/v1/profile/seasons", { token });
  assert.equal(list.status, 200);
  const current = list.body.seasons.find((season) => season.id === list.body.current);
  assert.ok(current.days >= 2 && current.runs >= 5, JSON.stringify(current));
  const season = await call("GET", `/v1/profile/seasons/${current.id}`, { token });
  assert.ok(season.body.records.trailTime, "есть личный рекорд на трассе");
  assert.ok(season.body.trails.some((trail) => trail.label === "28"), "Иван проехал 28-ю");
  const day = await call("GET", `/v1/profile/days/${season.body.days[0].id}`, { token });
  assert.ok(day.body.segments.some((segment) => segment.kind === "run") && day.body.track.points.length > 50);
  const trail = await call("GET", `/v1/profile/trails/${encodeURIComponent(season.body.trails[0].id)}`, { token });
  assert.equal(trail.status, 200);
  assert.ok(trail.body.passes >= 1 && trail.body.list.length >= 1);

  // У Ивана есть прошлый сезон и второй курорт: точки прошлого сезона сид кладёт в базу сам и сам строит по ним архив.
  const past = list.body.seasons.find((item) => item.id === String(Number(current.id) - 1));
  assert.ok(past && past.days === 4 && past.runs === 20, JSON.stringify(list.body.seasons));
  assert.ok(list.body.all.days >= current.days + 4);
  const all = await call("GET", "/v1/profile/seasons/all", { token });
  assert.deepEqual(all.body.totals.resorts.map((resort) => resort.id).sort(), ["are", "idre-fjall"]);
  assert.ok(season.body.totals.resorts.some((resort) => resort.id === "are"), "день на Åre есть и в нынешнем сезоне");
  const lastYear = await call("GET", `/v1/profile/seasons/${past.id}`, { token });
  assert.equal(lastYear.body.records.vertical.day.resort, "are");
  const areDay = await call("GET", `/v1/profile/days/${lastYear.body.days.find((item) => item.resort === "are").id}`, { token });
  const lifts = areDay.body.segments.filter((segment) => segment.kind === "lift");
  assert.ok(lifts.length >= 4 && lifts.every((segment) => segment.lift?.name), "на Åre подъёмники опознаны");
  assert.ok(areDay.body.segments.filter((segment) => segment.kind === "run").every((segment) => segment.trails.length === 1), "каждый спуск — по трассе");
  // История по трассе идёт через оба сезона, лучшее время — из прошлого.
  const history = await call("GET", `/v1/profile/trails/${encodeURIComponent("idre:28")}`, { token });
  assert.equal(history.body.passes, 5);
  assert.ok(history.body.list.find((pass) => pass.best).day.date < current.from);

  // В зачёте сезона кубка прошлого сезона нет: только дни с начала сезона кубка.
  const cup = await call("GET", "/v1/season", { token });
  const mine = cup.body.rows.find((row) => row.name === "Иван");
  assert.ok(mine.history.every((day) => day.date >= cup.body.from));
  assert.equal(mine.days, current.days);
});

// Ачивки: условия и уровни (без базы), выдача с датой, которая не пропадает, прогресс, доступ только владельца,
// удаление профиля, миграция 015 и её откат. Часть с базой: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { achievementCatalog, evaluate, loadAchievementRules } from "../src/achievements.js";
import { migrate } from "../src/migrate.js";
import { loadResorts } from "../src/season.js";
import { cupDate, freshDb, lap, noonOf, options, startServer, trailRide } from "./support.js";

const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8"));
const config = loadAchievementRules();
const resorts = loadResorts(rules);
const catalog = achievementCatalog(resorts, config);
const empty = { days: [], trails: [], cups: [], duelWins: [], quizzes: [] };
const run = (data) => evaluate({ ...empty, ...data }, config, catalog, rules.train);
const day = (date, extra = {}) => ({ date, place: "idre-fjall", vertical: 0, runs: 1, ...extra });

// --- Условия, без базы.

test("каталог: у каждой ачивки свои пороги, за скорость ачивок нет", () => {
  const items = config.groups.flatMap((group) => group.items);
  assert.equal(items.length, 14);
  assert.equal(new Set(items.map((item) => item.id)).size, 14);
  for (const item of items) assert.deepEqual(item.levels, [...item.levels].sort((a, b) => a - b), item.id);
  assert.ok(items.every((item) => !/скорост/i.test(item.condition)));
  assert.ok(config.firstSteps.every((id) => items.some((item) => item.id === id)));
  assert.deepEqual([...run({}).keys()].sort(), items.map((item) => item.id).sort());
});

test("цвета трасс Idre совпадают с картой приложения", { skip: !existsSync(new URL("../../app/IdreCup/Resources/pistes.json", import.meta.url)) }, () => {
  const { pistes } = JSON.parse(readFileSync(new URL("../../app/IdreCup/Resources/pistes.json", import.meta.url), "utf8"));
  const { trails } = JSON.parse(readFileSync(new URL("../config/trails.json", import.meta.url), "utf8"));
  for (const trail of trails) {
    const colors = [...new Set(pistes.filter((piste) => piste.number === trail.number).map((piste) => piste.difficulty))];
    assert.equal(catalog.colors.get(`idre:${trail.number}`), colors.length === 1 ? colors[0] : undefined, `трасса ${trail.number}`);
  }
});

test("вертикаль: сезон с 1 июля, дата — день, когда порог взят", () => {
  const { value, dates } = run({
    days: [day("2026-06-30", { vertical: 9000 }), day("2026-07-01", { vertical: 4000 }), day("2026-12-05", { vertical: 6000 }), day("2026-12-06", { vertical: 3000 })],
  }).get("vertical");
  assert.equal(value, 13000);
  assert.deepEqual(dates, ["2026-12-05", null, null]);
});

test("марафон: два курорта за одну дату складываются", () => {
  const { value, dates } = run({ days: [day("2026-12-05", { runs: 14 }), day("2026-12-06", { runs: 10 }), day("2026-12-06", { runs: 15, place: "are" })] }).get("marathon");
  assert.equal(value, 25);
  assert.deepEqual(dates, ["2026-12-06", "2026-12-06", null]);
});

test("все цвета: четыре цвета за один день, трасса из частей разного цвета не считается", () => {
  const trails = (date, ...numbers) => numbers.map((number) => ({ date, trail: `idre:${number}` }));
  // 13 зелёная, 31 синяя, 28 красная, 24 чёрная; 1 на карте трёх цветов сразу.
  const spread = run({ trails: [...trails("2026-12-05", 13, 31, 28), ...trails("2026-12-06", 24, 1)] }).get("colors");
  assert.deepEqual([spread.value, spread.dates], [3, [null]]);
  assert.deepEqual(run({ trails: trails("2026-12-05", 13, 14, 31, 28, 24) }).get("colors").dates, ["2026-12-05"]);
});

test("коллекция: нужны все трассы курорта, прогресс — где доля больше", () => {
  const bjornrike = catalog.collections.find((resort) => resort.id === "bjornrike");
  const all = [...bjornrike.trails];
  const trails = all.map((trail, index) => ({ date: `2026-12-${String(index + 1).padStart(2, "0")}`, trail }));
  const partly = run({ trails: [...trails.slice(1), { date: "2026-12-01", trail: "idre:28" }] }).get("collection");
  assert.deepEqual([partly.place, partly.value, partly.targets, partly.dates], ["bjornrike", all.length - 1, [all.length], [null]]);
  assert.deepEqual(run({ trails }).get("collection").dates, [`2026-12-${all.length}`]);
  assert.ok(!catalog.collections.some((resort) => resort.id === "edsasdalen"), "горка с двумя трассами не собирается");
  assert.equal(run({}).get("collection").place, "idre-fjall");
});

test("путешественник: дни вне каталога не считаются", () => {
  const { value, dates } = run({
    days: [day("2026-12-01"), day("2026-12-02", { place: "off" }), day("2026-12-03", { place: "are" }), day("2026-12-04"), day("2026-12-05", { place: "bjornrike" })],
  }).get("traveler");
  assert.equal(value, 3);
  assert.deepEqual(dates, ["2026-12-05", null, null]);
});

const week = ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04"];
const cup = (extra = {}) => ({ me: "me", startsOn: week[0], days: 4, geofence: true, closedDates: week, results: null, passes: [], ...extra });
const pass = (id, date, seconds, { number = 28, start = 0 } = {}) => ({ id, number, date, start, end: start + seconds, seconds });
const table = (date, points) => ({ date, rows: Object.entries(points).map(([id, value]) => ({ id, points: value })) });

test("эверест: только дни этого кубка и только на Idre", () => {
  const days = [day("2026-11-30", { vertical: 5000 }), day(week[0], { vertical: 5000 }), day(week[1], { vertical: 3000, place: "are" }), day(week[2], { vertical: 3849 })];
  const { value, dates } = run({ days, cups: [cup()] }).get("everest");
  assert.deepEqual([value, dates], [8849, [week[2]]]);
  assert.equal(run({ days }).get("everest").value, 0, "без кубка Эвереста нет");
});

test("без прогулов: каждый день кубка, порог — его длина", () => {
  const some = run({ days: week.slice(1).map((date) => day(date)), cups: [cup()] }).get("everyday");
  assert.deepEqual([some.value, some.targets, some.dates], [3, [4], [null]]);
  assert.deepEqual(run({ days: week.map((date) => day(date)), cups: [cup()] }).get("everyday").dates, [week[3]]);
  assert.deepEqual(run({ days: [day(week[0])], cups: [cup({ days: 1 })] }).get("everyday").targets, [0], "короткий кубок не считается");
});

test("трон: три вечера подряд и хотя бы один соперник", () => {
  const mine = [pass("me", week[0], 60)];
  assert.equal(run({ cups: [cup({ passes: mine })] }).get("throne").dates[0], null, "корона без соперников не считается");
  assert.equal(run({ cups: [cup({ passes: [...mine, pass("oleg", week[0], 70)] })] }).get("throne").dates[0], week[2]);
  const lost = run({ cups: [cup({ passes: [...mine, pass("oleg", week[2], 50)] })] }).get("throne");
  assert.equal(lost.dates[0], null, "на третий вечер корону отобрали");
  assert.equal(run({ cups: [cup({ passes: [...mine, pass("oleg", week[0], 70)], closedDates: week.slice(0, 2) })] }).get("throne").value, 2, "день кубка ещё не закрыт");
});

test("цареубийца: корона была у единственного лидера, а вечером моя", () => {
  const passes = [pass("oleg", week[0], 60), pass("me", week[1], 55)];
  const results = (first) => ({ rows: [{ id: "me", place: 2 }], dayTables: [table(week[0], first), table(week[1], { me: 1, oleg: 1 })] });
  const take = (first, list = passes) => run({ cups: [cup({ passes: list, results: results(first) })] }).get("regicide").dates[0];
  assert.equal(take({ me: 3, oleg: 10, anna: 5 }), week[1]);
  assert.equal(take({ me: 3, oleg: 5, anna: 10 }), null, "лидер — другой");
  assert.equal(take({ me: 3, oleg: 10, anna: 10 }), null, "лидеров двое");
  assert.equal(take({ me: 3, oleg: 10 }, [pass("me", week[1], 55)]), null, "корона была ничья");
  assert.equal(run({ cups: [cup({ passes })] }).get("regicide").dates[0], null, "итога кубка ещё нет");
});

test("камбэк: один на последнем месте после любого дня, кроме последнего, и тройка в итоге", () => {
  const make = (place, first) => run({
    cups: [cup({ results: { rows: [{ id: "me", place }], dayTables: [table(week[0], first), table(week[1], { me: 50 })] } })],
  }).get("comeback").dates[0];
  const five = { me: 1, a: 2, b: 3, c: 4, d: 5 };
  assert.equal(make(3, five), week[3]);
  assert.equal(make(4, five), null);
  assert.equal(make(1, { ...five, a: 1 }), null, "последнее место делили двое");
  assert.equal(make(1, { me: 1, a: 2, b: 3 }), null, "в кубке меньше пяти человек");
});

test("паровозы: машинист стартует первым, состав — пять и больше", () => {
  const train = (date, ...ids) => ids.map((id, index) => pass(id, date, 60, { start: 1000 + index * 10 }));
  const first = run({ cups: [cup({ passes: [...train(week[0], "me", "a", "b"), ...train(week[1], "a", "me", "b", "c", "d")] })] });
  assert.deepEqual([first.get("engineer").value, first.get("engineer").dates], [1, [week[0], null, null]]);
  assert.deepEqual([first.get("train").value, first.get("train").dates], [5, [week[1]]]);
  assert.equal(run({ cups: [cup({ passes: train(week[0], "me", "a") })] }).get("engineer").value, 0, "двое — не паровоз");
});

test("дуэлянт и знаток", () => {
  assert.deepEqual(run({ duelWins: ["2026-12-05", "2026-12-01", "2026-12-04", "2026-12-02", "2026-12-03"] }).get("duelist").dates, ["2026-12-01", "2026-12-05", null]);
  const almost = run({ quizzes: [{ date: week[0], right: 9, total: 10 }, { date: week[1], right: 3, total: 10 }] }).get("quiz");
  assert.deepEqual([almost.value, almost.targets, almost.dates], [9, [10], [null]]);
  assert.deepEqual(run({ quizzes: [{ date: week[1], right: 10, total: 10 }, { date: week[0], right: 9, total: 10 }] }).get("quiz").dates, [week[1]]);
});

// --- С базой: выдача, доступ, удаление, миграция.

let db;
let server;
let call;
const tokens = {};
const riders = {};
const TODAY = cupDate(0);
const YESTERDAY = cupDate(-1);
const START = cupDate(-5);
const mine = async (name) => {
  const res = await call("GET", "/v1/profile/achievements", { token: tokens[name] });
  assert.equal(res.status, 200, JSON.stringify(res.body));
  return { ...res.body, items: new Map(res.body.groups.flatMap((group) => group.items).map((item) => [item.id, item])) };
};
// Сервер принимает не больше 5000 точек за раз.
const send = async (name, points) => {
  for (let from = 0; from < points.length; from += 4000) {
    assert.equal((await call("POST", "/v1/tracks", { token: tokens[name], body: { points: points.slice(from, from + 4000) } })).status, 200);
  }
};
const stored = async (name) =>
  (await db.query("select achievement, level, to_char(earned_on, 'YYYY-MM-DD') as date from rider_achievements where rider_id = $1 order by 1, 2", [riders[name]])).rows;
const laps = (start, count) => Array.from({ length: count }, (_, index) => lap(start + index * 420, { peakSpeed: 18 })).flat();

before(async () => {
  if (options.skip) return;
  db = await freshDb("achievements_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
  const created = await call("POST", "/v1/cups", { body: { cupName: "Кубок ачивок", name: "Иван", startsOn: START } });
  tokens["Иван"] = created.body.token;
  for (const name of ["Олег", "Анна"]) tokens[name] = (await call("POST", "/v1/join", { body: { code: created.body.cup.code, name } })).body.token;
  for (const name of Object.keys(tokens)) riders[name] = (await call("GET", "/v1/profile", { token: tokens[name] })).body.profile.id;
});

after(async () => {
  await server?.app.locals.archive.idle();
  server?.close();
  await db?.end();
});

test("ещё не катался: ачивок нет, ближайшие — те, что можно получить одному", options, async () => {
  const fresh = (await call("POST", "/v1/profile", { body: { name: "Даша" } })).body;
  const res = (await call("GET", "/v1/profile/achievements", { token: fresh.token })).body;
  assert.deepEqual([res.earned, res.total, res.nearest], [0, 14, ["marathon", "colors", "vertical"]]);
  assert.deepEqual(res.groups.map((group) => [group.name, group.items.length]), [["Катание", 6], ["Соревнование", 5], ["Компания", 3]]);
  const marathon = res.groups[0].items.find((item) => item.id === "marathon");
  assert.deepEqual([marathon.value, marathon.next, marathon.level, marathon.earnedOn], [0, 15, 0, null]);
  // Кубка ещё не было: порога нет, а не ноль.
  assert.equal(res.groups[1].items.find((item) => item.id === "everyday").next, null);
  assert.equal((await call("GET", "/v1/profile/achievements")).status, 401);
});

test("марафон: уровень с датой дня, повтор ничего не меняет, чужому не видно", options, async () => {
  await send("Иван", laps(noonOf(YESTERDAY) - 2 * 3600, 15));
  const first = (await mine("Иван")).items.get("marathon");
  assert.deepEqual([first.level, first.value, first.next, first.earnedOn], [1, 15, 25, YESTERDAY]);
  assert.deepEqual(first.levels.map((level) => level.earnedOn), [YESTERDAY, null, null]);
  const rows = await stored("Иван");
  await mine("Иван");
  assert.deepEqual(await stored("Иван"), rows);
  assert.equal((await mine("Олег")).items.get("marathon").level, 0);
});

test("полученная ачивка не пропадает, когда архив пересчитан и дня больше нет", options, async () => {
  await db.query("delete from ride_days where rider_id = $1", [riders["Иван"]]);
  const item = (await mine("Иван")).items.get("marathon");
  assert.deepEqual([item.level, item.earnedOn, item.value, item.next], [1, YESTERDAY, 0, 25]);
  await server.app.locals.archive.backfill({ riderId: riders["Иван"] });
  assert.equal((await mine("Иван")).items.get("marathon").value, 15);
});

test("паровоз кубка: машинист — кто стартовал первым; считает и ежечасный проход", options, async () => {
  const date = cupDate(-3);
  const start = noonOf(date);
  await send("Олег", trailRide(28, start, 15));
  await send("Иван", trailRide(28, start + 15, 13));
  await send("Анна", trailRide(28, start + 30, 12));
  await server.app.locals.archive.idle();
  await server.app.locals.achievements.sweep();
  assert.deepEqual((await stored("Олег")).map((row) => [row.achievement, row.level, row.date]).filter(([id]) => id === "engineer"), [["engineer", 1, date]]);
  const oleg = (await mine("Олег")).items;
  assert.deepEqual([oleg.get("train").value, oleg.get("train").next, oleg.get("train").level], [3, 5, 0]);
  // Корона на 28-й у Олега с того дня. Позавчерашний день закрыт в любое время суток, вчерашний — с полудня.
  assert.ok(oleg.get("throne").value >= 2);
  assert.equal((await mine("Анна")).items.get("engineer").level, 0);
});

test("дуэль и викторина: победа и ответы без ошибок", options, async () => {
  const ids = (await db.query("select id, rider_id, group_id from participants")).rows;
  const id = (name) => ids.find((row) => row.rider_id === riders[name]).id;
  const cupId = (await db.query("select id from cups")).rows[0].id;
  await db.query(
    `insert into duels (cup_id, challenger_id, opponent_id, kind, minutes, stake, status, starts_at, ends_at, winner_id)
     values ($1, $2, $3, 'speed', 30, 5, 'finished', now() - interval '2 hours', now() - interval '90 minutes', $2)`,
    [cupId, id("Анна"), id("Олег")],
  );
  const questions = [{ text: "?", options: ["а", "б"], correct: 1 }, { text: "?", options: ["а", "б"], correct: 0 }];
  const answers = { [id("Анна")]: { 0: { choice: 1, points: 900 }, 1: { choice: 0, points: 800 } }, [id("Олег")]: { 0: { choice: 1, points: 900 } } };
  await db.query(
    `insert into games (cup_id, day, kind, status, delays, closes_at, questions, answers) values ($1, $2, 'quiz', 'finished', '[]', now(), $3, $4)`,
    [cupId, TODAY, JSON.stringify(questions), JSON.stringify(answers)],
  );
  const anna = (await mine("Анна")).items;
  assert.equal(anna.get("duelist").level, 1);
  assert.deepEqual([anna.get("quiz").level, anna.get("quiz").earnedOn], [1, TODAY]);
  const oleg = (await mine("Олег")).items;
  assert.equal(oleg.get("duelist").level, 0);
  assert.deepEqual([oleg.get("quiz").level, oleg.get("quiz").value, oleg.get("quiz").next], [0, 1, 2], "пропущенный вопрос — ошибка");
});

test("итог кубка: сохранённые таблицы читаются", options, async () => {
  // Прошедший кубок той же группы: сервер считает и сохраняет его итог сам.
  const group = (await call("GET", "/v1/groups", { token: tokens["Иван"] })).body.activeGroup;
  const people = (await db.query("select id from participants order by joined_at")).rows.map((row) => row.id);
  const startsOn = cupDate(-20);
  for (const [name, offset, speed] of [["Олег", 0, 14], ["Анна", 0, 12], ["Иван", 1, 16]]) {
    await send(name, trailRide(20, noonOf(cupDate(-20 + offset)), speed));
  }
  await server.app.locals.archive.idle();
  const made = await call("POST", `/v1/groups/${group}/cups`, { token: tokens["Иван"], body: { name: "Прошлый", startsOn, days: 3, members: people } });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await server.app.locals.groups.saveDue();
  assert.equal((await db.query("select count(*)::int as count from cup_results")).rows[0].count, 1);
  // На 20-й корона была у Олега, он же лидер первого дня; назавтра её забрал Иван.
  const item = (await mine("Иван")).items.get("regicide");
  assert.deepEqual([item.level, item.earnedOn], [1, cupDate(-19)]);
  assert.equal((await mine("Анна")).items.get("regicide").level, 0);
});

test("удаление группы ачивку не отбирает, удаление профиля стирает", options, async () => {
  const kept = await stored("Олег");
  assert.ok(kept.length > 0);
  await db.query("delete from groups");
  assert.deepEqual(await stored("Олег"), kept);
  assert.equal((await mine("Олег")).items.get("engineer").level, 1);
  assert.equal((await call("DELETE", "/v1/profile", { token: tokens["Олег"] })).status, 200);
  assert.deepEqual(await stored("Олег"), []);
  // Проход, который успел начаться до удаления, строк не возвращает.
  await server.app.locals.achievements.award(riders["Олег"]);
  assert.deepEqual(await stored("Олег"), []);
});

test("миграция 015: повтор безвреден, откат убирает только свою таблицу", options, async () => {
  const sql = readFileSync(new URL("../db/migrations/015-achievements.sql", import.meta.url), "utf8");
  const before = await stored("Иван");
  await db.query(sql);
  assert.deepEqual(await stored("Иван"), before);
  const days = (await db.query("select count(*)::int as count from ride_days")).rows[0].count;
  await db.query(readFileSync(new URL("../db/rollback/015-achievements.sql", import.meta.url), "utf8"));
  assert.equal((await db.query("select to_regclass('rider_achievements') as name")).rows[0].name, null);
  assert.equal((await db.query("select count(*)::int as count from schema_migrations where name like '015%'")).rows[0].count, 0);
  assert.equal((await db.query("select count(*)::int as count from ride_days")).rows[0].count, days);
  await migrate(db, () => {});
  assert.deepEqual((await mine("Иван")).items.get("marathon").earnedOn, YESTERDAY, "после повторной миграции посчитано заново");
});

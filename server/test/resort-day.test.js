// Программа и часы курорта по дням: разбор таблицы config/resort-day.json и запрос /v1/resorts/:resort/days.
// Запросу нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { migrate } from "../src/migrate.js";
import { applies, daysFrom, hoursOn, loadResortDays, programOn, weekOf, weekdayOf } from "../src/resort-day.js";
import { freshDb, options, startServer } from "./support.js";

const tables = loadResortDays();
const idre = tables["idre-fjall"];
const place = (id) => idre.hours.find((item) => item.id === id);
const titles = (date) => programOn(idre, date).map((item) => `${item.start} ${item.title}`);
const hours = (id, date) => {
  const { opens, closes } = hoursOn(place(id), date);
  return opens ? `${opens}–${closes ?? "до позднего"}` : "закрыто";
};

test("дни и недели считаются по ISO, в том числе через Новый год", () => {
  assert.equal(weekdayOf("2027-01-04"), 1);
  assert.equal(weekdayOf("2027-01-10"), 7);
  assert.deepEqual(["2026-12-20", "2026-12-21", "2026-12-28", "2027-01-03", "2027-01-04", "2027-04-04"].map(weekOf), [51, 52, 53, 53, 1, 13]);
});

test("строка таблицы действует, когда верны все её условия", () => {
  assert.ok(applies({}, "2027-01-05"));
  assert.ok(applies({ from: "2027-01-05", to: "2027-01-05" }, "2027-01-05"));
  assert.ok(!applies({ from: "2027-01-06" }, "2027-01-05"));
  assert.ok(!applies({ to: "2027-01-04" }, "2027-01-05"));
  assert.ok(applies({ days: [2], weeks: [1] }, "2027-01-05"));
  assert.ok(!applies({ days: [2], weeks: [[2, 6]] }, "2027-01-05"));
  assert.ok(!applies({ days: [4], except: ["2026-12-24"] }, "2026-12-24"));
  // Недели 53–12 переходят через Новый год.
  assert.deepEqual(["2026-12-24", "2026-12-31", "2027-01-07", "2027-03-25", "2027-04-01"].map((date) => applies({ weeks: [[53, 12]] }, date)), [false, true, true, true, false]);
});

test("программа дня: по времени, без конца, если его нет на сайте", () => {
  assert.deepEqual(titles("2027-01-05"), [
    "11:00 В гости к Aske", "13:30 Встреча с Aske", "16:00 Дискотека на лыжах", "17:00 Вечер на снегокатах", "17:00 Снегоступы с гидом",
  ]);
  const wednesday = programOn(idre, "2027-01-06");
  assert.deepEqual(wednesday.map((item) => [item.id, item.start, item.end, item.note]), [
    ["vasalopp", "14:00", null, "беговые лыжи"],
    ["kids-afterski", "15:30", "16:00", null],
    ["afterski", "16:00", "17:30", "Hat Over Hills"],
  ]);
  assert.equal(wednesday[0].booking, idre.booking);
  assert.equal(wednesday[1].booking, null);
  assert.deepEqual(titles("2027-01-10"), [], "в воскресенье событий нет");
});

test("место встречи с Aske зависит от дня, в сочельник её нет", () => {
  const meet = (date) => programOn(idre, date).find((item) => item.id === "aske-meet");
  assert.deepEqual(["2027-01-05", "2027-01-07", "2027-01-09"].map((date) => meet(date).place), ["Askes lekplats", "Barnområde Syd", "Aktivitetscenter"]);
  assert.equal(meet("2027-01-07").map, "Skicenter Syd");
  assert.equal(meet("2026-12-24"), undefined);
});

test("событие со страницы бронирования — только в свою дату", () => {
  const days = daysFrom(idre, "2027-01-04", 14).filter((day) => day.program.some((item) => item.id === "bob-evening"));
  assert.deepEqual(days.map((day) => day.date), ["2027-01-05", "2027-01-07"]);
});

test("часы: исключения сильнее обычных дней", () => {
  assert.equal(hours("understallet", "2027-01-05"), "11:00–21:00");
  assert.equal(hours("understallet", "2026-12-24"), "закрыто");
  assert.equal(hours("understallet", "2027-04-04"), "10:00–15:00");
  assert.equal(hours("fabodcafeet", "2027-01-10"), "закрыто");
  assert.equal(hours("vildmarksnastet", "2027-01-05"), "11:00–17:00");
  assert.equal(hours("vildmarksnastet", "2027-01-06"), "11:00–22:00");
  assert.equal(hours("tjott", "2027-01-04"), "15:00–до позднего", "первый понедельник года открыт дополнительно");
  assert.equal(hours("tjott", "2027-01-11"), "закрыто");
  assert.equal(hours("vistet", "2026-12-31"), "закрыто");
  assert.equal(hours("vistet", "2027-01-05"), "закрыто", "с 3 по 11 января паб не работает");
  assert.equal(hours("vistet", "2027-01-12"), "17:00–22:00");
  assert.equal(hours("activity-center", "2027-01-10"), "10:00–21:30");
  assert.equal(hours("activity-center", "2027-01-17"), "закрыто", "воскресенье недели 2");
  assert.equal(hours("rental-syd", "2027-01-07"), "08:30–19:00");
  assert.equal(hours("mountain-sports", "2027-01-01"), "10:00–18:00");
  assert.equal(hours("reception", "2027-01-09"), "08:00–20:00");
  assert.equal(hoursOn(place("utsikten"), "2027-01-07").note, "вечером фондю, закроется раньше");
  assert.equal(hoursOn(place("utsikten"), "2027-01-05").note, null);
});

test("вне сезона таблицы дней нет", () => {
  assert.deepEqual(daysFrom(idre, "2027-04-02", 7).map((day) => day.date), ["2027-04-02", "2027-04-03", "2027-04-04"]);
  assert.deepEqual(daysFrom(idre, "2027-07-01", 7), []);
});

test("таблица без опечаток: время, даты, адреса, обязательные поля", () => {
  const clock = /^([01]\d|2[0-3]):[0-5]\d$/;
  const date = /^20\d\d-[01]\d-[0-3]\d$/;
  for (const [resort, table] of Object.entries(tables)) {
    for (const value of [table.checkedAt, table.from, table.to]) assert.match(value, date);
    const rows = [...table.program, ...table.hours];
    assert.equal(new Set(rows.map((item) => item.id)).size, rows.length, `${resort}: id не повторяются`);
    for (const item of rows) {
      assert.ok(item.when.length > 0, `${item.id}: нет ни одного дня`);
      for (const rule of item.when) {
        for (const value of [rule.from, rule.to, ...(rule.dates ?? []), ...(rule.except ?? [])].filter(Boolean)) {
          assert.match(value, date, item.id);
          assert.ok(value >= table.from && value <= table.to, `${item.id}: ${value} вне сезона`);
        }
        for (const value of rule.days ?? []) assert.ok(value >= 1 && value <= 7, item.id);
        for (const value of (rule.weeks ?? []).flat()) assert.ok(value >= 1 && value <= 53, item.id);
        for (const value of [rule.start, rule.end, rule.opens, rule.closes].filter(Boolean)) assert.match(value, clock, item.id);
      }
    }
    for (const item of table.program) {
      for (const rule of item.when) {
        const event = { ...item, ...rule };
        for (const field of ["title", "original", "place", "text", "start"]) assert.ok(event[field], `${item.id}: нет ${field}`);
        // Кончается раньше, чем началось, только то, что идёт за полночь.
        assert.ok(!event.end || event.end > event.start || event.start >= "20:00", `${item.id}: конец раньше начала`);
      }
    }
    for (const item of table.hours) {
      assert.ok(["food", "other"].includes(item.group), `${item.id}: группа`);
      assert.ok(item.name && item.place, item.id);
      if (item.menu) assert.match(item.menu, /^https:\/\//, item.id);
      for (const rule of item.when) assert.ok(rule.closed || rule.opens, `${item.id}: нет часов`);
    }
    assert.match(table.booking, /^https:\/\//);
  }
});

const scenery = new URL("../../app/IdreCup/Resources/scenery.json", import.meta.url);
test("метки мест есть на карте приложения", { skip: !existsSync(scenery) }, () => {
  const names = new Set(JSON.parse(readFileSync(scenery, "utf8")).places.map((item) => item.name));
  const used = [...idre.program.flatMap((item) => [item.map, ...item.when.map((rule) => rule.map)]), ...idre.hours.flatMap((item) => item.labels ?? [])];
  for (const name of used.filter(Boolean)) assert.ok(names.has(name), `нет метки «${name}»`);
});

let db;
let server;

before(async () => {
  if (options.skip) return;
  db = await freshDb("resort_day_test");
  await migrate(db, () => {});
  server = await startServer(db);
});

after(async () => {
  server?.close();
  await db?.end();
});

test("GET /v1/resorts/:resort/days", options, async () => {
  const { call } = server;
  const { token } = (await call("POST", "/v1/profile", { body: { name: "Анна" } })).body;
  const ask = (path) => call("GET", `/v1/resorts/${path}`, { token });

  assert.equal((await call("GET", "/v1/resorts/idre-fjall/days")).status, 401);
  assert.equal((await ask("nowhere/days")).status, 404);

  const week = await ask("idre-fjall/days?from=2027-01-04");
  assert.equal(week.status, 200);
  assert.deepEqual(week.body.resort, { id: "idre-fjall", name: "Idre Fjäll" });
  assert.equal(week.body.source, "idrefjall.se");
  assert.equal(week.body.checkedAt, idre.checkedAt);
  assert.equal(week.body.days.length, 7);
  assert.equal(week.body.days[0].date, "2027-01-04");
  assert.equal(week.body.days[1].program.length, 5);
  // Места одни на все дни, часы — у каждого дня свои, в том же порядке.
  assert.deepEqual(week.body.days[1].hours.map((item) => item.id), week.body.places.map((item) => item.id));
  const cafe = week.body.places.find((item) => item.id === "fabodcafeet");
  assert.equal(cafe.menu, null);
  assert.ok(week.body.places.find((item) => item.id === "charlies").menu);

  assert.equal((await ask("idre-fjall/days?from=2027-01-04&days=14")).body.days.length, 14);
  for (const query of ["days=0", "days=15", "days=1.5", "days=x"]) assert.equal((await ask(`idre-fjall/days?${query}`)).body.error, "bad_days", query);
  assert.equal((await ask("idre-fjall/days?from=завтра")).body.error, "bad_date");
  assert.equal((await ask("idre-fjall/days")).status, 200);
  assert.deepEqual((await ask("idre-fjall/days?from=2027-08-01")).body.days, []);

  // Курорт без таблицы: пустые списки, а не ошибка.
  const are = await ask("are/days?from=2027-01-04");
  assert.equal(are.status, 200);
  assert.deepEqual([are.body.days, are.body.places, are.body.checkedAt], [[], [], null]);
});

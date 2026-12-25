// Миграция 014 на живых данных: схема как до профилей (001–010) с кубком, участниками, точками и дуэлью,
// затем 011 → 012 → 013 → 014 — и приложение с прежними ключами работает, как работало; потом повторный запуск и откат.
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { migrate } from "../src/migrate.js";
import { cupDate, freshDb, lap, noonOf, options, startServer } from "./support.js";

const folder = new URL("../db/migrations/", import.meta.url);
const sqlOf = (file) => readFileSync(new URL(file, folder), "utf8");
const rollbackOf = (file) => readFileSync(new URL(`../db/rollback/${file}`, import.meta.url), "utf8");
const rollbackSql = rollbackOf("014-groups.sql");
// Личный план (миграция 013) принадлежит профилю: ни группы, ни их откат его не трогают. Всё выдумано.
const plan = { stay: { title: "Домик", lat: 61.88437, lon: 12.83965, from: "2027-01-03", to: "2027-01-09" }, lessons: [] };
const planOf = async (participantId) =>
  (await db.query("select r.plan from rider_plans r join participants p on p.rider_id = r.rider_id where p.id = $1", [participantId])).rows[0]?.plan ?? null;
const hash = (token) => createHash("sha256").update(token).digest("hex");

// Ключи телефонов, выданные «прежним» сервером.
const keys = { ivan: "old-key-ivan", oleg: "old-key-oleg", anna: "old-key-anna", petr: "old-key-petr" };
const start = cupDate(-2); // кубок идёт третий день
const ids = {};

let db;
let server;
let call;

async function insertPoints(participantId, points) {
  await db.query(
    `insert into track_points (participant_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
     select $1, to_timestamp(u.t), u.lat, u.lon, u.alt, u.speed, u.acc
     from unnest($2::double precision[], $3::double precision[], $4::double precision[], $5::real[], $6::real[], $7::real[])
       as u(t, lat, lon, alt, speed, acc)`,
    [participantId, ...[0, 1, 2, 3, 4, 5].map((index) => points.map((point) => point[index]))],
  );
}

const count = async (table) => (await db.query(`select count(*)::int as count from ${table}`)).rows[0].count;
const exists = async (table) => (await db.query("select to_regclass($1) as found", [table])).rows[0].found !== null;
const columns = async (table) =>
  (await db.query("select column_name from information_schema.columns where table_schema = current_schema() and table_name = $1", [table])).rows.map(
    (row) => row.column_name,
  );
// Как прежний код сервера (до групп) находил кубок участника: по его колонке cup_id.
const oldView = async (participantId) =>
  (
    await db.query(
      `select c.id as cup_id, c.name, c.invite_code, to_char(c.starts_on, 'YYYY-MM-DD') as starts_on, to_char(c.season_from, 'YYYY-MM-DD') as season_from
       from participants p join cups c on c.id = p.cup_id where p.id = $1`,
      [participantId],
    )
  ).rows[0];

before(async () => {
  if (options.skip) return;
  db = await freshDb("groups_migration_test");

  // Схема до профилей: миграции 001–010, как их применил бы прежний сервер.
  await db.query("create table schema_migrations (name text primary key, applied_at timestamptz not null default now())");
  for (const file of readdirSync(folder).filter((name) => name.endsWith(".sql") && name < "011").sort()) {
    await db.query(sqlOf(file));
    await db.query("insert into schema_migrations (name) values ($1)", [file]);
  }

  // Данные прежнего сервера: идущий кубок с призом и своими датами сезона (админ, участник, удалённый участник,
  // точки, сыгранная дуэль) и чужой кубок без дат.
  const cup = await db.query(
    `insert into cups (name, invite_code, starts_on, prize, season_from, season_to, created_at)
     values ('Старый кубок', 'OLDCUP', $1, 'Ужин', '2026-11-15', '2027-04-15', now() - interval '40 days') returning id`,
    [start],
  );
  const other = await db.query("insert into cups (name, invite_code) values ('Чужой кубок', 'OTHER2') returning id");
  ids.cup = cup.rows[0].id;
  ids.other = other.rows[0].id;
  const person = async (cupId, name, key, { admin = false, removed = false } = {}) =>
    (
      await db.query(
        `insert into participants (cup_id, name, device_token_hash, is_admin, removed_at)
         values ($1, $2, $3, $4, case when $5 then now() end) returning id`,
        [cupId, name, hash(key), admin, removed],
      )
    ).rows[0].id;
  ids.ivan = await person(ids.cup, "Иван", keys.ivan, { admin: true });
  ids.oleg = await person(ids.cup, "Олег", keys.oleg);
  ids.anna = await person(ids.cup, "Анна", keys.anna, { removed: true });
  ids.petr = await person(ids.other, "Пётр", keys.petr, { admin: true });
  await insertPoints(ids.ivan, lap(noonOf(start), { peakSpeed: 20 }));
  await insertPoints(ids.oleg, lap(noonOf(start), { peakSpeed: 16, east: 200 }));
  await insertPoints(ids.oleg, lap(noonOf(cupDate(-1)), { peakSpeed: 16, east: 200 }));
  await insertPoints(ids.petr, lap(noonOf(start), { peakSpeed: 14, east: 400 }));
  const duel = await db.query(
    `insert into duels (cup_id, challenger_id, opponent_id, kind, minutes, stake, status, created_at, starts_at, ends_at,
                        winner_id, challenger_value, opponent_value, settled_at)
     values ($1, $2, $3, 'speed', 30, 5, 'finished', to_timestamp($4), to_timestamp($4), to_timestamp($4 + 1800), $2, 20, 16, to_timestamp($4 + 1800))
     returning id`,
    [ids.cup, ids.ivan, ids.oleg, noonOf(start) - 600],
  );
  ids.duel = duel.rows[0].id;
  ids.pointsBefore = await count("track_points");

  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
});

after(async () => {
  server?.close();
  await db?.end();
});

test("миграция 014: кубок стал группой с тем же кодом и остался в ней единственным кубком", options, async () => {
  const groups = await db.query(
    `select g.id, g.name, g.invite_code, to_char(g.season_from, 'YYYY-MM-DD') as season_from, to_char(g.season_to, 'YYYY-MM-DD') as season_to,
            g.created_at = c.created_at as same_age, c.id as cup_id, c.invite_code as cup_code, c.resort,
            to_char(c.starts_on, 'YYYY-MM-DD') as starts_on, c.prize
     from groups g join cups c on c.group_id = g.id order by g.name`,
  );
  assert.deepEqual(
    groups.rows.map(({ id: _id, ...row }) => row),
    [
      {
        name: "Старый кубок",
        invite_code: "OLDCUP",
        season_from: "2026-11-15",
        season_to: "2027-04-15",
        same_age: true,
        cup_id: ids.cup,
        cup_code: "OLDCUP",
        resort: "idre-fjall",
        starts_on: start,
        prize: "Ужин",
      },
      { name: "Чужой кубок", invite_code: "OTHER2", season_from: null, season_to: null, same_age: true, cup_id: ids.other, cup_code: "OTHER2", resort: "idre-fjall", starts_on: null, prize: null },
    ],
  );
  ids.group = groups.rows[0].id;

  // Участники — те же строки с теми же id: теперь в группе, и все (с удалённой Анной) в составе кубка.
  const people = await db.query(
    `select p.id, p.cup_id, p.group_id = c.group_id as in_group,
            exists (select 1 from cup_members m where m.cup_id = p.cup_id and m.participant_id = p.id and m.added_at = p.joined_at) as in_cup
     from participants p join cups c on c.id = p.cup_id order by p.joined_at, p.name`,
  );
  assert.deepEqual(
    people.rows.map((row) => [row.id, row.cup_id, row.in_group, row.in_cup]),
    [ids.ivan, ids.oleg, ids.anna].map((id) => [id, ids.cup, true, true]).concat([[ids.petr, ids.other, true, true]]),
  );
  assert.equal(await count("cup_members"), 4);
  assert.equal(await count("cup_results"), 0);

  // Точки, дуэль и ключи не тронуты: дуэль по-прежнему у своего кубка.
  assert.equal(await count("track_points"), ids.pointsBefore);
  const duel = (await db.query("select cup_id, challenger_id, opponent_id, winner_id, status from duels where id = $1", [ids.duel])).rows[0];
  assert.deepEqual(duel, { cup_id: ids.cup, challenger_id: ids.ivan, opponent_id: ids.oleg, winner_id: ids.ivan, status: "finished" });
  assert.equal(await count("rider_keys"), 4, "никого не просят входить заново");
});

test("старый клиент на базе после 014: прежние ключи, кубок, день, таблица, дуэль, сезон, вход по коду", options, async () => {
  const me = await call("GET", "/v1/me", { token: keys.ivan });
  assert.equal(me.status, 200);
  assert.deepEqual(me.body.me, { id: ids.ivan, name: "Иван", isAdmin: true, avatar: null, kid: false });
  assert.deepEqual(
    { ...me.body.cup, timezone: null },
    { id: ids.cup, name: "Старый кубок", code: "OLDCUP", startsOn: start, days: 6, prize: "Ужин", timezone: null, geofence: true, home: null, seasonFrom: "2026-11-15", seasonTo: "2027-04-15" },
  );
  assert.deepEqual(me.body.participants.map((item) => [item.id, item.name]), [[ids.ivan, "Иван"], [ids.oleg, "Олег"]]);

  // Первый день кубка: точки и дуэль, записанные до миграции.
  const first = await call("GET", `/v1/day?date=${start}`, { token: keys.oleg });
  assert.equal(first.status, 200);
  assert.equal(first.body.dayNumber, 1);
  assert.deepEqual(first.body.rows.map((row) => [row.id, row.runs, row.speedPoints, row.duelWins, row.duelPoints]), [
    [ids.ivan, 1, 10, 1, 5],
    [ids.oleg, 1, 7, 0, -5],
  ]);
  const standings = await call("GET", "/v1/standings", { token: keys.ivan });
  assert.deepEqual(standings.body.dates, [start, cupDate(-1), cupDate(0)]);
  assert.deepEqual(standings.body.rows.map((row) => row.id).sort(), [ids.ivan, ids.oleg].sort());
  assert.equal(standings.body.rows.find((row) => row.id === ids.ivan).joker, 1, "вчерашний пропуск Ивана закрыт джокером");
  const duels = await call("GET", "/v1/duels", { token: keys.oleg });
  assert.equal(duels.status, 200);
  assert.ok(JSON.stringify(duels.body).includes(ids.duel));
  const season = await call("GET", "/v1/season", { token: keys.ivan });
  assert.equal(season.body.from, "2026-11-15");
  assert.deepEqual(season.body.rows.map((row) => row.name).sort(), ["Иван", "Олег"]);

  for (const path of ["/v1/day", "/v1/crowns", "/v1/events", "/v1/games", "/v1/replay", "/v1/ceremony", "/v1/live", "/v1/resorts", "/v1/tracks/last"]) {
    assert.equal((await call("GET", path, { token: keys.ivan })).status, 200, path);
  }
  const tv = await call("GET", "/tv/OLDCUP/state");
  assert.equal(tv.status, 200);
  assert.equal((await call("GET", "/tv/NOCODE/state")).status, 404);

  // Трек, настройки и запись как раньше.
  const sent = await call("POST", "/v1/tracks", { token: keys.ivan, body: { points: lap(Math.floor(Date.now() / 1000) - 1000, { peakSpeed: 21 }) } });
  assert.ok(sent.body.saved > 0);
  const patched = await call("PATCH", "/v1/cup", { token: keys.ivan, body: { prize: "Глинтвейн", home: { lat: 61.89, lon: 12.85 } } });
  assert.equal(patched.status, 200);
  assert.deepEqual([patched.body.cup.id, patched.body.cup.prize, patched.body.cup.code], [ids.cup, "Глинтвейн", "OLDCUP"]);
  assert.equal((await call("PATCH", "/v1/cup", { token: keys.oleg, body: { prize: "Мне" } })).body.error, "admin_only");

  // Удалённая до миграции участница по-прежнему получает bad_token; чужой кубок остался чужим и пробным.
  assert.equal((await call("GET", "/v1/me", { token: keys.anna })).body.error, "bad_token");
  const petr = await call("GET", "/v1/me", { token: keys.petr });
  assert.deepEqual([petr.body.cup.id, petr.body.cup.code, petr.body.cup.startsOn, petr.body.participants.length], [ids.other, "OTHER2", null, 1]);
  assert.equal((await call("GET", "/v1/day", { token: keys.petr })).status, 200);
  assert.equal((await call("GET", `/v1/participants/${ids.ivan}/avatar`, { token: keys.petr })).status, 404);

  // Вход по прежнему коду: новый человек сразу в таблице идущего кубка.
  assert.equal((await call("POST", "/v1/join", { body: { code: "oldcup", name: "олег" } })).body.error, "name_taken");
  const guest = await call("POST", "/v1/join", { body: { code: "oldcup", name: "Гость" } });
  assert.equal(guest.status, 201);
  assert.equal(guest.body.cup.id, ids.cup);
  ids.guest = guest.body.me.id;
  assert.equal((await call("GET", "/v1/standings", { token: guest.body.token })).body.rows.length, 3);
  assert.equal((await call("GET", "/v1/me", { token: keys.ivan })).body.participants.length, 3);

  // Сборка с профилями (fd24b8d): «мои кубки» и выбор активного.
  const profile = await call("GET", "/v1/profile", { token: keys.ivan });
  assert.deepEqual(profile.body.cups.map((item) => [item.cup.id, item.cup.code, item.me.id, item.active]), [[ids.cup, "OLDCUP", ids.ivan, true]]);
  assert.equal(profile.body.activeCup, ids.cup);
  const active = await call("PUT", "/v1/profile/active-cup", { token: keys.ivan, body: { cup: ids.cup } });
  assert.deepEqual([active.status, active.body.activeCup], [200, ids.cup]);

  // Те же ключи открывают и новые запросы групп.
  const groups = await call("GET", "/v1/groups", { token: keys.oleg });
  assert.deepEqual(groups.body.groups.map((group) => [group.id, group.name, group.members, group.me.id, group.cup.id, group.cup.state, group.cup.day]), [
    [ids.group, "Старый кубок", 3, ids.oleg, ids.cup, "running", 3],
  ]);
  const whole = (await call("GET", `/v1/groups/${ids.group}`, { token: keys.oleg })).body.group;
  assert.deepEqual([whole.code, whole.cup.prize, whole.cup.members.length, whole.pastCups.length], ["OLDCUP", "Глинтвейн", 3, 0]);
});

test("миграция 014: повторный запуск ничего не меняет", options, async () => {
  const snapshot = async () => ({
    groups: (await db.query("select id, name, invite_code from groups order by id")).rows,
    cups: (await db.query("select id, group_id, invite_code, resort from cups order by id")).rows,
    people: (await db.query("select id, group_id, cup_id from participants order by id")).rows,
    roster: (await db.query("select cup_id, participant_id, added_at from cup_members order by 1, 2")).rows,
    points: await count("track_points"),
  });
  const before = await snapshot();
  await db.query(sqlOf("014-groups.sql"));
  await migrate(db, () => {});
  assert.deepEqual(await snapshot(), before);
  assert.equal((await call("GET", "/v1/me", { token: keys.ivan })).body.cup.id, ids.cup);
});

test("порядок миграций: 013 (планы) раньше 014 (групп), обе применены", options, async () => {
  const applied = (await db.query("select name from schema_migrations order by applied_at, name")).rows.map((row) => row.name);
  // Более поздние миграции порядок этих четырёх не меняют.
  const chain = ["011-profiles.sql", "012-ride-archive.sql", "013-plans.sql", "014-groups.sql"];
  const upTo014 = (names) => names.filter((name) => name >= "011" && name < "015");
  assert.deepEqual(upTo014(applied), chain);
  assert.deepEqual(upTo014(readdirSync(folder).filter((name) => name.endsWith(".sql")).sort()), chain);
  // У Ивана появляется личный план: он виден только ему и переживёт откат групп ниже.
  await db.query("insert into rider_plans (rider_id, plan) select rider_id, $2 from participants where id = $1", [ids.ivan, plan]);
  assert.deepEqual((await call("GET", "/v1/me", { token: keys.ivan })).body.plan, plan);
  assert.equal((await call("GET", "/v1/me", { token: keys.oleg })).body.plan, null);
});

test("откат 014: участники снова в своём кубке, код и даты у кубка; повторное применение возвращает группы", options, async () => {
  // До отката в группе успели сыграть ещё один кубок: прошлый — рядом с текущим.
  const pastCup = await call("POST", `/v1/groups/${ids.group}/cups`, { token: keys.ivan, body: { name: "Прошлогодний", startsOn: cupDate(-40), days: 2 } });
  assert.equal(pastCup.status, 201);
  assert.equal(await count("cup_results"), 1);
  const pointsBefore = await count("track_points");

  await db.query(rollbackSql);

  for (const table of ["groups", "cup_members", "cup_results"]) assert.equal(await exists(table), false, table);
  assert.equal((await columns("participants")).includes("group_id"), false);
  assert.equal((await columns("cups")).some((column) => column === "group_id" || column === "resort"), false);
  assert.equal((await db.query("select 1 from schema_migrations where name = '014-groups.sql'")).rows.length, 0);
  assert.equal((await db.query("select 1 from schema_migrations where name = '013-plans.sql'")).rows.length, 1, "откат групп не трогает 013");
  assert.deepEqual(await planOf(ids.ivan), plan, "личный план пережил откат групп");
  assert.equal(await count("cups where invite_code is null"), 0);
  // Прежний код сервера видит каждого в его кубке — с кодом и датами сезона на прежнем месте.
  for (const id of [ids.ivan, ids.oleg, ids.anna, ids.guest]) {
    assert.deepEqual(await oldView(id), { cup_id: ids.cup, name: "Старый кубок", invite_code: "OLDCUP", starts_on: start, season_from: "2026-11-15" });
  }
  assert.deepEqual(await oldView(ids.petr), { cup_id: ids.other, name: "Чужой кубок", invite_code: "OTHER2", starts_on: null, season_from: null });
  // Прошлый кубок группы остался строкой без участников и с кодом-заглушкой; точки и дуэль на месте.
  const orphan = (await db.query("select invite_code from cups where id = $1", [pastCup.body.cup.id])).rows[0];
  assert.match(orphan.invite_code, /^X[0-9A-F]{9}$/);
  assert.equal(await count("track_points"), pointsBefore);
  assert.equal((await db.query("select cup_id from duels where id = $1", [ids.duel])).rows[0].cup_id, ids.cup);

  // Миграция применяется снова: те же люди, тот же код, приложение работает.
  await migrate(db, () => {});
  const me = await call("GET", "/v1/me", { token: keys.oleg });
  assert.equal(me.status, 200);
  assert.deepEqual([me.body.cup.id, me.body.cup.code, me.body.me.id, me.body.participants.length], [ids.cup, "OLDCUP", ids.oleg, 3]);
  assert.equal((await call("GET", "/v1/standings", { token: keys.ivan })).body.rows.length, 3);
  assert.equal((await call("GET", "/v1/me", { token: keys.petr })).body.cup.code, "OTHER2");
  const groups = (await call("GET", "/v1/groups", { token: keys.ivan })).body.groups;
  assert.deepEqual(groups.map((group) => [group.name, group.members, group.cup.id]), [["Старый кубок", 3, ids.cup]]);
});

test("откат всей цепочки 017 → 016 → 015 → 014 → 013 → 012 → 011: прежняя схема и прежний вход; затем всё применяется снова", options, async () => {
  assert.deepEqual((await call("GET", "/v1/me", { token: keys.ivan })).body.plan, plan, "план на месте после повторного применения 014");
  const points = await count("track_points");
  // Пересчёт архива, который ещё идёт после приёма точек, должен закончиться до удаления его таблиц.
  await server.app.locals.archive.idle();
  for (const file of ["018-missions.sql", "017-kids.sql", "016-bluff.sql", "015-achievements.sql", "014-groups.sql", "013-plans.sql", "012-ride-archive.sql", "011-profiles.sql"]) await db.query(rollbackOf(file));

  for (const table of ["groups", "cup_members", "cup_results", "rider_plans", "rider_achievements", "ride_days", "riders", "rider_keys"]) {
    assert.equal(await exists(table), false, table);
  }
  assert.deepEqual((await db.query("select name from schema_migrations where name >= '011'")).rows, []);
  // Так входил сервер до профилей: участник по ключу телефона, в своём кубке с кодом.
  const old = await db.query("select id from participants where device_token_hash = $1 and removed_at is null", [hash(keys.ivan)]);
  assert.equal(old.rows[0]?.id, ids.ivan);
  assert.deepEqual(await oldView(ids.ivan), { cup_id: ids.cup, name: "Старый кубок", invite_code: "OLDCUP", starts_on: start, season_from: "2026-11-15" });
  assert.equal(await count("track_points"), points);

  await migrate(db, () => {});
  const me = await call("GET", "/v1/me", { token: keys.ivan });
  assert.equal(me.status, 200);
  assert.deepEqual([me.body.cup.id, me.body.cup.code, me.body.me.id, me.body.plan], [ids.cup, "OLDCUP", ids.ivan, null]);
  assert.equal((await call("GET", "/v1/groups", { token: keys.ivan })).body.groups.length, 1);
  assert.equal(await count("track_points"), points);
});

// Миграция 011 на живых данных: схема как до профилей (001–010), в ней кубок, участники и точки,
// затем 011 — и нынешнее приложение продолжает работать прежними ключами.
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { migrate } from "../src/migrate.js";
import { freshDb, lap, options, startServer, tinyPng } from "./support.js";

const folder = new URL("../db/migrations/", import.meta.url);
const sqlOf = (file) => readFileSync(new URL(file, folder), "utf8");
const rollbackSql = readFileSync(new URL("../db/rollback/011-profiles.sql", import.meta.url), "utf8");
// Более поздние миграции ссылаются на riders и откатываются первыми, от новой к старой.
const laterRollbackSql = ["018-missions.sql", "017-kids.sql", "015-achievements.sql", "013-plans.sql", "012-ride-archive.sql"]
  .map((file) => readFileSync(new URL(`../db/rollback/${file}`, import.meta.url), "utf8"))
  .join("\n");
const hash = (token) => createHash("sha256").update(token).digest("hex");

// Ключи телефонов, выданные «прежним» сервером.
const keys = { ivan: "old-key-ivan", oleg: "old-key-oleg", anna: "old-key-anna", stranger: "old-key-stranger" };
const OLD_RESTORE_CODE = "ABCDEFGH";
const start = Math.floor(Date.now() / 1000) - 1000;
const ivanTrack = lap(start, { peakSpeed: 20 });
const olegTrack = lap(start, { peakSpeed: 16, east: 200 });

let db;
let server;
let call;
const ids = {};

async function insertPoints(participantId, points) {
  await db.query(
    `insert into track_points (participant_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
     select $1, to_timestamp(u.t), u.lat, u.lon, u.alt, u.speed, u.acc
     from unnest($2::double precision[], $3::double precision[], $4::double precision[], $5::real[], $6::real[], $7::real[])
       as u(t, lat, lon, alt, speed, acc)`,
    [participantId, ...[0, 1, 2, 3, 4, 5].map((index) => points.map((point) => point[index]))],
  );
}

// Так входил прежний сервер (до профилей).
const oldAuth = (key) => db.query("select id from participants where device_token_hash = $1 and removed_at is null", [hash(key)]);
const count = async (table) => (await db.query(`select count(*)::int as count from ${table}`)).rows[0].count;
const primaryKey = async () =>
  (
    await db.query(
      `select array_agg(a.attname::text order by k.position) as columns
       from pg_constraint c, unnest(c.conkey) with ordinality as k(attnum, position), pg_attribute a
       where c.conrelid = 'track_points'::regclass and c.contype = 'p' and a.attrelid = c.conrelid and a.attnum = k.attnum`,
    )
  ).rows[0].columns;

before(async () => {
  if (options.skip) return;
  db = await freshDb("migration_test");

  // Схема до профилей: миграции 001–010, как их применил бы прежний сервер.
  await db.query("create table schema_migrations (name text primary key, applied_at timestamptz not null default now())");
  for (const file of readdirSync(folder).filter((name) => name.endsWith(".sql") && name < "011").sort()) {
    await db.query(sqlOf(file));
    await db.query("insert into schema_migrations (name) values ($1)", [file]);
  }

  // Данные прежнего сервера: кубок с админом, участником и удалённым участником, и чужой кубок.
  const today = new Date().toISOString().slice(0, 10);
  const cup = await db.query("insert into cups (name, invite_code, starts_on) values ('Старый кубок', 'OLDCUP', $1) returning id", [today]);
  const other = await db.query("insert into cups (name, invite_code) values ('Чужой кубок', 'OTHER2') returning id");
  ids.cup = cup.rows[0].id;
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
  ids.stranger = await person(other.rows[0].id, "Иван", keys.stranger, { admin: true });
  await db.query("update participants set avatar = $2, avatar_version = 3 where id = $1", [ids.ivan, tinyPng]);
  await db.query("update participants set restore_code_hash = $2, restore_expires = now() + interval '1 hour' where id = $1", [
    ids.oleg,
    hash(OLD_RESTORE_CODE),
  ]);
  await insertPoints(ids.ivan, ivanTrack);
  await insertPoints(ids.oleg, olegTrack);
  await insertPoints(ids.anna, olegTrack.slice(0, 50));
  // Те же секунды у другого человека в чужом кубке: после миграции это не должно считаться повтором.
  await insertPoints(ids.stranger, ivanTrack.slice(0, 80));
  ids.pointsBefore = await count("track_points");

  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
});

after(async () => {
  server?.close();
  await db?.end();
});

test("миграция 011: у каждого участника профиль, ключ, аватар и код возврата; точки на месте", options, async () => {
  const people = await db.query(
    `select p.id, p.name, p.device_token_hash, r.id as rider_id, r.name as rider_name, r.avatar, r.avatar_version, r.restore_code_hash,
            r.deleted_at, k.key_hash, k.active_participant_id, k.revoked_at
     from participants p join riders r on r.id = p.rider_id left join rider_keys k on k.rider_id = r.id
     order by p.joined_at, p.name`,
  );
  assert.equal(people.rows.length, 4, "у каждого участника один профиль и один ключ");
  assert.equal(new Set(people.rows.map((row) => row.rider_id)).size, 4, "профили разные, даже у тёзок в разных кубках");
  for (const row of people.rows) {
    assert.equal(row.rider_name, row.name);
    assert.equal(row.key_hash, row.device_token_hash, "ключ перенесён как есть");
    assert.equal(row.active_participant_id, row.id);
    // Ключ участника, удалённого из кубка ещё до миграции, не работал и переносится отключённым.
    assert.equal(row.revoked_at === null, row.id !== ids.anna);
    assert.equal(row.deleted_at, null);
  }
  const ivan = people.rows.find((row) => row.id === ids.ivan);
  assert.deepEqual(ivan.avatar, tinyPng);
  assert.equal(ivan.avatar_version, 3, "номер версии аватара сохранён");
  assert.equal(people.rows.find((row) => row.id === ids.oleg).restore_code_hash, hash(OLD_RESTORE_CODE));

  assert.equal(await count("track_points"), ids.pointsBefore, "ни одна точка не потерялась");
  const stray = await db.query(
    "select count(*)::int as count from track_points t join participants p on p.id = t.participant_id where t.rider_id <> p.rider_id",
  );
  assert.equal(stray.rows[0].count, 0, "каждая точка у профиля своего участника");
  assert.deepEqual(await primaryKey(), ["rider_id", "ts"]);
});

test("старый клиент: прежние ключи работают после миграции — кубок, день, трек, аватар, возврат", options, async () => {
  const me = await call("GET", "/v1/me", { token: keys.ivan });
  assert.equal(me.status, 200);
  assert.equal(me.body.me.id, ids.ivan, "участник тот же, что до миграции");
  assert.equal(me.body.me.isAdmin, true);
  assert.equal(me.body.me.avatar, 3);
  assert.equal(me.body.cup.code, "OLDCUP");
  assert.deepEqual(me.body.participants.map((item) => item.name), ["Иван", "Олег"]);

  const picture = await fetch(`${server.base}/v1/participants/${ids.ivan}/avatar?v=3`, { headers: { authorization: `Bearer ${keys.oleg}` } });
  assert.equal(picture.status, 200);
  assert.deepEqual(Buffer.from(await picture.arrayBuffer()), tinyPng);

  // День считается по точкам, записанным до миграции.
  const day = await call("GET", "/v1/day", { token: keys.oleg });
  assert.equal(day.status, 200);
  assert.equal(day.body.dayNumber, 1);
  assert.deepEqual(day.body.rows.map((row) => [row.name, row.runs, row.speedPoints]), [["Иван", 1, 10], ["Олег", 1, 7]]);

  // Телефон знает, докуда сервер принял трек, а повтор старых точек ничего не дублирует.
  const last = await call("GET", "/v1/tracks/last", { token: keys.oleg });
  assert.ok(Math.abs(last.body.last - olegTrack.at(-1)[0]) < 0.01);
  const resent = await call("POST", "/v1/tracks", { token: keys.oleg, body: { points: olegTrack.slice(-100) } });
  assert.equal(resent.body.saved, 0);
  const more = lap(olegTrack.at(-1)[0] + 5, { peakSpeed: 22, east: 200 });
  const sent = await call("POST", "/v1/tracks", { token: keys.oleg, body: { points: more } });
  assert.equal(sent.body.saved, more.length);
  const after = await call("GET", "/v1/day", { token: keys.ivan });
  assert.deepEqual(after.body.rows.map((row) => [row.name, row.runs, row.speedPoints]), [["Олег", 2, 10], ["Иван", 1, 7]]);

  for (const path of ["/v1/standings", "/v1/crowns", "/v1/season", "/v1/duels", "/v1/events", "/v1/games", "/v1/replay", "/v1/ceremony", "/v1/resorts"]) {
    assert.equal((await call("GET", path, { token: keys.ivan })).status, 200, path);
  }
  const live = await call("GET", "/v1/live", { token: keys.ivan });
  assert.deepEqual(live.body.positions.map((position) => position.name).sort(), ["Иван", "Олег"]);

  // Удалённый до миграции участник по-прежнему получает bad_token: по нему приложение выходит из кубка.
  const removed = await call("GET", "/v1/me", { token: keys.anna });
  assert.equal(removed.status, 401);
  assert.equal(removed.body.error, "bad_token");
  // Чужой кубок остался чужим.
  assert.equal((await call("GET", "/v1/me", { token: keys.stranger })).body.cup.code, "OTHER2");

  // Вход по коду: новый участник, имя и предел проверяются как раньше.
  assert.equal((await call("POST", "/v1/join", { body: { code: "oldcup", name: "олег" } })).body.error, "name_taken");
  const guest = await call("POST", "/v1/join", { body: { code: "oldcup", name: "Гость" } });
  assert.equal(guest.status, 201);
  // Ключ вошедшего после миграции лежит и в старой колонке: прежний код сервера узнал бы его и до скрипта отката.
  assert.equal((await oldAuth(guest.body.token)).rows[0]?.id, guest.body.me.id);
  assert.equal((await call("GET", "/v1/me", { token: guest.body.token })).body.participants.length, 3);
  assert.equal((await call("DELETE", `/v1/participants/${guest.body.me.id}`, { token: keys.ivan })).status, 200);
  assert.equal((await call("GET", "/v1/me", { token: guest.body.token })).body.error, "bad_token");

  // Код возврата, выданный до миграции, работает; админ выдаёт новый как раньше.
  const back = await call("POST", "/v1/restore", { body: { code: OLD_RESTORE_CODE } });
  assert.equal(back.status, 200);
  assert.equal(back.body.me.id, ids.oleg);
  assert.equal((await call("GET", "/v1/me", { token: keys.oleg })).status, 401, "старый телефон отключён");
  assert.equal((await oldAuth(keys.oleg)).rows.length, 0, "и в старой колонке отключённого ключа нет");
  assert.equal((await oldAuth(back.body.token)).rows[0]?.id, ids.oleg);
  keys.oleg = back.body.token;
  const issued = await call("POST", `/v1/participants/${ids.oleg}/restore`, { token: keys.ivan });
  assert.match(issued.body.code, /^[A-Z2-9]{8}$/);
  const again = await call("POST", "/v1/restore", { body: { code: issued.body.code } });
  assert.equal(again.body.me.id, ids.oleg);
  keys.oleg = again.body.token;
  assert.equal((await call("GET", "/v1/day", { token: keys.oleg })).body.rows[0].name, "Олег", "очки и трек остались у человека");

  // Тот же ключ открывает и новые запросы профиля.
  const profile = await call("GET", "/v1/profile", { token: keys.ivan });
  assert.equal(profile.body.profile.name, "Иван");
  assert.deepEqual(profile.body.cups.map((item) => [item.cup.code, item.me.id, item.active]), [["OLDCUP", ids.ivan, true]]);
});

test("миграция 011: повторный запуск ничего не меняет", options, async () => {
  const snapshot = async () => ({
    riders: await count("riders"),
    keys: await count("rider_keys"),
    points: await count("track_points"),
    people: (await db.query("select id, rider_id from participants order by id")).rows,
    live: (await db.query("select key_hash from rider_keys where revoked_at is null order by key_hash")).rows,
  });
  const before = await snapshot();
  await db.query(sqlOf("011-profiles.sql"));
  await db.query(sqlOf("011-profiles.sql"));
  assert.deepEqual(await snapshot(), before);
  assert.deepEqual(await primaryKey(), ["rider_id", "ts"]);
  assert.equal((await call("GET", "/v1/me", { token: keys.ivan })).status, 200);
  assert.equal((await call("GET", "/v1/me", { token: "old-key-oleg" })).status, 401, "отключённый ключ не ожил");
});

test("откат 011: прежняя схема, прежний вход по participants, затем 011 применяется снова", options, async () => {
  const points = await count("track_points");
  // Пересчёт архива, который ещё идёт после приёма точек, должен закончиться до удаления его таблиц.
  await server.app.locals.archive.idle();
  await db.query(laterRollbackSql);
  await db.query(rollbackSql);

  assert.equal((await oldAuth(keys.ivan)).rows[0]?.id, ids.ivan);
  assert.equal((await oldAuth(keys.oleg)).rows[0]?.id, ids.oleg, "ключ, выданный уже после миграции, вернулся участнику");
  assert.equal((await oldAuth("old-key-oleg")).rows.length, 0);
  const ivan = await db.query("select avatar, avatar_version from participants where id = $1", [ids.ivan]);
  assert.deepEqual(ivan.rows[0].avatar, tinyPng);
  assert.equal(ivan.rows[0].avatar_version, 3);
  assert.deepEqual(await primaryKey(), ["participant_id", "ts"]);
  assert.equal(await count("track_points"), points);
  const tables = await db.query("select table_name from information_schema.tables where table_schema = current_schema() order by 1");
  assert.ok(!tables.rows.some((row) => row.table_name.startsWith("rider")), "таблиц профиля нет");
  // Так прежний сервер принимал точки.
  await db.query("insert into track_points (participant_id, ts, lat, lon) values ($1, now(), 61.9, 12.8) on conflict do nothing", [ids.ivan]);

  await migrate(db, () => {});
  assert.deepEqual(await primaryKey(), ["rider_id", "ts"]);
  assert.equal(await count("track_points"), points + 1);
  const stubs = await db.query("select count(*)::int as count from rider_keys where key_hash like 'rollback-%'");
  assert.equal(stubs.rows[0].count, 0, "заглушки отката не стали ключами");
  const me = await call("GET", "/v1/me", { token: keys.ivan });
  assert.equal(me.status, 200);
  assert.equal(me.body.me.id, ids.ivan);
  assert.equal(me.body.me.avatar, 3);
  assert.equal((await call("GET", "/v1/me", { token: keys.oleg })).body.me.id, ids.oleg);
});

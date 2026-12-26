// Детский профиль и группа до 16 человек (docs/spec-additions-kids-2026-12.md; API.md, «Детские профили»).
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { evaluate, achievementCatalog, loadAchievementRules } from "../src/achievements.js";
import { migrate } from "../src/migrate.js";
import { dayMoments } from "../src/moments.js";
import { scoreDay } from "../src/scoring.js";
import { loadResorts } from "../src/season.js";
import { antiprizes } from "../src/social.js";
import { cupDate, freshDb, lap, noonOf, options, startServer, tinyPng, trailRide } from "./support.js";

const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8"));
const TRAIL = 1; // любая зачётная трасса: важны только времена на ней

let db;
let server;
let call;

before(async () => {
  if (options.skip) return;
  db = await freshDb("kids_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
});

after(async () => {
  server?.close();
  await db?.end();
});

const get = (who, path) => call("GET", path, { token: who.token });
const send = (who, points) => call("POST", "/v1/tracks", { token: who.token, body: { points } });

async function profile(name) {
  const made = await call("POST", "/v1/profile", { body: { name } });
  assert.equal(made.status, 201);
  return { token: made.body.token, rider: made.body.profile.id, name };
}

async function newGroup(who, name) {
  const made = await call("POST", "/v1/groups", { token: who.token, body: { name } });
  assert.equal(made.status, 201);
  who.id = made.body.group.me.id;
  return made.body.group;
}

async function join(who, group) {
  const joined = await call("POST", "/v1/groups/join", { token: who.token, body: { code: group.code } });
  assert.equal(joined.status, 201);
  who.id = joined.body.group.me.id;
}

/** Взрослый создаёт ребёнка, ребёнок входит на своём телефоне по коду. */
async function newKid(adult, name) {
  const made = await call("POST", "/v1/profile/kids", { token: adult.token, body: { name, consent: true } });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const entered = await call("POST", "/v1/profile/restore", { body: { code: made.body.code, device: "Телефон ребёнка" } });
  assert.equal(entered.status, 200);
  return { token: entered.body.token, rider: made.body.kid.id, name, id: made.body.kid.groups[0]?.member, entered: entered.body, made: made.body };
}

async function denied(promise, code = "kid_profile", status = 403) {
  const answer = await promise;
  assert.deepEqual([answer.status, answer.body.error], [status, code], JSON.stringify(answer.body));
  return answer.body;
}

test("вход ребёнка по коду: профиль создаёт взрослый, Apple ID не нужен, ребёнок сразу в группе и в кубке", options, async () => {
  const ivan = await profile("Иван");
  const group = await newGroup(ivan, "Семья");
  const cup = await call("POST", `/v1/groups/${group.id}/cups`, { token: ivan.token, body: { name: "Неделя", startsOn: cupDate(0) } });
  assert.equal(cup.status, 201);

  await denied(call("POST", "/v1/profile/kids", { token: ivan.token, body: { name: "Анна" } }), "consent_required", 400);
  await denied(call("POST", "/v1/profile/kids", { token: ivan.token, body: { name: "Иван", consent: true } }), "name_taken", 409);
  assert.deepEqual((await get(ivan, "/v1/profile/kids")).body, { kids: [], max: 6 }, "отказ профиля не оставляет");

  const anna = await newKid(ivan, "Анна");
  assert.match(anna.made.code, /^[A-HJ-NP-Z2-9]{8}$/);
  assert.equal(anna.made.hours, 24);
  assert.equal(anna.made.kid.kid, true);
  assert.ok(anna.made.kid.consentAt > 1_700_000_000);
  assert.ok(anna.made.kid.codeExpiresAt > Date.now() / 1000 + 23 * 3600);
  assert.deepEqual(anna.made.kid.groups.map((item) => [item.id, item.name, item.as]), [[group.id, "Семья", "Анна"]]);

  assert.equal(anna.entered.profile.kid, true);
  assert.equal(anna.entered.profile.name, "Анна");
  assert.equal(anna.entered.activeCup, cup.body.cup.id);
  assert.equal((await get(ivan, "/v1/profile")).body.profile.kid, false);
  const mine = (await get(anna, `/v1/groups/${group.id}`)).body.group;
  assert.deepEqual(mine.members.map((item) => [item.name, item.kid]), [["Иван", false], ["Анна", true]]);
  assert.deepEqual(mine.cup.members, [ivan.id, anna.id], "ребёнок в составе кубка, как и взрослый");

  // Код одноразовый; новый гасит прежний, телефон ребёнка при этом работает.
  await denied(call("POST", "/v1/profile/restore", { body: { code: anna.made.code } }), "no_restore", 404);
  const first = (await call("POST", `/v1/profile/kids/${anna.rider}/code`, { token: ivan.token })).body.code;
  const second = (await call("POST", `/v1/profile/kids/${anna.rider}/code`, { token: ivan.token })).body.code;
  await denied(call("POST", "/v1/profile/restore", { body: { code: first } }), "no_restore", 404);
  assert.equal((await get(anna, "/v1/profile")).status, 200);
  await db.query("update riders set restore_expires = now() - interval '1 minute' where id = $1", [anna.rider]);
  await denied(call("POST", "/v1/profile/restore", { body: { code: second } }), "no_restore", 404);
  assert.equal((await get(ivan, "/v1/profile/kids")).body.kids[0].codeExpiresAt, null);
});

test("взрослый управляет профилем: телефоны, имя, аватар; чужой взрослый и ребёнок не могут", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const group = await newGroup(ivan, "Телефоны");
  await join(oleg, group);
  const anna = await newKid(ivan, "Анна");

  const [kid] = (await get(ivan, "/v1/profile/kids")).body.kids;
  assert.deepEqual(kid.devices.map((device) => device.name), ["Телефон ребёнка"]);
  for (const [method, path] of [
    ["POST", `/v1/profile/kids/${anna.rider}/code`],
    ["PATCH", `/v1/profile/kids/${anna.rider}`],
    ["DELETE", `/v1/profile/kids/${anna.rider}`],
    ["DELETE", `/v1/profile/kids/${anna.rider}/devices/${kid.devices[0].id}`],
    ["GET", `/v1/profile/kids/${anna.rider}/avatar`],
  ]) {
    await denied(call(method, path, { token: oleg.token, body: method === "PATCH" ? { name: "Чужая" } : undefined }), "no_kid", 404);
    await denied(call(method, path, { token: anna.token, body: method === "PATCH" ? { name: "Сама" } : undefined }));
  }

  const renamed = await call("PATCH", `/v1/profile/kids/${anna.rider}`, { token: ivan.token, body: { name: "Аня" } });
  assert.equal(renamed.body.kid.name, "Аня");
  assert.equal((await get(ivan, `/v1/groups/${group.id}`)).body.group.members.at(-1).name, "Аня", "имя в группе меняется следом");
  const image = await fetch(`${server.base}/v1/profile/kids/${anna.rider}/avatar`, { method: "PUT", headers: { "content-type": "image/png", authorization: `Bearer ${ivan.token}` }, body: tinyPng });
  assert.equal(image.status, 200);
  assert.ok((await get(ivan, "/v1/profile/kids")).body.kids[0].avatar > 0);

  const off = await call("DELETE", `/v1/profile/kids/${anna.rider}/devices/${kid.devices[0].id}`, { token: ivan.token });
  assert.deepEqual(off.body.kid.devices, []);
  assert.equal((await get(anna, "/v1/profile")).status, 401, "телефон ребёнка отключён");
});

test("с телефона ребёнка нельзя выдать код, привязать Apple ID, сменить имя, войти в другую группу и стать админом", options, async () => {
  const ivan = await profile("Иван");
  const group = await newGroup(ivan, "Права");
  const other = await newGroup(await profile("Олег"), "Чужая");
  const anna = await newKid(ivan, "Анна");
  const as = (method, path, body) => denied(call(method, path, { token: anna.token, body }));

  await as("POST", "/v1/profile/restore-code");
  await as("POST", `/v1/participants/${anna.id}/restore`);
  await as("POST", "/v1/auth/apple", { identityToken: "x", nonce: "x" });
  await as("PATCH", "/v1/profile", { name: "Другая" });
  await as("PATCH", `/v1/participants/${anna.id}`, { name: "Другая" });
  await as("PATCH", `/v1/groups/${group.id}/members/${anna.id}`, { name: "Другая" });
  await as("DELETE", "/v1/me/avatar");
  await as("DELETE", "/v1/profile");
  await as("POST", "/v1/groups", { name: "Своя" });
  await as("POST", "/v1/groups/join", { code: other.code });
  await as("POST", "/v1/profile/cups/join", { code: other.code });
  await as("POST", "/v1/profile/cups", { cupName: "Свой" });
  await as("POST", `/v1/groups/${group.id}/leave`);
  await as("POST", "/v1/profile/kids", { name: "Ребёнок", consent: true });
  await as("GET", "/v1/profile/kids");

  await denied(call("POST", `/v1/groups/${group.id}/members/${anna.id}/admin`, { token: ivan.token }));
  await denied(call("POST", `/v1/participants/${anna.id}/admin`, { token: ivan.token }));

  // Админ, который не создавал профиль, код ребёнка не получает; взрослый получает и прежним запросом.
  const maria = await profile("Мария");
  await join(maria, group);
  await call("POST", `/v1/groups/${group.id}/members/${maria.id}/admin`, { token: ivan.token });
  await denied(call("POST", `/v1/participants/${anna.id}/restore`, { token: maria.token }));
  const code = await call("POST", `/v1/participants/${anna.id}/restore`, { token: ivan.token });
  assert.equal(code.status, 200);
  assert.equal((await call("POST", "/v1/profile/restore", { body: { code: code.body.code } })).status, 200);
});

test("ребёнок в группе, только пока в ней взрослый; взрослый без детей не удаляется; удаление стирает данные", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const group = await newGroup(oleg, "Общая");
  await join(ivan, group);
  const second = await newGroup(ivan, "Своя");
  const anna = await newKid(ivan, "Анна"); // выбрана «Своя»
  const count = async (id, who) => (await get(who, `/v1/groups/${id}`)).body.group.members.length;
  assert.equal(await count(group.id, oleg), 2);

  const added = await call("PUT", `/v1/profile/kids/${anna.rider}/groups/${group.id}`, { token: ivan.token });
  assert.deepEqual(added.body.kid.groups.map((item) => item.name), ["Своя", "Общая"]);
  assert.equal((await call("PUT", `/v1/profile/kids/${anna.rider}/groups/${group.id}`, { token: ivan.token })).status, 200, "повтор безвреден");
  const foreign = await newGroup(await profile("Пётр"), "Чужая");
  await denied(call("PUT", `/v1/profile/kids/${anna.rider}/groups/${foreign.id}`, { token: ivan.token }), "no_group", 404);
  const removed = await call("DELETE", `/v1/profile/kids/${anna.rider}/groups/${group.id}`, { token: ivan.token });
  assert.deepEqual(removed.body.kid.groups.map((item) => item.name), ["Своя"]);

  // Взрослый вышел — ребёнок вышел вместе с ним. То же, когда взрослого убирает админ.
  await call("PUT", `/v1/profile/kids/${anna.rider}/groups/${group.id}`, { token: ivan.token });
  assert.equal(await count(group.id, oleg), 3);
  assert.equal((await call("POST", `/v1/groups/${group.id}/leave`, { token: ivan.token })).status, 200);
  assert.equal(await count(group.id, oleg), 1);
  await join(ivan, group);
  await call("PUT", `/v1/profile/kids/${anna.rider}/groups/${group.id}`, { token: ivan.token });
  assert.equal((await call("DELETE", `/v1/groups/${group.id}/members/${ivan.id}`, { token: oleg.token })).status, 200);
  assert.equal(await count(group.id, oleg), 1);

  // В своей группе остались только взрослый и его ребёнок: выход удаляет группу.
  assert.equal((await call("POST", `/v1/groups/${second.id}/leave`, { token: ivan.token })).status, 200);
  assert.equal((await db.query("select 1 from groups where id = $1", [second.id])).rows.length, 0);
  assert.deepEqual((await get(anna, "/v1/groups")).body.groups, []);
  assert.equal((await get(anna, "/v1/profile")).status, 200, "профиль и вход остаются");

  await send(anna, lap(Math.floor(Date.now() / 1000) - 1000, { peakSpeed: 9 }));
  await denied(call("DELETE", "/v1/profile", { token: ivan.token }), "kids_first", 409);
  assert.equal((await call("DELETE", `/v1/profile/kids/${anna.rider}`, { token: ivan.token })).status, 200);
  assert.equal((await get(anna, "/v1/profile")).status, 401);
  assert.equal((await db.query("select 1 from track_points where rider_id = $1", [anna.rider])).rows.length, 0);
  const left = (await db.query("select name, avatar, guardian_id, guardian_consent_at from riders where id = $1", [anna.rider])).rows[0];
  assert.deepEqual(left, { name: "Удалён", avatar: null, guardian_id: null, guardian_consent_at: null });
  assert.equal((await call("DELETE", "/v1/profile", { token: ivan.token })).status, 200);
});

test("детских профилей не больше шести; без группы профиль тоже создаётся", options, async () => {
  const ivan = await profile("Иван");
  for (let index = 1; index <= 6; index += 1) {
    const made = await call("POST", "/v1/profile/kids", { token: ivan.token, body: { name: `Ребёнок ${index}`, consent: true } });
    assert.equal(made.status, 201);
    assert.deepEqual(made.body.kid.groups, []);
  }
  await denied(call("POST", "/v1/profile/kids", { token: ivan.token, body: { name: "Седьмой", consent: true } }), "too_many_kids", 409);
});

test("скорость не считается: очки, места, короны, автогонки, «быстрее всех», сезон; перепад и паровоз — как у всех", options, async () => {
  const date = cupDate(-1);
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const group = await newGroup(ivan, "Скорость");
  await join(oleg, group);
  const cup = (await call("POST", `/v1/groups/${group.id}/cups`, { token: ivan.token, body: { name: "Скорость", startsOn: date, days: 3 } })).body.cup;
  const anna = await newKid(ivan, "Анна");

  // Ребёнок быстрее обоих взрослых: и по скорости, и на трассе, старт вместе со всеми.
  const noon = noonOf(date);
  await send(ivan, [...lap(noon, { peakSpeed: 18 }), ...trailRide(TRAIL, noon + 3600, 12)]);
  await send(oleg, [...lap(noon, { peakSpeed: 15, east: 100 }), ...trailRide(TRAIL, noon + 3600, 10)]);
  await send(anna, [...lap(noon, { peakSpeed: 25, east: 200 }), ...lap(noon + 1200, { peakSpeed: 25, east: 200 }), ...trailRide(TRAIL, noon + 3600, 16)]);

  const day = (await get(ivan, `/v1/day?date=${date}`)).body;
  const row = (who) => day.rows.find((item) => item.id === who.id);
  assert.deepEqual([row(ivan), row(oleg), row(anna)].map((item) => [item.kid, item.speedPlace, item.speedPoints]), [[false, 1, 10], [false, 2, 7], [true, null, 0]]);
  assert.equal(row(anna).topSpeed, 0, "скорость ребёнка другим не видна");
  assert.ok(row(anna).vertical > row(ivan).vertical && row(anna).runs > row(ivan).runs);
  assert.deepEqual([row(anna).volumePlace, row(anna).volumePoints], [1, 10], "объём — как у всех");
  assert.deepEqual([row(anna).crowns, row(anna).crownPoints, row(anna).raceWins, row(anna).racePoints], [0, 0, 0, 0]);
  assert.deepEqual([row(ivan).crowns, row(ivan).raceWins], [1, 1], "корона и автогонка — между взрослыми");
  assert.equal(row(anna).trains, 1, "в паровозе ребёнок на равных");
  assert.equal(row(ivan).trains, 1, "и помогает собрать его остальным");

  const crowns = (await get(anna, "/v1/crowns")).body.trails.find((item) => item.number === TRAIL);
  assert.deepEqual([crowns.holder.id, crowns.mine], [ivan.id, null]);
  const ceremony = (await get(ivan, `/v1/ceremony?date=${date}`)).body;
  assert.equal(ceremony.fastest.id, ivan.id);
  assert.equal(ceremony.vertical.id, anna.id);
  assert.ok(ceremony.crowns.every((crown) => crown.holder !== "Анна"));
  assert.ok(ceremony.antiprizes.every((prize) => prize.kind !== "slow" || prize.id !== anna.id));

  const season = (await get(anna, `/v1/groups/${group.id}`)).body.group.season;
  const mine = season.rows.find((item) => item.id === anna.id);
  assert.deepEqual([mine.kid, mine.crowns, mine.topSpeed, mine.history[0].topSpeed], [true, 0, 0, 0]);
  assert.ok(mine.points > 0 && mine.vertical > 0);
  assert.ok(season.crowns.every((crown) => crown.holder.id !== anna.id && crown.mine === null));

  // Викторина: о скорости и коронах спрашивают только про взрослых.
  const now = Math.floor(Date.now() / 1000) - 1500;
  await send(ivan, [...lap(now, { peakSpeed: 18 }), ...trailRide(TRAIL, now + 700, 14)]);
  await send(oleg, [...lap(now, { peakSpeed: 15, east: 100 }), ...trailRide(TRAIL, now + 700, 10)]);
  await send(anna, [...lap(now, { peakSpeed: 25, east: 200 }), ...trailRide(TRAIL, now + 700, 18)]);
  let asked = 0;
  for (let attempt = 0; attempt < 6; attempt += 1) {
    const quiz = await call("POST", "/v1/games", { token: ivan.token, body: { kind: "quiz" } });
    assert.equal(quiz.status, 201);
    const stored = (await db.query("select questions from games where id = $1", [quiz.body.game.id])).rows[0].questions;
    for (const question of stored.filter((item) => /быстрее|скорость сегодня|корону/.test(item.text))) {
      asked += 1;
      assert.ok(!question.text.includes("Анна") && !question.options.includes("Анна"), question.text);
    }
    await db.query("update games set status = 'finished', results = '[]' where id = $1", [quiz.body.game.id]);
  }

  assert.ok(asked > 0, "вопросы о скорости были");

  // Итог кубка: та же картина сохраняется.
  await db.query("update cups set days = 1 where id = $1", [cup.id]);
  await server.app.locals.groups.saveResults(cup.id);
  const saved = (await get(anna, `/v1/groups/${group.id}/cups/${cup.id}`)).body.results;
  assert.equal(saved.awards.topSpeed.id, ivan.id);
  assert.equal(saved.awards.vertical.id, anna.id);
  assert.equal(saved.rows.find((item) => item.id === anna.id).topSpeed, 0);
  assert.equal(saved.crowns.find((item) => item.number === TRAIL).holder.id, ivan.id);
  assert.equal(saved.crowns.find((item) => item.number === TRAIL).mine, null);
});

test("дуэли: на скорость и время ребёнка не вызвать, и сам он вызвать не может; «Выносливость» открыта", options, async () => {
  const ivan = await profile("Иван");
  const group = await newGroup(ivan, "Дуэли");
  const anna = await newKid(ivan, "Анна");
  const duel = (from, to, body) => call("POST", "/v1/duels", { token: from.token, body: { opponent: to.id, ...body } });
  const race = { kind: "race", minutes: rules.duel.minutes.race[0], trail: TRAIL };
  const speed = { kind: "speed", minutes: rules.duel.minutes.speed[0] };
  for (const body of [race, speed]) {
    assert.match((await denied(duel(ivan, anna, body))).message, /Выносливость/);
    assert.match((await denied(duel(anna, ivan, body))).message, /Выносливость/);
  }
  const made = await duel(ivan, anna, { kind: "endurance", minutes: rules.duel.minutes.endurance[0] });
  assert.equal(made.status, 201);
  assert.equal((await call("POST", `/v1/duels/${made.body.duel.id}/accept`, { token: anna.token })).status, 200);
  assert.ok(group);
});

test("события дня: в «Быстрее себя» и «Охоте» детей нет, охотятся на лучшего из взрослых; «Двойной счёт» — для всех", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const group = await newGroup(ivan, "События");
  await join(oleg, group);
  await call("POST", `/v1/groups/${group.id}/cups`, { token: ivan.token, body: { name: "События", startsOn: cupDate(0) } });
  const anna = await newKid(ivan, "Анна");
  const start = Math.floor(Date.now() / 1000) - 3000;
  const event = (kind) => call("POST", "/v1/events", { token: ivan.token, body: { kind } });
  const stop = (id) => db.query("update events set status = 'skipped' where id = $1", [id]);

  // Катался только ребёнок: «Быстрее себя» и «Охота» невозможны.
  await send(anna, lap(start, { peakSpeed: 20 }));
  await denied(event("best"), "event_impossible", 409);
  await denied(event("hunt"), "event_impossible", 409);

  await send(anna, lap(start + 600, { peakSpeed: 20 }));
  await send(ivan, lap(start, { peakSpeed: 15, east: 100 }));
  const standings = (await get(ivan, "/v1/standings")).body.rows;
  assert.ok(standings.find((item) => item.id === anna.id).points > 0);

  const hunt = (await event("hunt")).body.event;
  assert.equal(hunt.leader, ivan.id);
  assert.deepEqual(hunt.entries.map((item) => item.name).sort(), ["Иван", "Олег"]);
  await stop(hunt.id);
  const best = (await event("best")).body.event;
  assert.ok(best.entries.every((item) => item.id !== anna.id));
  await stop(best.id);
  const double = (await event("double")).body.event;
  assert.equal(double.entries.length, 3);
});

test("медали: у ребёнка нет медалей за короны, остальные на месте", options, async () => {
  const ivan = await profile("Иван");
  const anna = await newKid(ivan, "Анна");
  const list = async (who) => (await get(who, "/v1/profile/achievements")).body;
  const all = await list(ivan);
  const kid = await list(anna);
  assert.equal(kid.total, all.total - 2);
  const ids = (body) => body.groups.flatMap((item) => item.items.map((medal) => medal.id));
  assert.deepEqual(ids(all).filter((id) => !ids(kid).includes(id)).sort(), ["regicide", "throne"]);
});

test("группа из 16 человек: рейтинг, пары, зачёт, повтор и «кто где» — все шестнадцать, дети считаются", options, async () => {
  const today = cupDate(0);
  const ivan = await profile("Иван");
  const group = await newGroup(ivan, "Шестнадцать");
  const pairDay = rules.pairs.days[0];
  await call("POST", `/v1/groups/${group.id}/cups`, { token: ivan.token, body: { name: "Большой", startsOn: cupDate(1 - pairDay), days: 6 } });
  const people = [ivan, await newKid(ivan, "Анна")];
  for (let index = 3; index <= 16; index += 1) {
    const guest = await profile(`Гость ${index}`);
    const joined = await call("POST", "/v1/profile/cups/join", { token: guest.token, body: { code: group.code } });
    assert.equal(joined.status, 201);
    people.push({ ...guest, id: joined.body.me.id });
  }
  await denied(call("POST", "/v1/profile/kids", { token: ivan.token, body: { name: "Лишний", consent: true } }), "group_full", 409);

  const start = Math.floor(Date.now() / 1000) - 700;
  await Promise.all(people.map((who, index) => send(who, lap(start, { peakSpeed: 10 + index, east: index * 20 }))));
  const day = (await get(ivan, `/v1/day?date=${today}`)).body;
  assert.equal(day.rows.length, 16);
  const places = day.rows.map((row) => row.speedPlace).filter((place) => place !== null).sort((a, b) => a - b);
  assert.deepEqual(places, Array.from({ length: 15 }, (_, index) => index + 1), "мест за скорость пятнадцать: ребёнок без места");
  assert.deepEqual(day.rows.map((row) => row.speedPoints).filter((points) => points > 0).sort((a, b) => b - a), [10, 7, 5, 3, 1]);
  assert.equal(day.pairs.length, 8);
  assert.equal(day.pairs.flatMap((pair) => pair.ids).length, 16);
  assert.equal((await get(ivan, "/v1/standings")).body.rows.length, 16);
  assert.equal((await get(ivan, `/v1/replay?date=${today}`)).body.tracks.length, 16);
  assert.equal((await get(ivan, "/v1/live")).body.positions.length, 16);
});

test("равные очки: если среди равных ребёнок, решает перепад, а не скорость", () => {
  const row = (id, extra) => ({ id, name: id, topSpeed: 10, vertical: 100, runs: 0, distance: 0, ...extra });
  const order = (rows) => scoreDay(rows, rules).map((item) => item.id);
  assert.deepEqual(order([row("а", { topSpeed: 5, vertical: 200 }), row("б", { topSpeed: 9 })]), ["б", "а"]);
  assert.deepEqual(order([row("а", { topSpeed: 0, vertical: 200, kid: true }), row("б", { topSpeed: 9 })]), ["а", "б"]);
});

test("антиприз «Тихоход» и вопрос «Блефа» о медленной езде ребёнку не достаются", () => {
  const rider = (id, topSpeed, kid) => ({ id, name: id, kid, firstLift: 1, firstRun: 2, lastRun: 3, topSpeed, trails: 0, points: [] });
  const only = { ...rules.evening.antiprizes, kinds: ["slow"] };
  assert.deepEqual(antiprizes([rider("а", 5, true), rider("б", 9), rider("в", 8)], only, 1).map((prize) => prize.id), ["в"]);
  assert.deepEqual(antiprizes([rider("а", 5, true), rider("б", 9)], only, 1), [], "с одним взрослым сравнивать не с кем");

  const slow = { number: 1, start: 1000, seconds: 900 };
  const usual = { number: 1, start: 500, seconds: 100 };
  const day = { points: [], trailRuns: [slow], from: 0, to: 2000, others: [], everyone: [slow, usual] };
  const setup = { rules: rules.evening.bluff.moments, timezone: "Europe/Stockholm", placeOf: () => null, trailName: () => "Синяя" };
  assert.deepEqual(dayMoments(day, setup).map((moment) => moment.kind), ["slow"]);
  assert.deepEqual(dayMoments({ ...day, kid: true }, setup), []);
});

test("медали взрослых: быстрый проход ребёнка корону не отбирает", () => {
  const config = loadAchievementRules();
  const pass = (id, seconds, kid, date) => ({ id, kid, number: 1, date, start: 0, end: seconds, seconds });
  const dates = ["2027-01-03", "2027-01-04", "2027-01-05"];
  const cup = { me: "взрослый", startsOn: dates[0], days: 3, geofence: true, closedDates: dates, results: null, passes: [pass("взрослый", 100, false, dates[0]), pass("другой", 120, false, dates[0]), pass("ребёнок", 60, true, dates[1])] };
  const state = evaluate({ days: [], trails: [], cups: [cup], duelWins: [], quizzes: [] }, config, achievementCatalog(loadResorts(rules), config), rules.train);
  assert.deepEqual(state.get("throne").dates, [dates[2]]);
});

test("миграция 017: повтор ничего не меняет, откат оставляет профиль и вход", options, async () => {
  const ivan = await profile("Иван");
  const anna = await newKid(ivan, "Анна");
  const sql = (path) => readFileSync(new URL(`../db/${path}/017-kids.sql`, import.meta.url), "utf8");
  await db.query(sql("migrations"));
  assert.equal((await get(ivan, "/v1/profile/kids")).body.kids.length, 1);
  await db.query(sql("rollback"));
  assert.equal((await db.query("select 1 from schema_migrations where name like '017%'")).rows.length, 0);
  assert.equal((await db.query("select name from riders where id = $1", [anna.rider])).rows[0].name, "Анна");
  await migrate(db, () => {});
  const after = (await get(anna, "/v1/profile")).body.profile;
  assert.deepEqual([after.name, after.kid], ["Анна", false], "после отката профиль обычный");
});

// Группы и кубки в них (docs/spec-additions-profiles-2026-12.md, шаг 3; API.md, «Группы и кубки»).
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { execFile } from "node:child_process";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { migrate } from "../src/migrate.js";
import { cupDate, databaseUrl, freshDb, lap, noonOf, options, startServer, tinyPng, trailRide } from "./support.js";

let db;
let server;
let call;
let rules;

before(async () => {
  if (options.skip) return;
  db = await freshDb("groups_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
  rules = server.app.locals.rules;
});

after(async () => {
  server?.close();
  await db?.end();
});

const now = () => Math.floor(Date.now() / 1000);

async function profile(name) {
  const made = await call("POST", "/v1/profile", { body: { name } });
  assert.equal(made.status, 201);
  return { token: made.body.token, rider: made.body.profile.id, name };
}

const send = (who, points) => call("POST", "/v1/tracks", { token: who.token, body: { points } });
const get = (who, path) => call("GET", path, { token: who.token });
const join = (who, code, name) => call("POST", "/v1/groups/join", { token: who.token, body: { code, ...(name ? { name } : {}) } });

async function newGroup(who, name) {
  const made = await call("POST", "/v1/groups", { token: who.token, body: { name } });
  assert.equal(made.status, 201);
  return made.body.group;
}

/** Вошёл в группу: возвращает id участника в ней. */
async function member(who, group, name) {
  const joined = await join(who, group.code, name);
  assert.equal(joined.status, 201);
  return joined.body.group.me.id;
}

const newCup = (who, group, body) => call("POST", `/v1/groups/${group.id}/cups`, { token: who.token, body });
const names = (rows) => rows.map((row) => row.name).sort();

test("группа: создать, войти по коду, занятое имя, мои группы", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const namesake = await profile("Иван");
  const stranger = await profile("Чужой");

  const group = await newGroup(ivan, "Снежная компания");
  assert.equal(group.name, "Снежная компания");
  assert.match(group.code, /^[A-Z2-9]{6}$/);
  assert.equal(group.maxMembers, 16);
  assert.deepEqual(group.me, group.members[0]);
  assert.equal(group.me.name, "Иван");
  assert.equal(group.me.isAdmin, true);
  assert.equal(group.me.avatar, null);
  assert.ok(group.me.joinedAt > 1_700_000_000 && group.createdAt > 1_700_000_000);
  assert.equal(group.cup, null, "кубка с датами ещё нет");
  assert.deepEqual(group.pastCups, []);
  assert.deepEqual(group.cupResorts.map((resort) => resort.id), ["idre-fjall"]);
  assert.equal(typeof group.cupResorts[0].name, "string");
  assert.deepEqual(names(group.season.rows), ["Иван"]);
  assert.ok(group.season.from && group.season.to && group.season.today);

  // Прежние сборки видят группу как кубок в пробном режиме: с её названием и кодом.
  const legacy = await get(ivan, "/v1/me");
  assert.equal(legacy.status, 200);
  assert.equal(legacy.body.cup.name, "Снежная компания");
  assert.equal(legacy.body.cup.code, group.code);
  assert.equal(legacy.body.cup.startsOn, null);
  assert.equal(legacy.body.me.id, group.me.id);

  const joined = await join(oleg, group.code.toLowerCase());
  assert.equal(joined.status, 201);
  assert.deepEqual(joined.body.group.members.map((item) => item.name), ["Иван", "Олег"]);
  assert.equal(joined.body.group.me.isAdmin, false);
  assert.equal(joined.body.group.code, group.code, "код видят все участники");
  const again = await join(oleg, group.code);
  assert.equal(again.status, 200, "уже в группе: та же группа");
  assert.equal(again.body.group.me.id, joined.body.group.me.id);

  // Тёзка: отказ называет группу и занятое имя, телефон просит уточнить имя для этой группы.
  const taken = await join(namesake, group.code);
  assert.equal(taken.status, 409);
  assert.equal(taken.body.error, "name_taken");
  assert.deepEqual(taken.body.group, { name: "Снежная компания" });
  assert.equal(taken.body.name, "Иван");
  assert.match(taken.body.message, /Снежная компания/);
  const named = await join(namesake, group.code, "Иван Б.");
  assert.equal(named.status, 201);
  assert.equal(named.body.group.me.name, "Иван Б.");
  assert.equal((await get(namesake, "/v1/profile")).body.profile.name, "Иван", "имя профиля прежнее");

  const wrong = await join(stranger, "ZZZZZZ");
  assert.equal(wrong.status, 404);
  assert.equal(wrong.body.error, "no_group");

  const mine = await get(ivan, "/v1/groups");
  assert.equal(mine.status, 200);
  assert.equal(mine.body.activeGroup, group.id);
  assert.equal(mine.body.groups.length, 1);
  assert.deepEqual(
    { ...mine.body.groups[0], me: null },
    { id: group.id, name: "Снежная компания", members: 3, me: null, active: true, cup: null },
  );
  assert.equal(mine.body.groups[0].me.id, group.me.id);
  assert.deepEqual((await get(stranger, "/v1/groups")).body, { groups: [], activeGroup: null });
});

test("человек в двух группах: активная группа на телефоне, сезон в каждой", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const first = await newGroup(ivan, "Первая");
  const olegInFirst = await member(oleg, first);
  const second = await newGroup(oleg, "Вторая");
  assert.notEqual(second.me.id, olegInFirst, "в каждой группе свой участник");

  const mine = (await get(oleg, "/v1/groups")).body;
  assert.deepEqual(mine.groups.map((group) => [group.name, group.active, group.members]), [["Первая", false, 2], ["Вторая", true, 1]]);
  assert.equal(mine.activeGroup, second.id);

  // Прежние запросы кубка идут в активную группу.
  let legacy = (await get(oleg, "/v1/me")).body;
  assert.equal(legacy.cup.code, second.code);
  assert.deepEqual(legacy.participants.map((person) => person.name), ["Олег"]);
  assert.equal(legacy.me.isAdmin, true);

  const chosen = await call("PUT", "/v1/groups/active", { token: oleg.token, body: { group: first.id } });
  assert.equal(chosen.status, 200);
  assert.equal(chosen.body.activeGroup, first.id);
  assert.deepEqual(chosen.body.groups.map((group) => group.active), [true, false]);
  legacy = (await get(oleg, "/v1/me")).body;
  assert.equal(legacy.cup.code, first.code);
  assert.equal(legacy.me.id, olegInFirst);
  assert.equal(legacy.me.isAdmin, false);
  assert.deepEqual(legacy.participants.map((person) => person.name), ["Иван", "Олег"]);

  // Прежний список «мои кубки»: по кубку на группу, выбран тот же.
  const cups = (await get(oleg, "/v1/profile")).body;
  assert.equal(cups.cups.length, 2);
  assert.equal(cups.activeCup, cups.cups.find((item) => item.active).cup.id);
  assert.equal(cups.cups.find((item) => item.active).cup.code, first.code);

  // Чужую группу не выбрать и не увидеть.
  const foreign = await call("PUT", "/v1/groups/active", { token: ivan.token, body: { group: second.id } });
  assert.equal(foreign.status, 404);
  assert.equal(foreign.body.error, "no_group");
  assert.equal((await get(ivan, `/v1/groups/${second.id}`)).status, 404);

  // Один трек — и он в зачёте сезона обеих групп человека.
  await send(oleg, lap(now() - 1000, { peakSpeed: 18 }));
  const row = async (who, group, name) => (await get(who, `/v1/groups/${group.id}`)).body.group.season.rows.find((item) => item.name === name);
  assert.ok((await row(oleg, first, "Олег")).points > 0);
  assert.equal((await row(oleg, second, "Олег")).points, (await row(oleg, first, "Олег")).points);
  assert.equal((await row(ivan, first, "Иван")).points, 0);
});

test("доступ: кубок создаёт только админ, чужая группа не видна", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const stranger = await profile("Чужой");
  const group = await newGroup(ivan, "Свои");
  const olegId = await member(oleg, group);
  const other = await newGroup(stranger, "Чужие");
  const cup = { name: "Кубок", startsOn: cupDate(3) };

  const adminOnly = async (method, path, body) => {
    const refused = await call(method, path, { token: oleg.token, body });
    assert.equal(refused.status, 403, `${method} ${path}`);
    assert.equal(refused.body.error, "admin_only");
  };
  await adminOnly("POST", `/v1/groups/${group.id}/cups`, cup);
  await adminOnly("PATCH", `/v1/groups/${group.id}`, { name: "Наши" });
  await adminOnly("POST", `/v1/groups/${group.id}/code`);
  await adminOnly("DELETE", `/v1/groups/${group.id}/members/${group.me.id}`);
  await adminOnly("POST", `/v1/groups/${group.id}/members/${olegId}/admin`);
  await adminOnly("PATCH", `/v1/groups/${group.id}/members/${group.me.id}`, { name: "Ваня" });

  const created = await newCup(ivan, group, cup);
  assert.equal(created.status, 201);
  const cupId = created.body.cup.id;
  await adminOnly("PATCH", `/v1/groups/${group.id}/cups/${cupId}`, { prize: "Мне" });
  await adminOnly("PUT", `/v1/groups/${group.id}/cups/${cupId}/members`, { members: [olegId] });
  // Своё имя в группе участник меняет сам; кубок и группу читает.
  const renamed = await call("PATCH", `/v1/groups/${group.id}/members/${olegId}`, { token: oleg.token, body: { name: "Олег О." } });
  assert.equal(renamed.status, 200);
  assert.deepEqual({ ...renamed.body.member, joinedAt: 0 }, { id: olegId, name: "Олег О.", isAdmin: false, avatar: null, kid: false, joinedAt: 0 });
  assert.equal((await get(oleg, `/v1/groups/${group.id}/cups/${cupId}`)).status, 200);
  const clash = await call("PATCH", `/v1/groups/${group.id}/members/${olegId}`, { token: oleg.token, body: { name: "иван" } });
  assert.equal(clash.status, 409);
  assert.equal(clash.body.error, "name_taken");

  // Чужая группа отвечает как несуществующая — на любой запрос.
  const hidden = async (method, path, body) => {
    const refused = await call(method, path, { token: stranger.token, body });
    assert.equal(refused.status, 404, `${method} ${path}`);
    assert.equal(refused.body.error, "no_group");
  };
  await hidden("GET", `/v1/groups/${group.id}`);
  await hidden("GET", `/v1/groups/${randomUUID()}`);
  await hidden("GET", "/v1/groups/not-a-group");
  await hidden("PATCH", `/v1/groups/${group.id}`, { name: "Моё" });
  await hidden("POST", `/v1/groups/${group.id}/cups`, cup);
  await hidden("GET", `/v1/groups/${group.id}/cups/${cupId}`);
  await hidden("PUT", `/v1/groups/${group.id}/cups/${cupId}/members`, { members: [] });
  await hidden("POST", `/v1/groups/${group.id}/leave`);
  await hidden("GET", `/v1/groups/${group.id}/members/${olegId}/avatar`);
  assert.equal((await call("GET", `/v1/groups/${group.id}`)).status, 401, "без ключа");

  // Кубок другой группы через свою не достать.
  const viaOwn = await get(stranger, `/v1/groups/${other.id}/cups/${cupId}`);
  assert.equal(viaOwn.status, 404);
  assert.equal(viaOwn.body.error, "no_cup");
  assert.equal((await get(ivan, `/v1/groups/${group.id}/cups/${randomUUID()}`)).body.error, "no_cup");
});

test("кубок: даты, длина, курорт, один незаконченный, правка", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const group = await newGroup(ivan, "Даты");
  const olegId = await member(oleg, group);
  const placeholder = (await get(ivan, "/v1/me")).body.cup.id;

  const refused = async (body, status, error) => {
    const answer = await newCup(ivan, group, body);
    assert.equal(answer.status, status, JSON.stringify(body));
    assert.equal(answer.body.error, error, JSON.stringify(body));
    return answer.body;
  };
  await refused({ startsOn: cupDate(5) }, 400, "bad_request");
  await refused({ name: "", startsOn: cupDate(5) }, 400, "bad_name");
  await refused({ name: "Кубок" }, 400, "bad_date");
  await refused({ name: "Кубок", startsOn: "2027-02-30" }, 400, "bad_date");
  await refused({ name: "Кубок", startsOn: cupDate(5), days: 15 }, 400, "bad_days");
  await refused({ name: "Кубок", startsOn: cupDate(5), days: 0 }, 400, "bad_days");
  await refused({ name: "Кубок", startsOn: cupDate(5), endsOn: cupDate(4) }, 400, "bad_date");
  await refused({ name: "Кубок", startsOn: cupDate(5), endsOn: cupDate(7), days: 7 }, 400, "bad_days");
  await refused({ name: "Кубок", startsOn: cupDate(5), resort: "are" }, 400, "resort_unsupported");
  await refused({ name: "Кубок", startsOn: cupDate(5), members: [randomUUID()] }, 400, "bad_member");

  const made = await newCup(ivan, group, { name: "Idre Cup", startsOn: cupDate(5), endsOn: cupDate(11), prize: " Ужин " });
  assert.equal(made.status, 201);
  const cup = made.body.cup;
  assert.deepEqual(cup, {
    id: placeholder, // первый кубок занимает место кубка без дат: для прежних сборок «кубок» тот же
    name: "Idre Cup",
    startsOn: cupDate(5),
    endsOn: cupDate(11),
    days: 7,
    resort: cup.resort,
    prize: "Ужин",
    geofence: true,
    state: "upcoming",
    day: null,
    members: [group.me.id, olegId],
    resultsSaved: false,
    savedAt: null,
    winner: null,
  });
  assert.equal(cup.resort.id, "idre-fjall");
  const legacy = (await get(oleg, "/v1/me")).body.cup;
  assert.deepEqual([legacy.id, legacy.name, legacy.startsOn, legacy.days, legacy.prize, legacy.code], [cup.id, "Idre Cup", cupDate(5), 7, "Ужин", group.code]);

  const second = await refused({ name: "Второй", startsOn: cupDate(30) }, 409, "cup_exists");
  assert.deepEqual(second.cup, { id: cup.id, name: "Idre Cup" });

  // Кубок в прошлом создать можно: он сразу «прошёл». Даты кубков группы не пересекаются.
  const past = await newCup(ivan, group, { name: "Прошлый", startsOn: cupDate(-20), days: 3, members: [group.me.id] });
  assert.equal(past.status, 201);
  assert.equal(past.body.cup.state, "finished");
  assert.equal(past.body.cup.endsOn, cupDate(-18));
  assert.notEqual(past.body.cup.id, cup.id);
  const overlap = await refused({ name: "Внахлёст", startsOn: cupDate(-18), days: 2 }, 409, "cup_overlap");
  assert.deepEqual(overlap.cup, { id: past.body.cup.id, name: "Прошлый" });
  assert.equal((await get(ivan, "/v1/me")).body.cup.id, cup.id, "для прежних сборок текущий кубок прежний");

  // Правка: название, приз, даты. Длина сохраняется, если её не трогали.
  const patch = (id, body) => call("PATCH", `/v1/groups/${group.id}/cups/${id}`, { token: ivan.token, body });
  const moved = await patch(cup.id, { name: "Idre Cup 2027", prize: null, startsOn: cupDate(6) });
  assert.equal(moved.status, 200);
  assert.deepEqual(
    [moved.body.cup.name, moved.body.cup.prize, moved.body.cup.startsOn, moved.body.cup.endsOn, moved.body.cup.days],
    ["Idre Cup 2027", null, cupDate(6), cupDate(12), 7],
  );
  assert.equal((await patch(cup.id, { days: 3 })).body.cup.endsOn, cupDate(8));
  assert.equal((await patch(cup.id, { endsOn: cupDate(9), geofence: false })).body.cup.days, 4);
  assert.equal((await patch(cup.id, {})).body.error, "bad_request");
  assert.equal((await patch(cup.id, { startsOn: cupDate(-19) })).body.error, "cup_overlap");
  assert.equal((await patch(cup.id, { resort: "vemdalen" })).body.error, "resort_unsupported");
  const late = await patch(past.body.cup.id, { name: "Поздно" });
  assert.equal(late.status, 409);
  assert.equal(late.body.error, "cup_finished");

  // Состав до начала можно и расширять, и сокращать; у прошедшего кубка — уже нет.
  const roster = (id, members) => call("PUT", `/v1/groups/${group.id}/cups/${id}/members`, { token: ivan.token, body: { members } });
  assert.deepEqual((await roster(cup.id, [olegId])).body.cup.members, [olegId]);
  assert.deepEqual((await roster(cup.id, [olegId, group.me.id])).body.cup.members, [group.me.id, olegId]);
  assert.equal((await roster(cup.id, [randomUUID()])).body.error, "bad_member");
  assert.equal((await roster(cup.id, "все")).body.error, "bad_request");
  assert.equal((await roster(past.body.cup.id, [olegId])).body.error, "cup_finished");

  const whole = (await get(oleg, `/v1/groups/${group.id}`)).body.group;
  assert.equal(whole.cup.id, cup.id);
  assert.deepEqual(whole.pastCups.map((item) => [item.name, item.state, item.resultsSaved, item.winner]), [["Прошлый", "finished", true, null]]);
  assert.equal((await get(oleg, "/v1/groups")).body.groups[0].cup.name, "Idre Cup 2027");
});

test("два кубка подряд в одной группе: у каждого свой состав, итог и короны", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const anna = await profile("Анна");
  const group = await newGroup(ivan, "Два кубка");
  const id = { ivan: group.me.id, oleg: await member(oleg, group), anna: await member(anna, group) };

  // Первый кубок — три дня полторы недели назад, едут Иван и Олег. Анна каталась в те же дни, но не в составе.
  const [day1, day2, day3] = [cupDate(-10), cupDate(-9), cupDate(-8)];
  await send(ivan, lap(noonOf(day1), { peakSpeed: 20 }));
  await send(ivan, trailRide(28, noonOf(day1) + 3600, 12));
  await send(oleg, trailRide(28, noonOf(day1) + 3600 + 10, 15));
  await send(anna, lap(noonOf(day1), { peakSpeed: 25, east: 400 }));
  await send(ivan, lap(noonOf(day2), { peakSpeed: 20 }));
  await send(oleg, lap(noonOf(day2), { peakSpeed: 15, east: 200 }));

  const first = await newCup(ivan, group, { name: "Первый", startsOn: day1, days: 3, members: [id.ivan, id.oleg] });
  assert.equal(first.status, 201);
  assert.equal(first.body.cup.state, "finished");
  assert.equal(first.body.cup.resultsSaved, true, "срок прошёл: итог сохранён сразу");
  assert.deepEqual([...first.body.cup.members].sort(), [id.ivan, id.oleg].sort());

  const past = async (who) => (await get(who, `/v1/groups/${group.id}/cups/${first.body.cup.id}`)).body;
  const saved = await past(ivan);
  assert.equal(saved.cup.savedAt, saved.results.savedAt);
  assert.equal(saved.results.rulesVersion, rules.version);
  assert.deepEqual(saved.results.dates, [day1, day2, day3]);
  assert.deepEqual(names(saved.results.rows), ["Иван", "Олег"], "Анны в таблице нет: она не в составе");
  assert.deepEqual(saved.results.rows.map((row) => row.place), [1, 2]);
  for (const row of saved.results.rows) {
    assert.equal(row.days.length, 3);
    assert.equal(row.ridden, 2);
    assert.ok(row.points > 0 && row.vertical > 0 && row.runs >= 2 && row.distance > 0 && row.topSpeed > 0, JSON.stringify(row));
  }
  const winner = saved.results.rows[0];
  assert.deepEqual(saved.cup.winner, { id: winner.id, name: winner.name, points: winner.points });
  assert.deepEqual(Object.keys(saved.results.jerseys).sort(), ["crowns", "leader", "volume"]);
  assert.equal(saved.results.jerseys.leader, winner.id);
  assert.equal(saved.results.jerseys.crowns, id.oleg);
  assert.deepEqual(saved.results.awards.crowns, { id: id.oleg, name: "Олег", value: 1 });
  assert.equal(saved.results.awards.topSpeed.id, id.ivan);
  assert.ok(saved.results.awards.vertical && saved.results.awards.runs);
  // Короны кубка: трасса 28 у Олега. Своё время видит каждый, чужих личных времён в ответе нет.
  assert.equal(saved.results.crowns.length, 1);
  const crown = saved.results.crowns[0];
  assert.deepEqual([crown.number, crown.label, crown.holder.id, crown.holder.name], [28, "28", id.oleg, "Олег"]);
  assert.equal(typeof crown.name, "string");
  assert.equal(typeof crown.resort, "string");
  assert.ok(crown.mine > crown.holder.seconds, "Иван проехал медленнее");
  assert.equal((await past(oleg)).results.crowns[0].mine, crown.holder.seconds);
  assert.equal((await past(anna)).results.crowns[0].mine, null, "Анна видит итог кубка, в котором не ехала");
  assert.equal(saved.results.personal, undefined);
  assert.deepEqual(saved.results.dayTables.map((table) => [table.date, table.dayNumber, table.multiplier, table.rows.length]), [
    [day1, 1, 1, 2],
    [day2, 2, 1, 2],
    [day3, 3, rules.lastDayMultiplier, 2],
  ]);
  assert.ok(saved.results.dayTables[1].pairs, "второй день парный");

  // Второй кубок идёт сейчас, в составе Иван и Анна. Сегодня катались все трое.
  const second = await newCup(ivan, group, { name: "Второй", startsOn: cupDate(-1), days: 3, members: [id.ivan, id.anna] });
  assert.equal(second.status, 201);
  const cup = second.body.cup;
  assert.deepEqual([cup.state, cup.day, cup.endsOn], ["running", 2, cupDate(1)]);
  assert.deepEqual(cup.members, [id.ivan, id.anna]);
  await send(ivan, lap(now() - 1000, { peakSpeed: 20 }));
  await send(oleg, lap(now() - 1000, { peakSpeed: 22, east: 200 }));
  await send(anna, lap(now() - 1000, { peakSpeed: 16, east: 400 }));

  // Прежние запросы: «кубок» — второй; люди — вся группа; таблица, день и пары — только состав.
  const me = (await get(oleg, "/v1/me")).body;
  assert.equal(me.cup.id, cup.id);
  assert.equal(me.cup.name, "Второй");
  assert.deepEqual(me.participants.map((person) => person.name), ["Иван", "Олег", "Анна"]);
  assert.deepEqual(names((await get(ivan, "/v1/standings")).body.rows), ["Анна", "Иван"]);
  const day = (await get(oleg, "/v1/day")).body;
  assert.deepEqual(names(day.rows), ["Анна", "Иван"], "Олег не в составе: его строки в рейтинге дня нет");
  assert.equal(day.pairs.flatMap((pair) => pair.ids).includes(id.oleg), false);
  assert.deepEqual(names((await get(oleg, "/v1/season")).body.rows), ["Анна", "Иван", "Олег"], "сезон — вся группа");
  assert.equal((await get(oleg, "/v1/live")).body.positions.length, 3);
  const duel = { kind: "speed", minutes: rules.duel.minutes.speed[0], opponent: id.ivan };
  const outside = await call("POST", "/v1/duels", { token: oleg.token, body: duel });
  assert.equal(outside.status, 403);
  assert.equal(outside.body.error, "not_in_cup");

  const next = await newCup(ivan, group, { name: "Третий", startsOn: cupDate(10) });
  assert.equal(next.status, 409);
  assert.equal(next.body.error, "cup_exists");

  // Состав расширяется и после начала; убрать из идущего кубка уже нельзя.
  const roster = (members) => call("PUT", `/v1/groups/${group.id}/cups/${cup.id}/members`, { token: ivan.token, body: { members } });
  const wider = await roster([id.ivan, id.anna, id.oleg]);
  assert.equal(wider.status, 200);
  assert.deepEqual(wider.body.cup.members, [id.ivan, id.oleg, id.anna]);
  assert.deepEqual(names((await get(ivan, "/v1/standings")).body.rows), ["Анна", "Иван", "Олег"]);
  assert.equal((await call("POST", "/v1/duels", { token: oleg.token, body: duel })).status, 201);
  const narrower = await roster([id.ivan, id.oleg]);
  assert.equal(narrower.status, 409);
  assert.equal(narrower.body.error, "cup_started");

  // Новый вход в группу в состав идущего кубка не добавляет; вход прежним запросом — добавляет, как раньше.
  const dasha = await profile("Даша");
  const egor = await profile("Егор");
  id.dasha = await member(dasha, group);
  const old = await call("POST", "/v1/profile/cups/join", { token: egor.token, body: { code: group.code } });
  assert.equal(old.status, 201);
  assert.equal(old.body.cup.id, cup.id);
  id.egor = old.body.me.id;
  const whole = (await get(ivan, `/v1/groups/${group.id}`)).body.group;
  assert.equal(whole.members.length, 5);
  assert.deepEqual(whole.cup.members, [id.ivan, id.oleg, id.anna, id.egor]);
  assert.equal(whole.cup.id, cup.id);
  assert.deepEqual(whole.pastCups.map((item) => [item.id, item.winner.id]), [[first.body.cup.id, winner.id]]);
  assert.deepEqual(names(whole.season.rows), ["Анна", "Даша", "Егор", "Иван", "Олег"]);
  assert.deepEqual(names((await get(dasha, "/v1/day")).body.rows), ["Анна", "Егор", "Иван", "Олег"]);

  // Итог первого кубка всё это не задело.
  assert.deepEqual(await past(ivan), saved);
  // Прежний выбор активного кубка принимает id любого кубка группы и отвечает её текущим.
  const active = await call("PUT", "/v1/profile/active-cup", { token: ivan.token, body: { cup: first.body.cup.id } });
  assert.equal(active.status, 200);
  assert.equal(active.body.activeCup, cup.id);
});

test("сохранённый итог: новые точки и смена правил его не меняют", options, async () => {
  const original = { hour: rules.cup.saveResultsHour, multiplier: rules.lastDayMultiplier, version: rules.version };
  try {
    // Кубок прежней сборки: шесть дней, закончился три дня назад. Срок сохранения пока не настал.
    rules.cup.saveResultsHour = 1_000_000;
    const start = cupDate(-8);
    const ivan = (await call("POST", "/v1/cups", { body: { cupName: "Прошлогодний", name: "Иван", startsOn: start } })).body;
    const oleg = (await call("POST", "/v1/join", { body: { code: ivan.cup.code, name: "Олег" } })).body;
    await send(ivan, lap(noonOf(start), { peakSpeed: 20 }));
    await send(oleg, lap(noonOf(start), { peakSpeed: 15, east: 200 }));
    await send(ivan, trailRide(28, noonOf(cupDate(-7)), 12));
    await send(oleg, lap(noonOf(cupDate(-3)), { peakSpeed: 15, east: 200 }));
    const groupId = (await get(ivan, "/v1/groups")).body.activeGroup;
    const pastCup = () => get(ivan, `/v1/groups/${groupId}/cups/${ivan.cup.id}`);
    const savedRow = async () => (await db.query("select count(*)::int as count from cup_results where cup_id = $1", [ivan.cup.id])).rows[0].count;

    const live = (await get(ivan, "/v1/standings")).body;
    assert.equal(await savedRow(), 0);
    assert.equal((await pastCup()).body.results, null, "итог ещё не сохранён");
    assert.equal((await pastCup()).body.cup.state, "finished");

    // Срок настал: первое же обращение записывает итог. Прежняя сборка видит ту же таблицу, что и до записи.
    rules.cup.saveResultsHour = original.hour;
    const view = async () => ({
      standings: (await get(ivan, "/v1/standings")).body,
      crowns: (await get(oleg, "/v1/crowns")).body,
      firstDay: (await get(ivan, `/v1/day?date=${start}`)).body,
      lastDay: (await get(oleg, `/v1/day?date=${cupDate(-3)}`)).body,
      cup: (await pastCup()).body,
    });
    const saved = await view();
    assert.equal(await savedRow(), 1);
    assert.deepEqual(saved.standings.rows, live.rows);
    assert.deepEqual(saved.standings.jerseys, live.jerseys);
    assert.deepEqual(saved.standings.dates, live.dates);
    assert.equal(saved.cup.results.rulesVersion, original.version);
    assert.deepEqual(saved.cup.results.rows.map((row) => [row.id, row.points]), live.rows.map((row) => [row.id, row.points]));
    assert.equal(saved.cup.cup.winner.name, live.rows[0].name);
    assert.equal(saved.crowns.trails.find((trail) => trail.number === 28).holder.name, "Иван");
    assert.equal(saved.crowns.trails.find((trail) => trail.number === 28).mine, null, "Олег трассу не проезжал");
    assert.ok(saved.lastDay.rows.find((row) => row.name === "Олег").points > 0);

    // Потом пришли новые точки за дни кубка, а правила поменялись.
    await send(ivan, lap(noonOf(cupDate(-3)) + 3600, { peakSpeed: 26 }));
    await send(oleg, trailRide(28, noonOf(cupDate(-5)), 16));
    rules.lastDayMultiplier = original.multiplier + 3;
    rules.version = original.version + 1;
    assert.deepEqual(await view(), saved, "сохранённый итог не пересчитывается");

    // А если бы итог не был сохранён, расчёт дал бы другое: новые точки и правила в него попали бы.
    await db.query("delete from cup_results where cup_id = $1", [ivan.cup.id]);
    rules.cup.saveResultsHour = 1_000_000;
    const recount = (await get(ivan, "/v1/standings")).body;
    assert.notDeepEqual(recount.rows.map((row) => row.points), saved.standings.rows.map((row) => row.points));
    assert.equal((await get(oleg, "/v1/crowns")).body.trails.find((trail) => trail.number === 28).holder.name, "Олег");
  } finally {
    rules.cup.saveResultsHour = original.hour;
    rules.lastDayMultiplier = original.multiplier;
    rules.version = original.version;
  }
});

test("прежняя сборка ставит новую дату прошедшему кубку: в группе появляется новый кубок, прошлый остаётся в истории", options, async () => {
  const start = cupDate(-9);
  const ivan = (await call("POST", "/v1/cups", { body: { cupName: "Сезон", name: "Иван", startsOn: start, prize: "Кубок" } })).body;
  const oleg = (await call("POST", "/v1/join", { body: { code: ivan.cup.code, name: "Олег" } })).body;
  await send(ivan, lap(noonOf(start), { peakSpeed: 20 }));
  const before = (await get(ivan, "/v1/standings")).body;
  assert.ok(before.rows[0].points > 0);

  const restarted = await call("PATCH", "/v1/cup", { token: ivan.token, body: { startsOn: cupDate(0) } });
  assert.equal(restarted.status, 200);
  const cup = restarted.body.cup;
  assert.notEqual(cup.id, ivan.cup.id, "прошедший кубок не переписан: заведён новый");
  assert.deepEqual([cup.name, cup.code, cup.startsOn, cup.prize, cup.days], ["Сезон", ivan.cup.code, cupDate(0), "Кубок", ivan.cup.days]);

  // Ключи, участники и код — прежние; таблица нового кубка начинается с нуля.
  const me = (await get(oleg, "/v1/me")).body;
  assert.equal(me.cup.id, cup.id);
  assert.equal(me.me.id, oleg.me.id);
  assert.deepEqual(me.participants.map((person) => person.id), [ivan.me.id, oleg.me.id]);
  const fresh = (await get(ivan, "/v1/standings")).body;
  assert.deepEqual(fresh.rows.map((row) => row.points), [0, 0]);
  assert.deepEqual(fresh.dates, [cupDate(0)]);
  const joined = await call("POST", "/v1/join", { body: { code: ivan.cup.code, name: "Анна" } });
  assert.equal(joined.status, 201);
  assert.equal(joined.body.cup.id, cup.id);

  const groupId = (await get(ivan, "/v1/groups")).body.activeGroup;
  const group = (await get(ivan, `/v1/groups/${groupId}`)).body.group;
  assert.deepEqual([group.cup.id, group.cup.state, group.cup.day, group.cup.members.length], [cup.id, "running", 1, 3]);
  assert.deepEqual(group.pastCups.map((item) => [item.id, item.resultsSaved, item.winner?.name]), [[ivan.cup.id, true, "Иван"]]);
  const past = (await get(oleg, `/v1/groups/${groupId}/cups/${ivan.cup.id}`)).body;
  assert.deepEqual(past.results.rows.map((row) => [row.id, row.points]), before.rows.map((row) => [row.id, row.points]));

  // Старые колонки для отката: участники указывают на текущий кубок, код приглашения — только у него.
  const mirror = await db.query("select distinct cup_id from participants where group_id = $1", [groupId]);
  assert.deepEqual(mirror.rows.map((row) => row.cup_id), [cup.id]);
  const codes = await db.query("select id, invite_code from cups where group_id = $1 order by starts_on", [groupId]);
  assert.deepEqual(codes.rows.map((row) => [row.id, row.invite_code]), [[ivan.cup.id, null], [cup.id, ivan.cup.code]]);

  // Прошедший кубок без очков истории не нужен: дата просто переезжает, как раньше.
  const empty = (await call("POST", "/v1/cups", { body: { cupName: "Пустой", name: "Пётр", startsOn: cupDate(-30) } })).body;
  await get(empty, "/v1/standings");
  const moved = await call("PATCH", "/v1/cup", { token: empty.token, body: { startsOn: cupDate(0) } });
  assert.equal(moved.body.cup.id, empty.cup.id);
  assert.equal(moved.body.cup.startsOn, cupDate(0));
  const emptyGroup = (await get(empty, "/v1/groups")).body.groups[0];
  assert.equal((await get(empty, `/v1/groups/${emptyGroup.id}`)).body.group.pastCups.length, 0);
  assert.equal(emptyGroup.cup.resultsSaved, false);
});

test("выход из группы, удаление участника, передача прав: данные профиля остаются", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const anna = await profile("Анна");
  const group = await newGroup(ivan, "Расставание");
  const id = { ivan: group.me.id, oleg: await member(oleg, group), anna: await member(anna, group) };
  const day = cupDate(-20);
  await send(ivan, lap(noonOf(day), { peakSpeed: 20 }));
  await send(anna, lap(noonOf(day), { peakSpeed: 15, east: 200 }));
  const past = (await newCup(ivan, group, { name: "Прошлый", startsOn: day, days: 2 })).body.cup;
  const cup = (await newCup(ivan, group, { name: "Идёт", startsOn: cupDate(-1), days: 3 })).body.cup;
  await send(anna, lap(now() - 1000, { peakSpeed: 15, east: 200 }));
  const post = (who, path) => call("POST", `/v1/groups/${group.id}${path}`, { token: who.token });

  const stuck = await post(ivan, "/leave");
  assert.equal(stuck.status, 409);
  assert.equal(stuck.body.error, "admin_first");
  const self = await call("DELETE", `/v1/groups/${group.id}/members/${id.ivan}`, { token: ivan.token });
  assert.equal(self.status, 409);
  assert.equal(self.body.error, "self_remove");
  assert.equal((await call("DELETE", `/v1/groups/${group.id}/members/${randomUUID()}`, { token: ivan.token })).body.error, "no_member");

  // Аватар участника виден в его группе.
  assert.equal((await get(ivan, `/v1/groups/${group.id}/members/${id.anna}/avatar`)).body.error, "no_avatar");
  await db.query("update riders set avatar = $2, avatar_version = avatar_version + 1 where id = $1", [anna.rider, tinyPng]);
  const picture = await fetch(`${server.base}/v1/groups/${group.id}/members/${id.anna}/avatar`, { headers: { authorization: `Bearer ${oleg.token}` } });
  assert.equal(picture.status, 200);
  assert.equal(picture.headers.get("content-type"), "image/png");
  assert.deepEqual(Buffer.from(await picture.arrayBuffer()), tinyPng);

  // Админ убирает Анну: из группы и из таблицы идущего кубка она пропадает, профиль и треки остаются у неё.
  const pointsBefore = (await db.query("select count(*)::int as count from track_points where rider_id = $1", [anna.rider])).rows[0].count;
  const removed = await call("DELETE", `/v1/groups/${group.id}/members/${id.anna}`, { token: ivan.token });
  assert.deepEqual(removed.body, { ok: true });
  let whole = (await get(ivan, `/v1/groups/${group.id}`)).body.group;
  assert.deepEqual(whole.members.map((item) => item.name), ["Иван", "Олег"]);
  assert.deepEqual(whole.cup.members, [id.ivan, id.oleg]);
  assert.deepEqual(names((await get(ivan, "/v1/standings")).body.rows), ["Иван", "Олег"]);
  assert.equal((await get(anna, `/v1/groups/${group.id}`)).status, 404);
  assert.equal((await get(anna, "/v1/me")).status, 401, "прежняя сборка узнаёт об удалении, как раньше");
  const annaProfile = await get(anna, "/v1/profile");
  assert.equal(annaProfile.status, 200);
  assert.deepEqual([annaProfile.body.profile.name, annaProfile.body.cups, annaProfile.body.activeCup], ["Анна", [], null]);
  assert.equal((await db.query("select count(*)::int as count from track_points where rider_id = $1", [anna.rider])).rows[0].count, pointsBefore);
  // В сохранённом итоге прошлого кубка она остаётся.
  const history = (await get(oleg, `/v1/groups/${group.id}/cups/${past.id}`)).body;
  assert.deepEqual(names(history.results.rows), ["Анна", "Иван", "Олег"]);
  assert.ok(history.cup.members.includes(id.anna));

  // Права переходят Олегу, Иван выходит. Его профиль жив, группа у него пропала.
  assert.deepEqual((await post(ivan, `/members/${id.oleg}/admin`)).body, { ok: true });
  whole = (await get(oleg, `/v1/groups/${group.id}`)).body.group;
  assert.deepEqual(whole.members.map((item) => [item.name, item.isAdmin]), [["Иван", false], ["Олег", true]]);
  const left = await post(ivan, "/leave");
  assert.deepEqual(left.body, { ok: true, groups: [], activeGroup: null });
  assert.equal((await get(ivan, "/v1/profile")).status, 200);
  assert.equal((await get(ivan, `/v1/groups/${group.id}`)).status, 404);
  assert.deepEqual((await get(oleg, `/v1/groups/${group.id}`)).body.group.cup.members, [id.oleg]);
  assert.deepEqual(names((await get(oleg, `/v1/groups/${group.id}/cups/${past.id}`)).body.results.rows), ["Анна", "Иван", "Олег"]);

  // Вернуться можно по коду: это новое участие в той же группе.
  const back = await join(ivan, group.code);
  assert.equal(back.status, 201);
  assert.notEqual(back.body.group.me.id, id.ivan);
  assert.equal(back.body.group.me.isAdmin, false);
  assert.equal((await post(ivan, "/leave")).status, 200);

  // Последний участник выходит: группа удаляется вместе с кубками, по коду больше не войти.
  const last = await post(oleg, "/leave");
  assert.deepEqual(last.body, { ok: true, groups: [], activeGroup: null });
  assert.equal((await db.query("select count(*)::int as count from groups where id = $1", [group.id])).rows[0].count, 0);
  assert.equal((await db.query("select count(*)::int as count from cups where id = any($1::uuid[])", [[past.id, cup.id]])).rows[0].count, 0);
  assert.equal((await join(ivan, group.code)).status, 404);
  assert.equal((await get(oleg, "/v1/profile")).status, 200);
});

test("личный план принадлежит профилю: группы, состав кубка, выход и удаление из группы его не трогают; чужим он не виден", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const anna = await profile("Анна");
  // Всё выдумано. План кладёт владелец сервера прямо в базу (src/plan-cli.js), через API его не записать.
  const planOf = (title) => ({ stay: { title, lat: 61.88437, lon: 12.83965, from: cupDate(-1), to: cupDate(5) }, lessons: [] });
  const give = (who, title) => db.query("insert into rider_plans (rider_id, plan) values ($1, $2)", [who.rider, planOf(title)]);
  const stored = async (who) => (await db.query("select plan from rider_plans where rider_id = $1", [who.rider])).rows[0]?.plan ?? null;
  await give(ivan, "Домик Ивана");
  await give(oleg, "Домик Олега");
  await give(anna, "Домик Анны");

  // Профиль без группы: план уже отдаётся.
  assert.deepEqual((await get(oleg, "/v1/profile")).body.plan, planOf("Домик Олега"));

  const group = await newGroup(ivan, "Планы");
  const id = { ivan: group.me.id, oleg: await member(oleg, group), anna: await member(anna, group) };
  // Группа без кубка, затем кубок, в составе которого Олега нет: план у каждого свой и на месте.
  assert.deepEqual((await get(ivan, "/v1/me")).body.plan, planOf("Домик Ивана"));
  assert.equal((await newCup(ivan, group, { name: "Кубок планов", startsOn: cupDate(-1), days: 3, members: [id.ivan, id.anna] })).status, 201);
  assert.deepEqual((await get(oleg, "/v1/me")).body.plan, planOf("Домик Олега"), "вне состава кубка план тот же");
  assert.deepEqual((await get(anna, "/v1/me")).body.plan, planOf("Домик Анны"));

  // Ни один ответ о группе и кубке не несёт чужого плана: ни списки, ни вся группа, ни прежние запросы.
  for (const path of ["/v1/groups", `/v1/groups/${group.id}`, "/v1/season", "/v1/standings", "/v1/day", "/v1/live"]) {
    const text = JSON.stringify((await get(anna, path)).body);
    assert.ok(!text.includes("Домик Ивана") && !text.includes("Домик Олега") && !text.includes("Домик Анны"), path);
  }
  const mine = JSON.stringify((await get(anna, "/v1/me")).body);
  assert.ok(mine.includes("Домик Анны") && !mine.includes("Домик Ивана") && !mine.includes("Домик Олега"));

  // Вторая группа и смена активной группы: план тот же.
  const other = await newGroup(anna, "Планы-2");
  assert.deepEqual((await get(anna, "/v1/me")).body.plan, planOf("Домик Анны"));
  assert.equal((await call("PUT", "/v1/groups/active", { token: anna.token, body: { group: group.id } })).status, 200);
  assert.deepEqual((await get(anna, "/v1/me")).body.plan, planOf("Домик Анны"));

  // Админ убирает Олега из группы, Анна выходит сама: участия нет, план остался у профиля.
  assert.equal((await call("DELETE", `/v1/groups/${group.id}/members/${id.oleg}`, { token: ivan.token })).status, 200);
  assert.equal((await get(oleg, "/v1/me")).status, 401);
  assert.deepEqual((await get(oleg, "/v1/profile")).body.plan, planOf("Домик Олега"));
  assert.equal((await call("POST", `/v1/groups/${group.id}/leave`, { token: anna.token })).status, 200);
  assert.deepEqual((await get(anna, "/v1/profile")).body.plan, planOf("Домик Анны"));
  // Последний участник выходит, группа удаляется целиком — план остаётся.
  assert.equal((await call("POST", `/v1/groups/${other.id}/leave`, { token: anna.token })).status, 200);
  assert.equal((await db.query("select count(*)::int as count from groups where id = $1", [other.id])).rows[0].count, 0);
  assert.deepEqual(await stored(anna), planOf("Домик Анны"));
  assert.deepEqual((await get(anna, "/v1/profile")).body.plan, planOf("Домик Анны"));
  // Вернулся в группу по коду — план тот же.
  assert.equal((await join(oleg, group.code)).status, 201);
  assert.deepEqual((await get(oleg, "/v1/me")).body.plan, planOf("Домик Олега"));

  // Стирает план только удаление профиля — и только свой.
  assert.equal((await call("DELETE", "/v1/profile", { token: oleg.token })).status, 200);
  assert.equal(await stored(oleg), null);
  assert.deepEqual(await stored(ivan), planOf("Домик Ивана"));
  assert.deepEqual((await get(ivan, "/v1/me")).body.plan, planOf("Домик Ивана"));
});

test("в группе не больше шестнадцати человек; новый код приглашения; название и даты сезона", options, async () => {
  const ivan = await profile("Иван");
  const group = await newGroup(ivan, "Полная");
  for (let index = 2; index <= 16; index += 1) await member(await profile(`Гость ${index}`), group);
  const extra = await join(await profile("Семнадцатый"), group.code);
  assert.equal(extra.status, 409);
  assert.equal(extra.body.error, "group_full");
  const legacy = await call("POST", "/v1/join", { body: { code: group.code, name: "Восемнадцатый" } });
  assert.equal(legacy.status, 409);
  assert.equal(legacy.body.error, "cup_full", "прежний запрос отвечает прежним кодом отказа");

  const recoded = await call("POST", `/v1/groups/${group.id}/code`, { token: ivan.token });
  assert.equal(recoded.status, 200);
  assert.notEqual(recoded.body.group.code, group.code);
  assert.equal((await join(ivan, group.code)).status, 404, "старый код не работает");
  assert.equal((await get(ivan, "/v1/me")).body.cup.code, recoded.body.group.code);

  const patched = await call("PATCH", `/v1/groups/${group.id}`, { token: ivan.token, body: { name: "Очень полная", seasonFrom: "2026-12-01", seasonTo: "2027-03-31" } });
  assert.equal(patched.status, 200);
  assert.equal(patched.body.group.name, "Очень полная");
  assert.deepEqual([patched.body.group.season.from, patched.body.group.season.to], ["2026-12-01", "2027-03-31"]);
  const cup = (await get(ivan, "/v1/me")).body.cup;
  assert.deepEqual([cup.name, cup.seasonFrom, cup.seasonTo], ["Очень полная", "2026-12-01", "2027-03-31"]);
  // И наоборот: прежняя сборка меняет даты сезона — они ложатся в группу.
  await call("PATCH", "/v1/cup", { token: ivan.token, body: { seasonFrom: null, seasonTo: null } });
  const season = (await get(ivan, `/v1/groups/${group.id}`)).body.group.season;
  assert.notDeepEqual([season.from, season.to], ["2026-12-01", "2027-03-31"]);
});

test("удаление профиля стирает имя в сохранённом итоге кубка, очки и места остаются", options, async () => {
  const ivan = await profile("Иван");
  const oleg = await profile("Олег");
  const group = await newGroup(ivan, "Память");
  await member(oleg, group);
  const day = cupDate(-15);
  await send(ivan, lap(noonOf(day), { peakSpeed: 15 }));
  await send(oleg, lap(noonOf(day), { peakSpeed: 22, east: 200 }));
  const cup = (await newCup(ivan, group, { name: "Прошлый", startsOn: day, days: 1 })).body.cup;
  const before = (await get(ivan, `/v1/groups/${group.id}/cups/${cup.id}`)).body.results;
  assert.equal(before.rows[0].name, "Олег");

  assert.equal((await call("DELETE", "/v1/profile", { token: oleg.token })).status, 200);
  const after_ = (await get(ivan, `/v1/groups/${group.id}/cups/${cup.id}`)).body;
  assert.deepEqual(after_.results.rows.map((row) => [row.name, row.place, row.points]), [
    ["Удалён", 1, before.rows[0].points],
    ["Иван", 2, before.rows[1].points],
  ]);
  assert.equal(after_.cup.winner.name, "Удалён");
  assert.equal(JSON.stringify(after_.results).includes("Олег"), false);
  assert.equal(after_.results.savedAt, before.savedAt);
});

test("демо с DEMO_GROUPS=1: идущий кубок, прошедший кубок с итогом и коронами, участник вне состава", options, async () => {
  // Как в сборке приложения: сид идёт по HTTP к работающему серверу, а время дуэлей и событий сдвигает в его базе.
  const schemaUrl = `${databaseUrl}${databaseUrl.includes("?") ? "&" : "?"}options=-c%20search_path%3Dgroups_test`;
  const { stdout } = await promisify(execFile)(process.execPath, [fileURLToPath(new URL("../tools/seed-demo.js", import.meta.url)), server.base], {
    env: { ...process.env, DATABASE_URL: schemaUrl, DEMO_GROUPS: "1" },
  });
  const demo = JSON.parse(stdout);
  assert.deepEqual(Object.keys(demo).sort(), ["code", "server", "tokens"], "вывод сида прежний: его читает сборка приложения");
  assert.deepEqual(Object.keys(demo.tokens), ["Иван", "Олег", "Анна", "Макс", "Юля", "Даша"]);
  const ivan = { token: demo.tokens["Иван"] };

  const mine = (await get(ivan, "/v1/groups")).body;
  assert.equal(mine.groups.length, 1);
  assert.equal(mine.groups[0].members, 6);
  const group = (await get(ivan, `/v1/groups/${mine.activeGroup}`)).body.group;
  const id = Object.fromEntries(group.members.map((item) => [item.name, item.id]));
  assert.deepEqual([group.name, group.code, group.me.name, group.me.isAdmin], ["Idre Cup 2027", demo.code, "Иван", true]);
  assert.deepEqual([group.cup.name, group.cup.state, group.cup.day, group.cup.days], ["Idre Cup 2027", "running", 2, 6]);
  assert.deepEqual(group.cup.members, ["Иван", "Олег", "Анна", "Макс", "Юля"].map((name) => id[name]), "Даша в группе, но не в составе кубка");
  assert.ok(group.season.rows.find((row) => row.name === "Даша").points > 0);
  assert.deepEqual(names((await get({ token: demo.tokens["Даша"] }, "/v1/day")).body.rows), ["Анна", "Иван", "Макс", "Олег", "Юля"]);
  // Демо-план из main (свой домик и лыжная школа) на месте: он у Ивана и только у него.
  const plan = (await get(ivan, "/v1/me")).body.plan;
  assert.deepEqual([plan.stay.title, plan.lessons.length], ["Наш домик", 2]);
  assert.deepEqual((await get(ivan, "/v1/profile")).body.plan, plan);
  assert.equal((await get({ token: demo.tokens["Олег"] }, "/v1/me")).body.plan, null);
  assert.equal((await get({ token: demo.tokens["Даша"] }, "/v1/me")).body.plan, null);

  assert.equal(group.pastCups.length, 1);
  const past = group.pastCups[0];
  assert.deepEqual([past.name, past.state, past.days, past.prize, past.resultsSaved, past.winner.name], ["Idre Cup 2026", "finished", 3, "Глинтвейн", true, "Олег"]);
  assert.deepEqual([...past.members].sort(), ["Иван", "Олег", "Анна", "Макс"].map((name) => id[name]).sort());
  const results = (await get(ivan, `/v1/groups/${group.id}/cups/${past.id}`)).body.results;
  assert.deepEqual(results.rows.slice(0, 2).map((row) => row.name), ["Олег", "Иван"]);
  assert.deepEqual(results.jerseys, { leader: id["Олег"], crowns: id["Олег"], volume: id["Олег"] });
  assert.deepEqual(
    [results.awards.runs.name, results.awards.vertical.name, results.awards.crowns.name, results.awards.topSpeed.name],
    ["Олег", "Олег", "Олег", "Макс"],
  );
  assert.deepEqual(results.crowns.map((crown) => [crown.number, crown.holder.name, crown.mine !== null]), [
    [20, "Олег", false],
    [24, "Макс", false],
    [28, "Иван", true],
    [31, "Олег", false],
  ]);
});

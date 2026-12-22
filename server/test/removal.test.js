// Удаление кубка и группы (docs/spec-additions-removal-2026-12.md; API.md, «Группы и кубки»): что пропадает и что остаётся.
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { migrate } from "../src/migrate.js";
import { cupDate, freshDb, lap, noonOf, options, startServer } from "./support.js";

let db;
let server;
let call;

before(async () => {
  if (options.skip) return;
  db = await freshDb("removal_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
});

after(async () => {
  await server?.app.locals.archive.idle();
  server?.close();
  await db?.end();
});

const now = () => Math.floor(Date.now() / 1000);
const ok = (reply, status = 200) => {
  assert.equal(reply.status, status, JSON.stringify(reply.body));
  return reply.body;
};
const refused = (reply, status, error) => assert.deepEqual([reply.status, reply.body.error], [status, error]);

async function profile(name) {
  const made = ok(await call("POST", "/v1/profile", { body: { name } }), 201);
  return { token: made.token, rider: made.profile.id, name };
}
const ask = (who, method, path, body) => call(method, path, { token: who.token, body });
const get = (who, path) => ask(who, "GET", path);
const send = (who, points) => ask(who, "POST", "/v1/tracks", { points });
const newGroup = async (who, name) => ok(await ask(who, "POST", "/v1/groups", { name }), 201).group;
const member = async (who, group) => ok(await ask(who, "POST", "/v1/groups/join", { code: group.code }), 201).group.me.id;
const newCup = async (who, group, body) => ok(await ask(who, "POST", `/v1/groups/${group.id}/cups`, body), 201).cup;
const groupOf = async (who, group) => ok(await get(who, `/v1/groups/${group.id}`)).group;
const dropCup = (who, group, cup, confirm) => ask(who, "DELETE", `/v1/groups/${group.id}/cups/${cup.id}`, confirm === undefined ? undefined : { confirm });
const dropGroup = (who, group, confirm) => ask(who, "DELETE", `/v1/groups/${group.id}`, confirm === undefined ? undefined : { confirm });

const count = async (from, values = []) => (await db.query(`select count(*)::int as count from ${from}`, values)).rows[0].count;

/** Полученные ачивки профиля: что записано в базе. */
const medals = async (who) =>
  (await db.query("select achievement, level, earned_on::text, target, place, created_at from rider_achievements where rider_id = $1 order by 1, 2", [who.rider])).rows;

/** Всё, что принадлежит людям: точки, дни, спуски, профили, ключи, полученные ачивки — и ответ «Мои сезоны» каждого. */
async function belongings(people) {
  await server.app.locals.archive.idle();
  const riders = [people.map((who) => who.rider)];
  const seasons = [];
  const earned = [];
  for (const who of people) {
    seasons.push(ok(await get(who, "/v1/profile/seasons")));
    ok(await get(who, "/v1/profile/achievements"));
    earned.push(await medals(who));
  }
  return {
    points: await count("track_points where rider_id = any($1::uuid[])", riders),
    days: await count("ride_days where rider_id = any($1::uuid[])", riders),
    runs: await count("ride_runs r join ride_days d on d.id = r.day_id where d.rider_id = any($1::uuid[])", riders),
    riders: await count("riders where id = any($1::uuid[])", riders),
    keys: await count("rider_keys where rider_id = any($1::uuid[])", riders),
    seasons,
    earned,
  };
}

/** Строки, которые принадлежат кубку. */
async function cupRows(cupId) {
  const rows = {};
  for (const table of ["duels", "events", "games", "cup_members", "cup_results"]) rows[table] = await count(`${table} where cup_id = $1`, [cupId]);
  rows.bets = await count("duel_bets b join duels d on d.id = b.duel_id where d.cup_id = $1", [cupId]);
  return rows;
}
const noRows = { duels: 0, events: 0, games: 0, cup_members: 0, cup_results: 0, bets: 0 };

/** В кубке сыграно: дуэль со ставкой, событие от админа и от расписания, игра. */
async function played(cupId, [one, two, three]) {
  const duel = await db.query(
    `insert into duels (cup_id, challenger_id, opponent_id, kind, minutes, stake, status, starts_at, ends_at, winner_id, settled_at)
     values ($1, $2, $3, 'speed', 30, 5, 'finished', now(), now(), $2, now()) returning id`,
    [cupId, one, two],
  );
  await db.query("insert into duel_bets (duel_id, participant_id, pick_id, stake) values ($1, $2, $3, 1)", [duel.rows[0].id, three, one]);
  await db.query("insert into events (cup_id, day, slot, starts_at) values ($1, current_date, 1, now() + interval '1 hour'), ($1, current_date, null, now())", [cupId]);
  await db.query("insert into games (cup_id, day, kind, closes_at, delays) values ($1, current_date, 'reaction', now(), '[]')", [cupId]);
}

/** Старый кубок без дат, который миграция 014 сделала группой: название общее, все участники записаны в состав. */
async function oldCup(name, admin, others) {
  const made = ok(await ask(admin, "POST", "/v1/profile/cups", { cupName: name }), 201);
  for (const who of others) ok(await ask(who, "POST", "/v1/profile/cups/join", { code: made.cup.code }), 201);
  await db.query("insert into cup_members (cup_id, participant_id) select cup_id, id from participants where cup_id = $1", [made.cup.id]);
  const mine = ok(await get(admin, "/v1/groups"));
  return { group: await groupOf(admin, { id: mine.activeGroup }), cup: made.cup };
}

/** Телефон с прежней сборкой открывает приложение: ни один из запросов не ломается. */
async function oldBuildWorks(who) {
  for (const path of ["/v1/me", "/v1/standings", "/v1/day", "/v1/season", "/v1/duels", "/v1/events", "/v1/games", "/v1/profile"]) ok(await get(who, path));
}

test("удалить старый кубок без дат и начать заново: группа, люди, ключи, код и треки на месте", options, async () => {
  const [ivan, oleg, anna, petr] = [await profile("Иван"), await profile("Олег"), await profile("Анна"), await profile("Пётр")];
  const { group, cup } = await oldCup("Старый кубок", ivan, [oleg, anna]);
  const petrId = await member(petr, group);
  ok(await ask(ivan, "DELETE", `/v1/groups/${group.id}/members/${petrId}`));
  await send(ivan, lap(now() - 2000, { peakSpeed: 20 }));
  await send(oleg, lap(now() - 2000, { peakSpeed: 16, east: 200 }));

  // Кубок виден всем, и в нём вся группа. Прежнее поле cup пусто, как и раньше.
  let seen = await groupOf(oleg, group);
  assert.equal(seen.cup, null);
  assert.deepEqual(seen.pastCups, []);
  assert.equal(seen.undatedCup.id, cup.id);
  assert.deepEqual([seen.undatedCup.name, seen.undatedCup.state, seen.undatedCup.startsOn, seen.undatedCup.endsOn], ["Старый кубок", "undated", null, null]);
  const [ivanId, olegId, annaId] = seen.members.map((person) => person.id);
  assert.deepEqual(seen.undatedCup.members, [ivanId, olegId, annaId]);
  assert.equal(ok(await get(oleg, `/v1/groups/${group.id}/cups/${cup.id}`)).cup.state, "undated");

  await played(cup.id, [ivanId, olegId, annaId]);
  const everyone = [ivan, oleg, anna, petr];
  const before = await belongings(everyone);
  assert.ok(before.points > 0 && before.days >= 2 && before.runs > 0);

  // Участник удалить не может, без названия нельзя, с чужим названием — тоже; регистр и пробелы не важны.
  refused(await dropCup(oleg, group, cup, "Старый кубок"), 403, "admin_only");
  refused(await dropCup(ivan, group, cup), 409, "confirm_name");
  const wrong = await dropCup(ivan, group, cup, "Старый");
  refused(wrong, 409, "confirm_name");
  assert.equal(wrong.body.name, "Старый кубок");
  assert.equal((await cupRows(cup.id)).duels, 1, "отказ ничего не удаляет");
  const dropped = ok(await dropCup(ivan, group, cup, "  старый   КУБОК "));

  assert.equal(dropped.ok, true);
  assert.deepEqual([dropped.group.id, dropped.group.code, dropped.group.cup, dropped.group.undatedCup], [group.id, group.code, null, null]);
  assert.deepEqual(dropped.group.members.map((person) => person.id), [ivanId, olegId, annaId]);
  assert.equal(await count("cups where id = $1", [cup.id]), 0);
  assert.deepEqual(await cupRows(cup.id), noRows);
  assert.equal(await count("participants where group_id = $1", [group.id]), 4, "вышедший тоже остался в истории группы");
  assert.deepEqual(await belongings(everyone), before);
  refused(await get(ivan, `/v1/groups/${group.id}/cups/${cup.id}`), 404, "no_cup");
  refused(await dropCup(ivan, group, cup, "Старый кубок"), 404, "no_cup");

  // Прежние сборки работают и входят по тому же коду; события, которые планирует сервер, кубок не возвращают.
  for (const who of [ivan, oleg, anna]) await oldBuildWorks(who);
  const legacy = ok(await get(oleg, "/v1/me"));
  assert.deepEqual([legacy.cup.name, legacy.cup.code, legacy.cup.startsOn, legacy.me.id], ["Старый кубок", group.code, null, olegId]);
  const newcomer = await profile("Света");
  ok(await ask(newcomer, "POST", "/v1/join", { code: group.code, name: "Света" }), 201);
  await db.query("insert into events (cup_id, day, slot, starts_at) values ($1, current_date, 1, now() + interval '1 hour') on conflict do nothing", [legacy.cup.id]);
  seen = await groupOf(ivan, group);
  assert.equal(seen.undatedCup, null, "пустая заготовка — не кубок");
  assert.equal(seen.members.length, 4);
  refused(await dropCup(ivan, group, legacy.cup, "Старый кубок"), 404, "no_cup");

  // Заново: то же название, в составе двое.
  const fresh = await newCup(ivan, group, { name: "Старый кубок", startsOn: cupDate(0), days: 3, members: [ivanId, olegId] });
  assert.equal(fresh.state, "running");
  assert.deepEqual(fresh.members, [ivanId, olegId]);
  assert.deepEqual(ok(await get(ivan, "/v1/duels")).duels, []);
  assert.deepEqual(ok(await get(ivan, "/v1/standings")).rows.map((row) => row.name).sort(), ["Иван", "Олег"]);
  await oldBuildWorks(anna);
});

test("удалить группу и начать заново с тем же названием: данные людей на месте, старый код не работает", options, async () => {
  const [ivan, oleg, anna] = [await profile("Иван"), await profile("Олег"), await profile("Анна")];
  const spare = await newGroup(oleg, "Запасная");
  const { group, cup } = await oldCup("Старый кубок", ivan, [oleg, anna]);
  const people = (await groupOf(ivan, group)).members.map((person) => person.id);
  await played(cup.id, people);
  const past = await newCup(ivan, group, { name: "Прошлый", startsOn: cupDate(-20), days: 2, members: people });
  await send(ivan, lap(noonOf(cupDate(-20)), { peakSpeed: 20 }));
  await send(oleg, lap(now() - 2000, { peakSpeed: 16 }));
  await ask(oleg, "PUT", "/v1/groups/active", { group: group.id });
  const everyone = [ivan, oleg, anna];
  const before = await belongings(everyone);
  assert.ok(before.points > 0 && before.days >= 2);

  refused(await dropGroup(oleg, group, "Старый кубок"), 403, "admin_only");
  refused(await dropGroup(ivan, spare, "Запасная"), 404, "no_group");
  refused(await dropGroup(ivan, group), 409, "confirm_name");
  refused(await dropGroup(ivan, group, "Прошлый"), 409, "confirm_name");
  assert.deepEqual(ok(await dropGroup(ivan, group, "Старый кубок")), { ok: true, groups: [], activeGroup: null });

  assert.equal(await count("groups where id = $1", [group.id]), 0);
  assert.equal(await count("cups where group_id = $1", [group.id]), 0);
  assert.equal(await count("participants where group_id = $1", [group.id]), 0);
  for (const id of [cup.id, past.id]) assert.deepEqual(await cupRows(id), noRows);
  assert.deepEqual(await belongings(everyone), before);

  // У Олега активна другая его группа, у Анны групп нет — приложение работает у обоих.
  const olegs = ok(await get(oleg, "/v1/groups"));
  assert.deepEqual([olegs.activeGroup, olegs.groups.map((item) => item.name)], [spare.id, ["Запасная"]]);
  assert.equal(ok(await get(oleg, "/v1/me")).cup.code, spare.code);
  assert.deepEqual(ok(await get(anna, "/v1/groups")), { groups: [], activeGroup: null });
  ok(await get(anna, "/v1/profile"));
  assert.equal((await send(anna, lap(now() - 1000, { peakSpeed: 15 }))).status, 200, "без группы треки принимаются");
  refused(await ask(anna, "POST", "/v1/groups/join", { code: group.code }), 404, "no_group");

  // Заново: та же компания, то же название, новый код.
  const again = await newGroup(ivan, "Старый кубок");
  assert.notEqual(again.code, group.code);
  assert.equal(again.undatedCup, null);
  await member(anna, again);
  const fresh = await newCup(ivan, again, { name: "Старый кубок", startsOn: cupDate(0), days: 3 });
  assert.equal(fresh.members.length, 2);
  await oldBuildWorks(anna);
});

test("идущий, будущий и прошедший кубок: когда нужно название и что становится текущим", options, async () => {
  const [ivan, oleg] = [await profile("Иван"), await profile("Олег")];
  const group = await newGroup(ivan, "Компания");
  const olegId = await member(oleg, group);
  const past = await newCup(ivan, group, { name: "Прошлый", startsOn: cupDate(-20), days: 2 });
  const older = await newCup(ivan, group, { name: "Давний", startsOn: cupDate(-40), days: 2 });
  await send(oleg, lap(now() - 2000, { peakSpeed: 16 }));
  const before = await belongings([ivan, oleg]);

  // Идущий: удаляется с названием, место сразу свободно — те же даты можно занять снова.
  let cup = await newCup(ivan, group, { name: "Идущий", startsOn: cupDate(-1), days: 5 });
  assert.equal(ok(await get(oleg, "/v1/me")).cup.id, cup.id);
  refused(await dropCup(ivan, group, cup), 409, "confirm_name");
  let left = ok(await dropCup(ivan, group, cup, "Идущий")).group;
  assert.equal(left.cup, null);
  assert.deepEqual(left.pastCups.map((item) => item.name), ["Прошлый", "Давний"]);
  assert.equal(left.undatedCup, null);
  await oldBuildWorks(oleg);

  // Будущий: результатов нет, название не нужно.
  cup = await newCup(ivan, group, { name: "Идущий", startsOn: cupDate(3), days: 5 });
  ok(await dropCup(ivan, group, cup));

  // Идущий, в котором только админ, — тоже без названия.
  cup = await newCup(ivan, group, { name: "Один", startsOn: cupDate(0), days: 2, members: [left.me.id] });
  ok(await dropCup(ivan, group, cup));

  // Прошедшие: сохранённый итог пропадает, второй кубок остаётся текущим для прежних сборок, код — у группы.
  refused(await dropCup(ivan, group, past), 409, "confirm_name");
  left = ok(await dropCup(ivan, group, past, "Прошлый")).group;
  assert.deepEqual(left.pastCups.map((item) => item.name), ["Давний"]);
  assert.deepEqual(await cupRows(past.id), noRows);
  assert.ok((await cupRows(older.id)).cup_results === 1, "итог другого кубка на месте");
  const me = ok(await get(oleg, "/v1/me"));
  assert.deepEqual([me.cup.code, me.me.id], [group.code, olegId]);
  left = ok(await dropCup(ivan, group, older, "Давний")).group;
  assert.deepEqual([left.cup, left.undatedCup, left.pastCups], [null, null, []]);
  assert.equal(left.members.length, 2);
  await oldBuildWorks(oleg);
  assert.deepEqual(await belongings([ivan, oleg]), before);

  // Чужой кубок по адресу своей группы не удалить.
  const other = await newGroup(oleg, "Другая");
  const foreign = await newCup(oleg, other, { name: "Чужой", startsOn: cupDate(3) });
  refused(await dropCup(ivan, group, foreign), 404, "no_cup");
  refused(await dropCup(ivan, other, foreign), 404, "no_group");
});

test("кубку без дат можно дать даты и состав; переименование группы его не трогает", options, async () => {
  const [ivan, oleg, anna] = [await profile("Иван"), await profile("Олег"), await profile("Анна")];
  const { group, cup } = await oldCup("Старый кубок", ivan, [oleg, anna]);
  const [ivanId, olegId] = (await groupOf(ivan, group)).members.map((person) => person.id);
  const path = `/v1/groups/${group.id}/cups/${cup.id}`;

  // Название и приз — без дат. Состав без дат не задать: в кубке вся группа.
  assert.equal(ok(await ask(ivan, "PATCH", path, { name: "Кубок друзей", prize: "Ужин" })).cup.state, "undated");
  refused(await ask(ivan, "PUT", `${path}/members`, { members: [ivanId] }), 409, "cup_undated");
  refused(await ask(ivan, "PATCH", path, { prize: "Обед", members: [ivanId] }), 400, "bad_request");
  assert.equal(ok(await ask(ivan, "PATCH", path, { name: "Старый кубок", prize: null })).cup.name, "Старый кубок", "и без приза кубок не пропадает");

  const renamed = ok(await ask(ivan, "PATCH", `/v1/groups/${group.id}`, { name: "Компания" })).group;
  assert.deepEqual([renamed.name, renamed.undatedCup.name], ["Компания", "Старый кубок"]);

  const dated = ok(await ask(ivan, "PATCH", path, { startsOn: cupDate(0), days: 3, members: [ivanId, olegId] })).cup;
  assert.deepEqual([dated.id, dated.state, dated.members], [cup.id, "running", [ivanId, olegId]]);
  const seen = await groupOf(anna, group);
  assert.deepEqual([seen.cup.id, seen.undatedCup], [cup.id, null]);
  refused(await ask(ivan, "PATCH", path, { startsOn: cupDate(1), members: [ivanId] }), 400, "bad_request");
});

test("новый кубок на месте кубка без дат: в составе ровно отмеченные; даты без состава — вся группа", options, async () => {
  const [ivan, oleg, anna] = [await profile("Иван"), await profile("Олег"), await profile("Анна")];
  // Прежняя сборка о кубке без дат не знает и создаёт новый кубок поверх него.
  const first = await oldCup("Первый", ivan, [oleg, anna]);
  const people = (await groupOf(ivan, first.group)).members.map((person) => person.id);
  const made = await newCup(ivan, first.group, { name: "Новый", startsOn: cupDate(0), days: 3, members: [people[0]] });
  assert.deepEqual(made.members, [people[0]]);

  const second = await oldCup("Второй", ivan, [oleg]);
  const dated = ok(await ask(ivan, "PATCH", `/v1/groups/${second.group.id}/cups/${second.cup.id}`, { startsOn: cupDate(2) })).cup;
  assert.equal(dated.members.length, 2);
});

test("единственный участник: группа удаляется без названия; в новой группе заготовку за кубок не выдают", options, async () => {
  const ivan = await profile("Иван");
  const keep = await newGroup(ivan, "Останется");
  const group = await newGroup(ivan, "Лишняя");
  assert.equal(group.undatedCup, null);
  const renamed = ok(await ask(ivan, "PATCH", `/v1/groups/${group.id}`, { name: "Совсем лишняя" })).group;
  assert.equal(renamed.undatedCup, null, "заготовка переименована вместе с группой");
  const rest = ok(await dropGroup(ivan, group));
  assert.deepEqual([rest.ok, rest.activeGroup, rest.groups.map((item) => item.id)], [true, keep.id, [keep.id]]);
  await oldBuildWorks(ivan);
});

test("ачивка, которую сервер ещё не успел записать, с кубком и с группой не пропадает", options, async () => {
  for (const what of ["кубок", "группа"]) {
    const [ivan, oleg, anna] = [await profile("Иван"), await profile("Олег"), await profile("Анна")];
    const { group, cup } = await oldCup("Старый кубок", ivan, [oleg, anna]);
    const people = (await groupOf(ivan, group)).members.map((person) => person.id);
    await played(cup.id, people);
    assert.deepEqual(await medals(ivan), [], "победа в дуэли ещё не посчитана");

    ok(await (what === "кубок" ? dropCup(ivan, group, cup, "Старый кубок") : dropGroup(ivan, group, "Старый кубок")));
    assert.equal(await count("duels where cup_id = $1", [cup.id]), 0);
    const kept = await medals(ivan);
    assert.deepEqual(kept.map((row) => [row.achievement, row.level]), [["duelist", 1]], what);

    // Дуэли больше нет, а медаль в профиле есть, и повторный расчёт её не меняет.
    const items = ok(await get(ivan, "/v1/profile/achievements")).groups.flatMap((item) => item.items);
    assert.equal(items.find((item) => item.id === "duelist").level, 1);
    assert.deepEqual(await medals(ivan), kept);
    assert.deepEqual(await medals(oleg), []);
  }
});

test("вход по коду во время удаления кубка: человек остаётся в группе", options, async () => {
  const ivan = await profile("Иван");
  const people = [await profile("Олег"), await profile("Анна"), await profile("Пётр")];
  const group = await newGroup(ivan, "Спешка");
  const cup = await newCup(ivan, group, { name: "Кубок", startsOn: cupDate(2) });
  const [dropped, ...joined] = await Promise.all([
    dropCup(ivan, group, cup, "Кубок"),
    ...people.map((who) => ask(who, "POST", "/v1/groups/join", { code: group.code })),
  ]);
  ok(dropped);
  for (const reply of joined) ok(reply, 201);
  assert.equal((await groupOf(ivan, group)).members.length, 4);
});

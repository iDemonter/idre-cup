// «Тайные задания»: раздача, ход игры без базы и полный день через API: утро, замена, дети, вечер с гостем и телевизором.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { migrate } from "../src/migrate.js";
import { advance, createState, cupResults, deal, finish, forgetPlayer, join, missionText, otherTarget, otherTask, ranking, reject, setPick, skip, start, view } from "../src/missions.js";
import { cupDate, freshDb, options, startServer } from "./support.js";

const config = (name) => JSON.parse(readFileSync(new URL(`../config/${name}.json`, import.meta.url), "utf8"));
const rules = config("rules").evening.missions;
const { tasks } = config("missions");
const code = (work) => {
  try {
    work();
  } catch (error) {
    return error.code;
  }
  return null;
};

test("список: 50 заданий, места известны, имя только в именительном падеже", () => {
  assert.equal(tasks.length, 50);
  assert.equal(new Set(tasks.map((task) => task.id)).size, 50);
  assert.equal(new Set(tasks.map((task) => task.text)).size, 50);
  for (const { id, place, text } of tasks) {
    assert.ok(["lift", "queue", "cafe", "house"].includes(place), id);
    assert.equal(text.split("{name}").length, 2, id);
    // «Пусть {name} …» или «Узнайте …, что {name} …»: имени не нужен другой падеж, глаголу — род.
    assert.match(text, /^(Пусть \{name\} |Узнайте |Молчите )/, id);
    assert.ok(missionText(text, "Константин").length <= 80, id);
  }
  assert.equal(missionText("Пусть {name} споёт", "$&"), "Пусть $& споёт");
});

test("раздача: себя не называют, каждого — один раз, задания разные и не повторяются по дням", () => {
  const people = Array.from({ length: 16 }, (_, index) => `p${index}`);
  const history = [];
  for (let day = 0; day < 3; day += 1) {
    const dealt = deal({ people, receivers: people.slice(1), tasks, history });
    assert.deepEqual(dealt.map((item) => item.author).sort(), people.slice(1).sort());
    assert.ok(dealt.every((item) => item.author !== item.target));
    assert.equal(new Set(dealt.map((item) => item.target)).size, 15);
    history.push(dealt.map((item) => item.task));
  }
  assert.equal(new Set(history.flat()).size, 45);
  // Новых осталось пять: они идут первыми, остальные — самые давние.
  const fourth = deal({ people, receivers: people, tasks, history }).map((item) => item.task);
  assert.equal(new Set(fourth).size, 16);
  assert.equal(fourth.filter((id) => !history.flat().includes(id)).length, 5);
  assert.ok(fourth.every((id) => !history[2].includes(id)));
});

test("замена: другое место и другой человек, после горы — кафе или домик", () => {
  const placeOf = (id) => tasks.find((task) => task.id === id).place;
  for (let turn = 0; turn < 40; turn += 1) {
    const [hill, cafe] = ["lift", "cafe"].map((place) => tasks.find((task) => task.place === place).id);
    assert.ok(["cafe", "house"].includes(placeOf(otherTask({ current: hill, tasks, today: [hill] }))));
    assert.notEqual(placeOf(otherTask({ current: cafe, tasks, today: [cafe] })), "cafe");
    assert.equal(otherTarget({ author: "a", avoid: "b", people: ["a", "b", "c", "d"], named: ["b", "c"] }), "d");
  }
  assert.equal(otherTarget({ author: "a", avoid: "b", people: ["a", "b"], named: [] }), "b");
  assert.equal(otherTarget({ author: "a", people: ["a"], named: [] }), null);
});

/** Иван (ведущий), Макс, Анна, Олег и гостья Света; Юля названа в задании Анны, но не пришла. */
function game(done = ["anna"]) {
  const state = createState({ hostId: "ivan", now: 0, rules });
  for (const [id, name, guest] of [["ivan", "Иван", false], ["maks", "Макс", false], ["anna", "Анна", false], ["oleg", "Олег", false], ["g-1", "Света", true]]) join(state, { id, name, guest }, rules);
  const names = { ivan: "Иван", maks: "Макс", anna: "Анна", oleg: "Олег", yulia: "Юля" };
  const targets = { ivan: "maks", maks: "anna", anna: "yulia", oleg: "ivan", yulia: "oleg" };
  const missions = Object.entries(targets).map(([author, target]) => ({ author, target, targetName: names[target], text: `Пусть {name} споёт (${author})`, done: done.includes(author) }));
  return { state, missions };
}

test("задание целиком: выбор, скрытый автор, раскрытие и очки", () => {
  const { state, missions } = game();
  assert.equal(code(() => join(state, { id: "x", name: "света", guest: true }, rules)), "name_taken");
  start(state, missions, 10, rules);
  assert.equal(state.rounds.length, 1, "задание Юли не в игре: её здесь нет");
  const seen = view(state, "ivan", 10, rules);
  assert.equal(seen.text, "Пусть Юля споёт (anna)");
  assert.deepEqual(seen.people.map((person) => person.name), ["Анна", "Макс", "Олег"], "по алфавиту: порядок раздачи выдал бы автора");
  assert.deepEqual(view(state, null, 10, rules).people.length, 4, "на телевизоре — все, кроме названного");
  for (const who of ["ivan", "g-1", null]) assert.ok(!/author|reveal|failed/.test(JSON.stringify(view(state, who, 10, rules))));

  assert.equal(code(() => setPick(state, "ivan", { round: 0, person: "ivan" })), "own_answer");
  assert.equal(code(() => setPick(state, "ivan", { round: 0, person: "yulia" })), "named_answer");
  assert.equal(code(() => setPick(state, "ivan", { round: 0, person: "g-1" })), "bad_answer");
  assert.equal(code(() => setPick(state, "ivan", { round: 1, person: "anna" })), "round_closed");
  setPick(state, "ivan", { round: 0, person: "maks" });
  setPick(state, "ivan", { round: 0, person: "anna" }); // передумал
  setPick(state, "maks", { round: 0, person: "oleg" });
  setPick(state, "anna", { round: 0, person: "oleg" }); // автор голосует, чтобы себя не выдать
  setPick(state, "oleg", { round: 0, person: "maks" });
  assert.equal(advance(state, 15, rules), false, "ждём Свету");
  setPick(state, "g-1", { round: 0, person: "anna" });
  assert.equal(advance(state, 16, rules), true, "все выбрали — дальше сразу");
  const open = view(state, "ivan", 16, rules);
  assert.deepEqual(open.reveal, { author: { id: "anna", name: "Анна" }, points: 3, guessed: [{ id: "ivan", name: "Иван" }, { id: "g-1", name: "Света" }], voters: 4 });
  assert.equal(open.gain.points, 1);
  advance(state, 1000, rules);
  assert.equal(state.phase, "finished");
  assert.deepEqual(ranking(state).map((row) => [row.id, row.score, row.place]), [["anna", 3, 1], ["ivan", 1, 2], ["g-1", 1, 2], ["maks", 0, 4], ["oleg", 0, 4]]);
  assert.deepEqual(cupResults(state, [6, 4, 2, 1]).map((row) => [row.id, row.points]), [["anna", 6], ["ivan", 4], ["maks", 2], ["oleg", 2]]);
  assert.deepEqual(view(state, null, 1000, rules).failed.map((item) => item.author.name).sort(), ["Иван", "Макс", "Олег"]);
});

test("никто не догадался — ещё два очка, но только если голосовали", () => {
  const { state, missions } = game(["anna", "oleg"]);
  start(state, missions, 0, rules);
  const first = state.rounds[0].author;
  const wrong = state.authors.find((id) => id !== first && id !== "ivan" && id !== state.rounds[0].target);
  setPick(state, "g-1", { round: 0, person: wrong });
  setPick(state, first, { round: 0, person: view(state, first, 0, rules).people[0].id });
  advance(state, rules.guessSeconds, rules);
  assert.equal(view(state, null, 0, rules).reveal.points, 5);
  // Остальные не выбрали: дальше их не ждут, и хватает ответов тех двоих.
  advance(state, rules.guessSeconds + rules.revealSeconds, rules);
  const waited = view(state, null, 0, rules).players.filter((player) => player.waits).map((player) => player.id);
  assert.deepEqual(waited.sort(), [first, "g-1"].sort());
  skip(state, 100, rules);
  assert.equal(view(state, null, 100, rules).reveal.points, 3, "не голосовал никто — без надбавки");
});

test("не засчитать: очки снимаются у всех, задание уходит к невыполненным", () => {
  const { state, missions } = game();
  start(state, missions, 0, rules);
  assert.equal(code(() => reject(state, 1, rules)), "round_closed");
  setPick(state, "ivan", { round: 0, person: "anna" });
  skip(state, 1, rules);
  assert.equal(state.players.find((player) => player.id === "anna").score, 3);
  reject(state, 2, rules);
  assert.ok(state.players.every((player) => player.score === 0));
  assert.equal(state.phase, "finished");
  assert.equal(view(state, null, 2, rules).failed.length, 4);
});

test("условия начала, брошенный сбор, конец раньше времени", () => {
  const { state, missions } = game([]);
  assert.equal(code(() => start(state, missions, 1, rules)), "no_done");
  assert.equal(code(() => start(state, missions.map((item) => ({ ...item, done: item.author === "yulia" })), 1, rules)), "no_done", "Юли нет среди вошедших");
  const small = createState({ hostId: "ivan", now: 0, rules });
  join(small, { id: "ivan", name: "Иван", guest: false }, rules);
  assert.equal(code(() => start(small, missions, 1, rules)), "few_players");
  advance(state, rules.lobbyMinutes * 60, rules);
  assert.deepEqual([state.phase, view(state, null, 0, rules).failed.length], ["finished", 0]);

  const two = game(["anna", "oleg"]);
  start(two.state, two.missions, 0, rules);
  finish(two.state, 5);
  const texts = JSON.stringify(view(two.state, null, 5, rules));
  assert.ok(!texts.includes("(anna)") && !texts.includes("(oleg)"), "до чего не дошли, остаётся тайной");
});

test("выбирать не из кого: раскрытие сразу; автора это не выдаёт", () => {
  const state = createState({ hostId: "a", now: 0, rules });
  for (const id of ["a", "b", "c"]) join(state, { id, name: id, guest: false }, rules);
  const missions = [["a", "b"], ["b", "c"], ["c", "a"]].map(([author, target]) => ({ author, target, targetName: target, text: "{name}", done: author === "a" }));
  start(state, missions, 0, rules);
  // Названному выбирать из двоих, остальным — из одного: автор и третий в одинаковом положении.
  assert.deepEqual(["a", "b", "c"].map((id) => view(state, id, 0, rules).canPick), [false, true, false]);
  const alone = createState({ hostId: "a", now: 0, rules });
  for (const [id, guest] of [["a", false], ["g1", true], ["g2", true]]) join(alone, { id, name: id, guest }, rules);
  start(alone, missions, 0, rules);
  advance(alone, 1, rules);
  assert.equal(alone.phase, "reveal");
  assert.equal(alone.players[0].score, 3);
});

test("удалённый человек исчезает из игры", () => {
  const { state, missions } = game(["anna", "oleg"]);
  start(state, missions, 0, rules);
  const next = state.rounds[1].author;
  forgetPlayer(state, next, "Удалён");
  assert.equal(state.rounds.length, 1);
  forgetPlayer(state, state.rounds[0].author, "Удалён");
  assert.equal(view(state, null, 0, rules).text, "…");
  assert.equal(forgetPlayer(state, "yulia", "Удалён"), true, "назван, но не играет");
  const text = JSON.stringify(state);
  for (const name of ["Анна", "Олег", "Юля", "(anna)", "(oleg)"]) assert.ok(!text.includes(name), name);
});

// --- День целиком через API.

let db;
let server;
let call;
const who = {};
const send = (name, method, path, body) => call(method, path, { token: who[name].token, body });
const mission = async (name) => (await send(name, "GET", "/v1/missions")).body.mission;
const allDay = (from, until) => Object.assign(server.app.locals.rules.evening.missions, { issueHour: from, issueUntilHour: until });
const timeout = (id) => db.query("update games set state = jsonb_set(state, '{endsAt}', to_jsonb(extract(epoch from now())::float8 - 0.01)) where id = $1", [id]);

before(async () => {
  if (options.skip) return;
  db = await freshDb("missions_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
  who.ivan = (await call("POST", "/v1/cups", { body: { cupName: "Кубок", name: "Иван", startsOn: cupDate() } })).body;
  for (const [key, name] of [["oleg", "Олег"], ["anna", "Анна"]]) who[key] = (await call("POST", "/v1/join", { body: { code: who.ivan.cup.code, name } })).body;
});
after(async () => {
  server?.close();
  await db?.end();
});

test("утро: до восьми и вчетвером меньше заданий нет, опоздавший ждёт до завтра", options, async () => {
  allDay(0, 24);
  assert.equal(await mission("ivan"), null, "трое");
  who.yulia = (await call("POST", "/v1/join", { body: { code: who.ivan.cup.code, name: "Юля" } })).body;
  allDay(0, 0);
  assert.equal(await mission("ivan"), null, "не время");
  assert.equal((await send("ivan", "GET", "/v1/games")).body.missions, null);
  assert.equal((await send("ivan", "POST", "/v1/missions/games")).body.error, "no_missions");
  allDay(0, 24);
  // Приложения открывают одновременно: раздача одна.
  const all = await Promise.all(["ivan", "oleg", "anna", "yulia"].map(mission));
  assert.ok(all.every((item) => item && item.text && !item.done && item.canReplace && !item.closed), JSON.stringify(all));
  assert.equal(new Set(all.map((item) => item.text)).size, 4);
  assert.equal((await db.query("select count(*)::int as count from missions")).rows[0].count, 4);
  who.maks = (await call("POST", "/v1/join", { body: { code: who.ivan.cup.code, name: "Макс" } })).body;
  assert.equal(await mission("maks"), null);
  assert.equal((await send("maks", "POST", "/v1/missions/done")).body.error, "no_mission");
});

test("замена один раз, выполненное не меняется, чужого задания в ответах нет", options, async () => {
  const old = await mission("ivan");
  const fresh = (await send("ivan", "POST", "/v1/missions/replace")).body.mission;
  assert.notEqual(fresh.text, old.text);
  assert.equal(fresh.canReplace, false);
  assert.equal((await send("ivan", "POST", "/v1/missions/replace")).body.error, "mission_replaced");
  assert.equal((await send("anna", "POST", "/v1/missions/done")).body.mission.done, true);
  assert.equal((await send("anna", "POST", "/v1/missions/done")).status, 200, "повтор не мешает");
  assert.equal((await send("anna", "POST", "/v1/missions/replace")).body.error, "mission_done");
  const games = (await send("ivan", "GET", "/v1/games")).body;
  assert.deepEqual(games.missions, { total: 4, done: 1, played: false, game: null });
  assert.ok(!JSON.stringify(games).includes((await mission("anna")).text));
});

test("названный вышел из кубка: другое имя, замена цела", options, async () => {
  const row = (await db.query("select id, target_id from missions where participant_id = $1", [who.oleg.me.id])).rows[0];
  await db.query("update missions set target_id = $2 where id = $1", [row.id, who.maks.me.id]);
  await db.query("update participants set removed_at = now() where id = $1", [who.maks.me.id]);
  const mine = await mission("oleg");
  assert.ok(!mine.text.includes("Макс") && !mine.text.includes("Олег"), mine.text);
  assert.equal(mine.canReplace, true);
  await db.query("update participants set removed_at = null where id = $1", [who.maks.me.id]);
});

test("вечер: сбор, гость, телевизор, скрытый автор, очки кубка", options, async () => {
  await send("oleg", "POST", "/v1/missions/done");
  const made = await send("oleg", "POST", "/v1/missions/games");
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const { id, code: gameCode } = made.body.missions;
  assert.deepEqual([made.body.missions.canManage, made.body.missions.canStart, made.body.missions.done, made.body.missions.mine.done], [true, false, 1, true]);
  assert.equal((await send("anna", "POST", "/v1/missions/games")).body.error, "game_busy");
  assert.equal((await send("anna", "POST", "/v1/bluff", {})).body.error, "game_busy");
  assert.equal((await send("ivan", "POST", "/v1/games", { kind: "quiz" })).body.error, "game_busy");
  const list = (await send("anna", "GET", "/v1/games")).body;
  assert.deepEqual([list.games, list.bluff], [[], null], "прежние сборки игру не видят");
  assert.deepEqual([list.missions.game.id, list.missions.game.joined, list.missions.game.host], [id, false, "Олег"]);

  const step = (name, what, body) => send(name, "POST", `/v1/missions/games/${id}/${what}`, body ?? {});
  for (const name of ["ivan", "anna", "yulia", "maks"]) assert.equal((await step(name, "join")).status, 200);
  assert.equal((await call("POST", `/play/${gameCode}/join`, { body: { name: "макс" } })).body.error, "name_taken");
  const guest = await call("POST", `/play/${gameCode.toLowerCase()}/join`, { body: { name: "Света" } });
  assert.equal(guest.status, 201);
  const key = guest.body.key;
  assert.equal((await call("POST", `/play/${gameCode}/pick`, { body: { round: 0, person: "x" } })).body.error, "no_guest");
  const qr = await fetch(`${server.base}/play/${gameCode}/qr.svg`);
  assert.match(await qr.text(), /^<svg/);
  assert.equal((await call("GET", "/play/ZZZZZ/state")).body.error, "no_game");

  assert.equal((await step("yulia", "start")).body.error, "host_only");
  const started = (await step("ivan", "start")).body.missions; // админ тоже может
  assert.deepEqual([started.phase, started.rounds], ["guess", 2]);
  assert.equal((await send("ivan", "POST", "/v1/missions/done")).body.error, "missions_closed");
  assert.equal((await mission("ivan")).closed, true);

  const tvPath = `/tv/${who.ivan.cup.code}/state`;
  const guestState = async () => (await call("GET", `/play/${gameCode}/state`, { token: key })).body;
  for (const seen of [started, await guestState(), (await call("GET", tvPath)).body]) assert.ok(!/"(author|reveal|keyHash|gains|picks)"/.test(JSON.stringify(seen)));

  for (const round of [0, 1]) {
    const row = (await db.query("select state from games where id = $1", [id])).rows[0].state.rounds[round];
    const names = ["ivan", "oleg", "anna", "yulia", "maks"];
    // Голоса приходят одновременно: ни один не теряется. Угадывает только гостья.
    const replies = await Promise.all([
      call("POST", `/play/${gameCode}/pick`, { token: key, body: { round, person: row.author } }),
      ...names.map(async (name) => {
        const { people } = (await send(name, "GET", `/v1/missions/games/${id}`)).body.missions;
        const wrong = people.find((person) => person.id !== row.author);
        return step(name, "pick", { round, person: wrong.id });
      }),
    ]);
    assert.ok(replies.every((reply) => reply.status === 200), JSON.stringify(replies.map((reply) => reply.body)));
    const open = (await call("GET", tvPath)).body.missions;
    assert.equal(open.phase, "reveal");
    assert.deepEqual([open.reveal.author.id, open.reveal.points, open.reveal.guessed.map((person) => person.name)], [row.author, 3, ["Света"]]);
    // Второе «Дальше» с прежним шагом ничего не пролистывает.
    assert.equal((await step("oleg", "next", { round, phase: "guess" })).body.missions.phase, "reveal");
    await step("oleg", "next", { round, phase: "reveal" });
  }
  const over = (await send("anna", "GET", `/v1/missions/games/${id}`)).body.missions;
  assert.equal(over.phase, "finished");
  assert.deepEqual(over.results.slice(0, 3).map((row) => [row.name, row.score, row.cupPoints]).sort(), [["Анна", 3, 6], ["Олег", 3, 6], ["Света", 2, null]]);
  assert.equal(over.failed.length, 2);
  const day = (await send("ivan", "GET", "/v1/day")).body.rows;
  assert.equal(day.find((row) => row.name === "Анна").gamePoints, 6);
  assert.equal((await send("ivan", "GET", "/v1/ceremony")).status, 200);
  assert.equal((await send("ivan", "POST", "/v1/missions/games")).body.error, "missions_played");
  assert.equal((await send("ivan", "GET", "/v1/games")).body.missions.played, true);

  // Телевизор показывает ту игру, которую собрали последней.
  const bluff = (await send("ivan", "POST", "/v1/bluff", {})).body.bluff;
  const tv = (await call("GET", tvPath)).body;
  assert.deepEqual([tv.missions, tv.bluff.id], [null, bluff.id]);
  assert.equal((await call("GET", `/play/${bluff.code}/state`)).body.bluff.id, bluff.id, "код «Блефа» идёт к «Блефу»");
  await send("ivan", "POST", `/v1/bluff/${bluff.id}/finish`, {});
});

test("брошенный сбор игрой не считается; завтра в полдень остаются только места", options, async () => {
  await db.query("delete from games where kind = 'missions' and jsonb_array_length(results) = 0");
  await db.query("update games set day = day - 2; ");
  await db.query("update missions set day = day - 2");
  await db.query("update mission_days set day = day - 2");
  await db.query("update cups set starts_on = starts_on - 2");
  await server.app.locals.missions.sweep(); // раздаёт сегодняшние и стирает прошлые
  const left = (await db.query("select to_char(day, 'YYYY-MM-DD') as day, count(*)::int as count from missions group by day")).rows;
  assert.deepEqual(left, [{ day: cupDate(), count: 5 }]);
  const old = (await db.query("select state, code, results from games where kind = 'missions'")).rows[0];
  assert.deepEqual([old.state, old.code, old.results.length], [null, null, 5]);
  const days = (await db.query("select tasks from mission_days order by day")).rows.map((row) => row.tasks);
  assert.equal(days[0].length, 5, "четыре задания и одна замена");
  assert.ok(days[1].every((task) => !days[0].includes(task)), "вчерашние не повторяются");

  const lobby = (await send("ivan", "POST", "/v1/missions/games")).body.missions;
  await timeout(lobby.id);
  await server.app.locals.missions.sweep();
  assert.equal((await send("ivan", "GET", "/v1/games")).body.missions.played, false);
  assert.equal((await mission("ivan")).closed, false);
});

test("ребёнок: с телефоном играет как все, без телефона только назван", options, async () => {
  const kid = (await send("ivan", "POST", "/v1/profile/kids", { name: "Соня", consent: true })).body;
  assert.ok(JSON.stringify(kid).includes("Соня"), JSON.stringify(kid));
  const child = (await db.query("select p.id from participants p where p.name = 'Соня'")).rows[0].id;
  const again = async () => {
    await db.query("delete from missions where day = $1", [cupDate()]);
    await db.query("delete from mission_days where day = $1", [cupDate()]);
    await mission("ivan");
    return (await db.query("select participant_id, target_id from missions where day = $1", [cupDate()])).rows;
  };
  let rows = await again();
  assert.equal(rows.length, 5);
  assert.ok(!rows.some((row) => row.participant_id === child));
  assert.ok(rows.some((row) => row.target_id === child));
  await db.query("insert into rider_keys (rider_id, key_hash) select rider_id, 'kid-test' from participants where id = $1", [child]);
  rows = await again();
  assert.ok(rows.some((row) => row.participant_id === child));
});

test("удаление профиля: своё задание стёрто, в чужом другое имя, в партии имени нет", options, async () => {
  const id = (await send("anna", "POST", "/v1/missions/games")).body.missions.id;
  await db.query("update missions set target_id = $1 where participant_id = $2", [who.anna.me.id, who.oleg.me.id]);
  assert.equal((await send("anna", "DELETE", "/v1/profile")).status, 200);
  assert.equal((await db.query("select count(*)::int as count from missions where participant_id = $1", [who.anna.me.id])).rows[0].count, 0);
  assert.ok(!/Анна|Удалён/.test((await mission("oleg")).text));
  assert.ok(!JSON.stringify((await db.query("select state from games where id = $1", [id])).rows[0].state).includes("Анна"));
  await send("ivan", "POST", `/v1/missions/games/${id}/finish`, {});
});

test("кубок без дат и день вне кубка: заданий нет", options, async () => {
  const plain = (await call("POST", "/v1/cups", { body: { cupName: "Без дат", name: "Иван" } })).body;
  for (const name of ["Олег", "Анна", "Юля"]) await call("POST", "/v1/join", { body: { code: plain.cup.code, name } });
  assert.equal((await call("GET", "/v1/missions", { token: plain.token })).body.mission, null);
});

test("миграция 018: повтор ничего не меняет, откат оставляет очки", options, async () => {
  const sql = (path) => readFileSync(new URL(`../db/${path}/018-missions.sql`, import.meta.url), "utf8");
  await db.query(sql("migrations"));
  await db.query(sql("rollback"));
  assert.equal((await db.query("select count(*)::int as count from games where kind = 'missions'")).rows[0].count, 0);
  assert.equal((await db.query("select (results -> 0 ->> 'points')::int as points from games where jsonb_array_length(results) = 5")).rows[0].points, 6);
  assert.equal((await db.query("select to_regclass('missions') as found")).rows[0].found, null);
  await migrate(db, () => {});
});

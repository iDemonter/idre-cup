// «Блеф»: ход игры без базы, странные моменты дня и полная партия через API с участниками, гостем и телевизором.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { advance, bestLie, createState, cupResults, finish, forgetPlayer, join, ranking, sameAnswer, setLie, setPick, setTruth, skip, start, tidy, view } from "../src/bluff.js";
import { migrate } from "../src/migrate.js";
import { dayMoments, findDetour, findStops, longestSeries, slowestPass } from "../src/moments.js";
import { cupDate, freshDb, noonOf, options, startServer, trailRide } from "./support.js";

const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8")).evening.bluff;
const offer = (name) => [
  { source: "day", own: `Вопрос ${name} о себе?`, shown: `Вопрос: {name} (${name}-1)?` },
  { source: "about", key: `k-${name}`, own: `Другой вопрос ${name}?`, shown: "Другой: {name}?" },
];

/** Партия: Иван (ведущий), Олег, Анна и гостья Света. truths — кто написал правду. */
function game(truths = { ivan: "Чинил крепление" }) {
  const state = createState({ hostId: "ivan", now: 0, rules });
  for (const [id, name, guest] of [["ivan", "Иван", false], ["oleg", "Олег", false], ["anna", "Анна", false], ["g-1", "Света", true]]) {
    join(state, { id, name, guest }, offer(name), rules);
  }
  for (const [id, text] of Object.entries(truths)) setTruth(state, id, { text }, rules);
  return state;
}
const optionOf = (state, text) => state.rounds[state.round].options.find((option) => option.text === text).id;
const code = (work) => {
  try {
    work();
  } catch (error) {
    return error.code;
  }
  return null;
};

test("ответ приводится к одному виду, правда узнаётся с опечаткой и в другом порядке слов", () => {
  assert.equal(tidy("  пил   кофе. ", 60), "Пил кофе");
  assert.equal(tidy("ждал…", 60), "Ждал…");
  assert.equal(code(() => tidy(" ?! ", 60)), "bad_answer");
  assert.equal(code(() => tidy("а".repeat(61), 60)), "bad_answer");
  assert.ok(sameAnswer("Чинил крепление", "крепление чинил!"));
  assert.ok(sameAnswer("Ждал Олега у подъёмника", "ждал олега у подьемника"));
  assert.ok(!sameAnswer("Пил кофе", "Пил какао"));
  assert.ok(!sameAnswer("Упал 12 раз подряд за утро", "Упал 13 раз подряд за утро"));
});

test("перед игрой: другой вопрос, отказ и условия начала", () => {
  const state = game({});
  assert.equal(code(() => start(state, 1, rules)), "no_truth");
  setTruth(state, "ivan", { another: true }, rules);
  assert.equal(view(state, "ivan", 1, rules).mine.question, "Другой вопрос Иван?");
  assert.equal(view(state, "ivan", 1, rules).mine.shown, "Другой: Иван?");
  setTruth(state, "oleg", { skip: true }, rules);
  assert.equal(view(state, null, 1, rules).players[1].ready, true, "отказ — тоже готов");
  assert.equal(code(() => join(state, { id: "x", name: "света", guest: true }, [], rules)), "name_taken");
  const small = createState({ hostId: "ivan", now: 0, rules });
  join(small, { id: "ivan", name: "Иван", guest: false }, offer("Иван"), rules);
  setTruth(small, "ivan", { text: "Да" }, rules);
  assert.equal(code(() => start(small, 1, rules)), "few_players");
  // Чужой вопрос до ответа не видит никто: ни в сборе, ни на телевизоре.
  for (const id of ["anna", null]) assert.ok(!JSON.stringify(view(state, id, 1, rules)).includes("Вопрос Иван"));
  // Сбор, который не начали, закрывается сам.
  assert.equal(advance(state, rules.lobbyMinutes * 60 + 1, rules), true);
  assert.equal(state.phase, "finished");
  assert.deepEqual(ranking(state), []);
});

test("вопрос целиком: ложь, выбор, раскрытие по одному и очки", () => {
  const state = game();
  start(state, 10, rules);
  assert.equal(state.phase, "lie");
  assert.equal(code(() => setLie(state, "ivan", { round: 0, text: "Спал" }, rules)), "hero_waits");
  assert.equal(code(() => setLie(state, "oleg", { round: 0, text: "крепление чинил" }, rules)), "too_close");
  assert.equal(code(() => setLie(state, "oleg", { round: 1, text: "Спал" }, rules)), "round_closed");
  setLie(state, "oleg", { round: 0, text: "спал в кафе" }, rules);
  setLie(state, "anna", { round: 0, text: "Искал палку" }, rules);
  assert.equal(advance(state, 20, rules), false, "ждём Свету");
  setLie(state, "g-1", { round: 0, text: "Спал в кафе." }, rules);
  assert.equal(advance(state, 21, rules), true, "все ответили — дальше сразу");
  assert.equal(state.phase, "pick");

  // Одинаковая ложь сложена, правду ничто не отличает.
  const seen = view(state, "anna", 21, rules);
  assert.deepEqual(seen.options.map((option) => option.text).sort(), ["Искал палку", "Спал в кафе", "Чинил крепление"]);
  assert.deepEqual(Object.keys(seen.options[0]).sort(), ["id", "own", "text"]);
  assert.equal(seen.truth, undefined);
  assert.equal(view(state, "ivan", 21, rules).truth, "Чинил крепление", "герой видит свою правду");
  assert.equal(code(() => setPick(state, "anna", { round: 0, option: optionOf(state, "Искал палку") })), "own_answer");
  assert.equal(code(() => setPick(state, "ivan", { round: 0, option: 1 })), "hero_waits");

  setPick(state, "anna", { round: 0, option: optionOf(state, "Чинил крепление") });
  setPick(state, "anna", { round: 0, option: optionOf(state, "Спал в кафе") }); // передумала
  setPick(state, "oleg", { round: 0, option: optionOf(state, "Чинил крепление") });
  setPick(state, "g-1", { round: 0, option: optionOf(state, "Искал палку") });
  advance(state, 30, rules);
  assert.equal(state.phase, "reveal");

  // Две лжи, на которые попались, потом правда. До правды счёт и итог вопроса скрыты.
  assert.equal(state.rounds[0].steps.length, 3);
  let tv = view(state, null, 30, rules);
  assert.equal(tv.reveal.items.length, 1);
  assert.equal(tv.reveal.items[0].truth, false);
  assert.ok(tv.players.every((player) => player.score === 0));
  assert.ok(!JSON.stringify(view(state, "anna", 30, rules)).includes('"truth":true'));
  advance(state, 30 + rules.revealSeconds, rules);
  advance(state, 30 + rules.revealSeconds * 2, rules);
  tv = view(state, null, 30 + rules.revealSeconds * 2, rules);
  assert.equal(tv.reveal.last, true);
  assert.equal(tv.reveal.items[0].text, "Чинил крепление");
  // Олег: правда 2 + обманул Анну 1. Света: та же ложь, 1. Анна: обманула Свету, 1. Иван: двое не нашли, 2.
  assert.deepEqual(Object.fromEntries(tv.players.map((player) => [player.id, player.score])), { ivan: 2, oleg: 3, anna: 1, "g-1": 1 });
  assert.deepEqual(view(state, "oleg", 50, rules).gain, { points: 3, found: true, picked: optionOf(state, "Чинил крепление") });

  advance(state, 1000, rules);
  assert.equal(state.phase, "finished");
  assert.deepEqual(ranking(state).map((row) => [row.id, row.place]), [["oleg", 1], ["ivan", 2], ["anna", 3], ["g-1", 3]]);
  assert.equal(bestLie(state).count, 1);
  // В кубок идут только участники, места — между собой.
  assert.deepEqual(cupResults(state, [6, 4, 2, 1], true).map((row) => [row.id, row.points]), [["oleg", 6], ["ivan", 4], ["anna", 2]]);
  assert.ok(cupResults(state, [6, 4, 2, 1], false).every((row) => row.points === 0));
});

test("никто не ответил: раскрытие без очков, ушедших дальше не ждут", () => {
  const state = game({ ivan: "Чинил крепление", oleg: "Спал" });
  start(state, 0, rules);
  advance(state, rules.lieSeconds, rules);
  assert.equal(state.phase, "reveal");
  assert.equal(state.rounds[0].scored, false);
  const second = state.rounds[1].hero;
  advance(state, rules.lieSeconds + rules.truthSeconds, rules);
  assert.equal(state.round, 1);
  // Ответил один вернувшийся — остальных, кто пропустил прошлый вопрос, не ждём. Герой прошлого вопроса ушедшим не считается.
  const writers = state.players.filter((player) => player.id !== second);
  const wait = writers.filter((player) => !player.away);
  assert.deepEqual(wait.map((player) => player.id), [state.rounds[0].hero]);
  setLie(state, wait[0].id, { round: 1, text: "Летал" }, rules);
  advance(state, state.endsAt - 5, rules);
  assert.equal(state.phase, "pick");
  // Автору единственной лжи выбирать не из чего: осталась бы только правда.
  assert.equal(view(state, wait[0].id, 0, rules).canPick, false);
  finish(state, 500);
  assert.equal(view(state, null, 500, rules).phase, "finished");
});

test("пропуск вопроса, опоздавший и стирание человека", () => {
  const state = game({ ivan: "Чинил крепление", oleg: "Спал в гондоле" });
  start(state, 0, rules);
  join(state, { id: "g-2", name: "Борис", guest: true }, offer("Борис"), rules);
  assert.equal(state.players.at(-1).offers.length, 0, "вопроса про опоздавшего не будет");
  skip(state, 5, rules);
  assert.equal(state.round, 1);
  assert.equal(state.phase, "lie");
  assert.equal(forgetPlayer(state, "ivan", "Удалён"), true);
  const text = JSON.stringify(state);
  assert.ok(!text.includes("Чинил крепление") && !text.includes('"Иван"') && !text.includes("Иван-1"), text);
  skip(state, 6, rules);
  assert.equal(state.phase, "finished");
});

test("моменты дня: остановка, крюк, серия и медленная трасса", () => {
  const at = (t, north, east = 0) => ({ t, lat: 61.89 + north / 111_320, lon: 12.85 + east / 52_456 });
  const points = [...Array(60).keys()].map((index) => at(index * 10, index * 30)); // едет 10 минут
  points.push(...[...Array(120).keys()].map((index) => at(600 + index * 20, 1800, index % 2 ? 10 : 0))); // стоит 40
  const stops = findStops(points, rules.moments.stop);
  assert.equal(stops.length, 1);
  assert.ok(Math.abs(stops[0].seconds - 2400) < 60, String(stops[0].seconds));

  const others = [points, points].map((list) => list.map((point) => ({ ...point, lon: point.lon + 2000 / 52_456 })));
  assert.ok(findDetour(points, others, rules.moments.detour).seconds > 2500);
  assert.equal(findDetour(points, others.slice(1), rules.moments.detour), null, "один другой — ещё не «все»");
  assert.equal(findDetour(points, [points, others[0]], rules.moments.detour), null, "рядом хоть кто-то есть");

  const runs = [1, 1, 2, 1, 1, 1, 1].map((number, index) => ({ number, start: index * 600, seconds: index === 6 ? 600 : 100 }));
  assert.deepEqual(longestSeries(runs, 4), { number: 1, times: 4 });
  assert.equal(longestSeries(runs, 5), null);
  assert.deepEqual(slowestPass(runs, runs, rules.moments.slow), { number: 1, start: 3600, seconds: 600, usual: 100 });

  const moments = dayMoments(
    { points, trailRuns: runs, from: 0, to: 4000, others, everyone: runs },
    { rules: rules.moments, timezone: "Europe/Stockholm", placeOf: () => "Solbacken", trailName: () => "Solbacken" },
  );
  assert.deepEqual(moments.map((moment) => moment.kind), ["stop", "slow", "detour", "series"]);
  assert.equal(moments[0].own, "В 01:10 вы 40 минут стояли у трассы «Solbacken». Что вы делали?");
  assert.equal(moments[0].shown, "01:10, трасса «Solbacken». {name} стоит здесь 40 минут. Что происходит?");
  assert.ok(moments.every((moment) => moment.shown.includes("{name}") && !moment.own.includes("{name}")));
});

test("вопросы «о вас»: имя подставляется, id разные", () => {
  const { questions } = JSON.parse(readFileSync(new URL("../config/bluff.json", import.meta.url), "utf8"));
  assert.ok(questions.length >= 30);
  assert.equal(new Set(questions.map((item) => item.id)).size, questions.length);
  for (const item of questions) {
    assert.ok(item.shown.includes("{name}") && !item.own.includes("{name}"), item.id);
    assert.ok(item.own.endsWith("?") && item.shown.length <= 110, item.id);
  }
});

// --- Полная партия через API.

let db;
let server;
let call;
const people = {};

before(async () => {
  if (options.skip) return;
  db = await freshDb("bluff_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
  people.ivan = (await call("POST", "/v1/cups", { body: { cupName: "Кубок", name: "Иван", startsOn: cupDate() } })).body;
  for (const [key, name] of [["oleg", "Олег"], ["anna", "Анна"]]) people[key] = (await call("POST", "/v1/join", { body: { code: people.ivan.cup.code, name } })).body;
});
after(async () => {
  server?.close();
  await db?.end();
});

const member = (who, step, body, id) => call(body === undefined && !["join", "start", "next", "finish"].includes(step) ? "GET" : "POST", `/v1/bluff${id ? `/${id}` : ""}${step ? `/${step}` : ""}`, { token: people[who].token, body: body ?? {} });
const read = (who, id) => call("GET", `/v1/bluff/${id}`, { token: people[who].token });
/** Время фазы вышло: сдвигаем её конец в прошлое. */
const timeout = (id) => db.query("update games set state = jsonb_set(state, '{endsAt}', to_jsonb(extract(epoch from now())::float8 - 0.01)) where id = $1", [id]);

test("партия через API: приложение, гость, телевизор, очки кубка и вторая партия", options, async () => {
  // Олег сорок минут стоял между двумя спусками: вопрос о дне достаётся ему одному.
  const noon = noonOf(cupDate());
  const first = trailRide(28, noon - 7200, 12);
  const [endT, lat, lon] = first.at(-1);
  const pause = Array.from({ length: 80 }, (_, index) => [endT + 30 + index * 30, lat, lon, 680, 0, 5]);
  await call("POST", "/v1/tracks", { token: people.oleg.token, body: { points: [...first, ...pause, ...trailRide(28, endT + 2700, 12)] } });

  const made = await call("POST", "/v1/bluff", { token: people.oleg.token, body: {} });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const { id, code: gameCode } = made.body.bluff;
  assert.equal(made.body.bluff.canManage, true, "собрать может не только админ");
  assert.equal(made.body.bluff.mine.source, "day");
  assert.match(made.body.bluff.mine.question, /^В \d\d:\d\d вы 40 минут стояли/);
  assert.notEqual(gameCode, people.ivan.cup.code);

  // Одна игра одновременно, старые сборки «Блеф» в списке не видят.
  assert.equal((await call("POST", "/v1/games", { token: people.ivan.token, body: { kind: "quiz" } })).body.error, "game_busy");
  assert.equal((await call("POST", "/v1/bluff", { token: people.anna.token, body: {} })).body.error, "game_busy");
  const list = (await call("GET", "/v1/games", { token: people.anna.token })).body;
  assert.deepEqual(list.games, []);
  assert.deepEqual([list.bluff.id, list.bluff.joined, list.bluff.players, list.bluff.host], [id, false, 1, "Олег"]);

  assert.equal((await member("anna", "truth", { text: "Да" }, id)).body.error, "not_in_game");
  for (const who of ["ivan", "anna"]) assert.equal((await member(who, "join", {}, id)).status, 200);

  // Гость: занятое имя, вход, свой ключ.
  assert.equal((await call("POST", `/play/${gameCode}/join`, { body: { name: "анна" } })).body.error, "name_taken");
  const guest = await call("POST", `/play/${gameCode.toLowerCase()}/join`, { body: { name: "Света" } });
  assert.equal(guest.status, 201);
  const key = guest.body.key;
  assert.equal(guest.body.bluff.mine.source, "about");
  assert.equal((await call("POST", `/play/${gameCode}/truth`, { body: { text: "Да" } })).body.error, "no_guest");
  assert.equal((await call("GET", "/play/ZZZZZ/state")).body.error, "no_game");
  assert.ok(!JSON.stringify(guest.body.bluff).includes("keyHash"));

  await member("oleg", "truth", { text: "ел суп" }, id);
  await member("anna", "truth", { skip: true }, id);
  await member("ivan", "truth", { skip: true }, id);
  assert.equal((await member("anna", "start", {}, id)).body.error, "host_only");
  const started = (await member("ivan", "start", {}, id)).body.bluff; // админ тоже может
  assert.deepEqual([started.phase, started.rounds, started.question.heroName], ["lie", 1, "Олег"]);
  assert.match(started.question.text, /Олег стоит здесь 40 минут/);

  // Правды нет ни у кого, кроме героя: ни у игроков, ни у гостя, ни на телевизоре.
  const tvPath = `/tv/${people.ivan.cup.code}/state`;
  const eyes = async () => [(await read("anna", id)).body, (await call("GET", `/play/${gameCode}/state`, { token: key })).body, (await call("GET", tvPath)).body];
  for (const seen of await eyes()) assert.ok(!JSON.stringify(seen).includes("Ел суп"));
  assert.equal((await member("anna", "lie", { round: 0, text: "Суп ел!" }, id)).body.error, "too_close");

  // Ответы приходят одновременно: ни один не теряется.
  const lies = await Promise.all([
    member("anna", "lie", { round: 0, text: "Спал" }, id),
    member("ivan", "lie", { round: 0, text: "Ждал Анну" }, id),
    call("POST", `/play/${gameCode}/lie`, { token: key, body: { round: 0, text: "<b>Пел</b>" } }),
  ]);
  assert.deepEqual(lies.map((item) => item.status), [200, 200, 200]);
  const pick = (await read("anna", id)).body.bluff;
  assert.equal(pick.phase, "pick");
  assert.equal(pick.options.length, 4);
  for (const seen of await eyes()) assert.ok(!JSON.stringify(seen).includes('"truth"'));
  const option = (text) => pick.options.find((item) => item.text === text).id;
  await member("anna", "pick", { round: 0, option: option("Ел суп") }, id);
  await member("ivan", "pick", { round: 0, option: option("Спал") }, id);
  const last = await call("POST", `/play/${gameCode}/pick`, { token: key, body: { round: 0, option: option("Спал") } });
  assert.equal(last.body.bluff.phase, "reveal");
  assert.equal((await call("GET", tvPath)).body.bluff.reveal.items[0].text, "Спал");

  await timeout(id);
  const truth = (await call("GET", tvPath)).body.bluff;
  assert.equal(truth.reveal.last, true);
  await timeout(id);
  const over = (await read("anna", id)).body.bluff;
  assert.equal(over.phase, "finished");
  // Анна: правда 2 + двое поверили 2. Олег: двое ошиблись, 2. Иван и Света — 0.
  assert.deepEqual(over.results.map((row) => [row.name, row.score, row.cupPoints]).slice(0, 2), [["Анна", 4, 6], ["Олег", 2, 4]]);
  assert.equal(over.results.find((row) => row.name === "Света").cupPoints, null);
  assert.equal(over.bestLie.count, 2);
  const day = (await call("GET", "/v1/day", { token: people.ivan.token })).body.rows;
  assert.equal(day.find((row) => row.name === "Анна").gamePoints, 6);
  assert.equal((await call("GET", "/v1/ceremony", { token: people.ivan.token })).status, 200);

  // «Ещё раз»: тот же код, гость уже внутри, очков в кубок больше нет.
  const again = await call("POST", "/v1/bluff", { token: people.anna.token, body: { again: id } });
  assert.equal(again.status, 201);
  assert.equal(again.body.bluff.code, gameCode);
  assert.deepEqual(again.body.bluff.players.map((player) => player.name), ["Света", "Анна"]);
  assert.equal((await read("ivan", id)).body.bluff.next, again.body.bluff.id);
  const joined = await call("POST", "/v1/bluff", { token: people.ivan.token, body: { again: id } });
  assert.equal(joined.body.bluff.id, again.body.bluff.id, "второе «Ещё раз» — вход в ту же партию");
  const second = again.body.bluff.id;
  assert.equal((await call("GET", `/play/${gameCode}/state`, { token: key })).body.bluff.me.name, "Света");
  await call("POST", `/play/${gameCode}/truth`, { token: key, body: { text: "Танцевала" } });
  await member("anna", "start", {}, second);
  await member("anna", "lie", { round: 0, text: "Пела" }, second);
  await member("ivan", "lie", { round: 0, text: "Спала" }, second);
  const options2 = (await read("anna", second)).body.bluff.options;
  await member("anna", "pick", { round: 0, option: options2.find((item) => item.text === "Танцевала").id }, second);
  await member("ivan", "pick", { round: 0, option: options2.find((item) => item.text === "Пела").id }, second);
  // Повторное нажатие «Дальше» с прежним шагом ничего не пролистывает.
  const state = (await read("anna", second)).body.bluff;
  assert.equal(state.phase, "reveal");
  assert.equal((await member("anna", "next", { round: 0, phase: "lie" }, second)).body.bluff.phase, "reveal");
  const end = (await member("anna", "finish", {}, second)).body.bluff;
  assert.deepEqual([end.phase, end.counted], ["finished", false]);
  assert.equal((await call("GET", "/v1/day", { token: people.ivan.token })).body.rows.find((row) => row.name === "Анна").gamePoints, 6);

  // Страницы и QR.
  const page = await fetch(`${server.base}/play/${gameCode}`);
  assert.match(await page.text(), /Как вас зовут/);
  const qr = await fetch(`${server.base}/play/${gameCode}/qr.svg`);
  assert.equal(qr.headers.get("content-type").split(";")[0], "image/svg+xml");
  assert.match(await qr.text(), /^<svg/);

  // Викторина после «Блефа» занимает телевизор.
  assert.equal((await call("POST", "/v1/games", { token: people.ivan.token, body: { kind: "quiz" } })).status, 201);
  const tv = (await call("GET", tvPath)).body;
  assert.equal(tv.bluff, null);
  assert.equal(tv.quiz.phase, "intro");
});

test("уборка: брошенный сбор закрывается, вчерашние ответы стираются, очки остаются", options, async () => {
  await db.query("update games set status = 'finished', results = '[]' where kind = 'quiz'");
  const id = (await call("POST", "/v1/bluff", { token: people.ivan.token, body: {} })).body.bluff.id;
  await timeout(id);
  await server.app.locals.bluff.sweep();
  assert.equal((await db.query("select status from games where id = $1", [id])).rows[0].status, "finished");
  await db.query("update games set day = day - 2 where kind = 'bluff'");
  assert.equal(await server.app.locals.bluff.sweep(), 3);
  const rows = (await db.query("select state, code, results from games where kind = 'bluff' order by created_at")).rows;
  assert.ok(rows.every((row) => row.state === null && row.code === null));
  assert.equal(rows[0].results[0].points, 6);
  const old = (await db.query("select id from games where kind = 'bluff' order by created_at limit 1")).rows[0].id;
  assert.deepEqual((await read("ivan", old)).body.bluff.results.map((row) => row.name), ["Анна", "Олег", "Иван"]);
  assert.equal((await member("ivan", "lie", { round: 0, text: "Да" }, old)).body.error, "game_closed");
});

test("удаление профиля стирает имя и ответы из партии", options, async () => {
  const made = (await call("POST", "/v1/bluff", { token: people.anna.token, body: {} })).body.bluff;
  await member("anna", "truth", { text: "Тайна Анны" }, made.id);
  assert.equal((await call("DELETE", "/v1/profile", { token: people.anna.token })).status, 200);
  const state = JSON.stringify((await db.query("select state from games where id = $1", [made.id])).rows[0].state);
  assert.ok(!state.includes("Тайна") && !state.includes('"Анна"'), state);
});

test("миграция 016: повтор ничего не меняет, откат оставляет очки", options, async () => {
  await db.query(readFileSync(new URL("../db/migrations/016-bluff.sql", import.meta.url), "utf8"));
  const before = (await db.query("select count(*)::int as count from games where kind = 'bluff' and status = 'finished'")).rows[0].count;
  assert.ok(before >= 3);
  await db.query(readFileSync(new URL("../db/rollback/016-bluff.sql", import.meta.url), "utf8"));
  const kinds = (await db.query("select kind, count(*)::int as count from games group by kind")).rows;
  assert.deepEqual(kinds.map((row) => row.kind), ["quiz"]);
  assert.equal((await db.query("select results -> 0 ->> 'points' as points from games order by created_at limit 1")).rows[0].points, "6");
  await migrate(db, () => {});
});

// Генеральная репетиция поездки: три дня кубка на временном сервере, от группы из 16 человек до сохранённого итога.
//   node tools/rehearsal.js        (нужен Docker, занимает около минуты)
// Стенд поднимается сам и удаляется в конце (rehearsal-kit.js); рабочий сервер не участвует. Часы стенда переводятся,
// поэтому кубок идёт 3–5 января 2027 года. Нагрузка на полных днях — отдельно: tools/rehearsal-load.js.
//
// Первый день проживают две одинаковые группы. В одной часть телефонов весь день без связи и отдаёт трек вечером,
// в другой все на связи: очки должны совпасть. Каждый ответ сервера проверяется на лишнее: скорость детей, чужая
// группа, чужой план, ключи.

import { isDeepStrictEqual } from "node:util";
import { call, docker, openStand, pool, skiing, sleep, trailRide } from "./rehearsal-kit.js";

const GROWN = ["Иван", "Олег", "Анна", "Макс", "Юля", "Света", "Иван Б.", "Олег Б.", "Анна Б.", "Макс Б."];
const KIDS = { "Юля мл.": "Иван", "Света мл.": "Иван", "Иван мл.": "Анна", "Олег мл.": "Анна", "Анна мл.": "Олег", "Макс мл.": "Света" };
const NAMES = [...GROWN, ...Object.keys(KIDS)];
const DATES = ["2027-01-03", "2027-01-04", "2027-01-05"];
const SECRET_PLACE = "Домик, который видит только Иван";
/** Время по часам Idre: день поездки (1 — первый день кубка) и «чч:мм». */
const at = (day, clock) => {
  const [hours, minutes] = clock.split(":").map(Number);
  return Date.parse("2027-01-02T00:00:00+01:00") / 1000 + day * 86_400 + hours * 3600 + minutes * 60;
};

const began = Date.now();
const problems = [];
const say = (text) => console.log(`${String(Math.round((Date.now() - began) / 1000)).padStart(3)} с  ${text}`);
const check = (title, ok, details = "") => {
  if (!ok) problems.push(title);
  say(`${ok ? "✓" : "✗ НЕ ТАК:"} ${title}${details && (!ok || typeof details === "string") ? ` — ${typeof details === "string" ? details : JSON.stringify(details).slice(0, 900)}` : ""}`);
};
/** Чем отличаются два ответа: путь и оба значения, не больше шести. */
function difference(a, b, path = "", found = []) {
  if (found.length >= 6 || isDeepStrictEqual(a, b)) return found;
  const plain = (value) => value && typeof value === "object";
  if (!plain(a) || !plain(b)) found.push(`${path || "значение"}: ${JSON.stringify(a)} вместо ${JSON.stringify(b)}`);
  else for (const key of new Set([...Object.keys(a), ...Object.keys(b)])) difference(a[key], b[key], `${path}.${key}`, found);
  return found;
}
const same = (title, actual, expected) => {
  const found = difference(actual, expected);
  check(title, found.length === 0, found.join("; "));
};

const stand = await openStand({ fakeClock: true });
let server;
const api = (method, path, options) => call(server.base, method, path, options);
async function must(method, path, options, status = null) {
  const reply = await api(method, path, options);
  if (status ? reply.status !== status : reply.status >= 300) throw new Error(`${method} ${path}: ${reply.status} ${JSON.stringify(reply.body).slice(0, 300)}`);
  return reply.body;
}

// --- Что не должно утечь: каждый ответ проходит здесь.
let seen = 0;
const leaks = new Set();
function inspect(crew, who, path, body) {
  seen += 1;
  const leak = (what) => leaks.add(`${path.replace(/[0-9a-f-]{36}/g, ":id")} (${who.kid ? "ребёнок" : "взрослый"}): ${what}`);
  const text = JSON.stringify(body);
  for (const word of ["rider_id", "key_hash", "keyHash", "device_token", "restore_code", "guardian", ...crews.flatMap((item) => NAMES.map((name) => item.phones[name].token))]) {
    if (text.includes(word)) leak(`в ответе есть ${word.slice(0, 14)}`);
  }
  if (who.name !== "Иван" && text.includes(SECRET_PLACE)) leak("чужой личный план");
  for (const other of crews) {
    if (other === crew) continue;
    if (text.includes(other.group) || text.includes(other.code) || NAMES.some((name) => text.includes(other.phones[name].id))) leak("данные другой группы");
  }
  if (path.startsWith("/v1/profile")) return; // свои настоящие цифры ребёнок получает только здесь
  const kid = (value) => value && (value.name in KIDS || Object.keys(KIDS).some((name) => crew.phones[name].id === value.id));
  const walk = (value) => {
    if (!value || typeof value !== "object") return;
    if (!Array.isArray(value) && kid(value)) {
      for (const field of ["topSpeed", "speedPoints", "speedPlace", "crowns", "crownPoints", "raceWins", "racePoints"]) {
        if (typeof value[field] === "number" && value[field] !== 0) leak(`у ребёнка ${field} = ${value[field]}`);
      }
      if (value.kind === "slow") leak("ребёнок — «Тихоход»");
    }
    for (const field of ["fastest", "holder", "leader"]) if (kid(value[field]) || value[field] in KIDS) leak(`ребёнок в поле ${field}`);
    if (["best", "hunt"].includes(value.kind) && (value.entries ?? value.awards ?? []).some(kid)) leak(`ребёнок в событии ${value.kind}`);
    if (["race", "speed"].includes(value.kind) && (kid(value.challenger) || kid(value.opponent))) leak(`ребёнок в дуэли ${value.kind}`);
    Object.values(value).forEach(walk);
  };
  walk(body);
}
async function look(crew, name, path) {
  const who = crew.phones[name];
  const body = await must("GET", path, { token: who.token });
  inspect(crew, who, path, body);
  return body;
}

// --- Группа из 16 человек.
const crews = [];
async function gather(title) {
  const crew = { title, phones: {}, group: "", code: "", cup: "" };
  for (const name of GROWN) {
    const made = await must("POST", "/v1/profile", { body: { name } });
    crew.phones[name] = { name, kid: false, token: made.token, points: [], sent: 0, online: true };
  }
  const token = crew.phones["Иван"].token;
  const group = (await must("POST", "/v1/groups", { token, body: { name: title } })).group;
  Object.assign(crew, { group: group.id, code: group.code });
  for (const name of GROWN.slice(1)) await must("POST", "/v1/groups/join", { token: crew.phones[name].token, body: { code: crew.code } });
  for (const [name, adult] of Object.entries(KIDS)) {
    const { code } = await must("POST", "/v1/profile/kids", { token: crew.phones[adult].token, body: { name, consent: true } });
    const entered = await must("POST", "/v1/profile/restore", { body: { code, device: "Телефон ребёнка" } });
    crew.phones[name] = { name, kid: true, token: entered.token, points: [], sent: 0, online: true };
  }
  const made = await must("POST", `/v1/groups/${crew.group}/cups`, { token, body: { name: title, startsOn: DATES[0], days: 3, prize: "Ужин" } });
  crew.cup = made.cup.id;
  for (const person of (await must("GET", "/v1/me", { token })).participants) crew.phones[person.name].id = person.id;
  crews.push(crew);
  return crew;
}

// --- Телефон: как приложение, шлёт точки новее последней принятой пачками по 2000; не вышло — повторит потом.
let lostUploads = 0;
async function send(phone, { twice = false } = {}) {
  const now = stand.now();
  for (;;) {
    const batch = phone.points.filter((point) => point[0] > phone.sent && point[0] <= now).slice(0, 2000);
    if (batch.length === 0) return true;
    const post = () => api("POST", "/v1/tracks", { token: phone.token, body: { points: batch } }).catch(() => ({ status: 0 }));
    const [reply] = await Promise.all(twice ? [post(), post()] : [post()]);
    if (reply.status !== 200) {
      lostUploads += 1;
      return false;
    }
    phone.sent = batch.at(-1)[0];
  }
}
/** Время дошло до t: у кого есть связь, отправляет накопленное. */
async function tick(t, list = crews) {
  await stand.setTime(t);
  await pool(list.flatMap((crew) => Object.values(crew.phones)).filter((phone) => phone.online), 6, (phone) => send(phone));
}
/** Все телефоны группы одновременно спрашивают то, что спрашивает приложение. */
const askAll = (crew, paths, names = NAMES) => Promise.all(names.flatMap((name) => paths.map((path) => look(crew, name, path))));

const SCREENS = ["/v1/me", "/v1/day", "/v1/standings", "/v1/crowns", "/v1/duels", "/v1/events", "/v1/season", "/v1/live", "/v1/games"];

/** Сервер упал и поднялся: телефоны в это время шлют точки и повторяют. Возвращает, сколько секунд его не было. */
async function crash() {
  const phones = crews.flatMap((crew) => Object.values(crew.phones)).filter((phone) => phone.online);
  const upload = () => pool(phones, 16, (phone) => send(phone));
  const from = Date.now();
  await Promise.all([docker("kill", server.name), upload()]);
  await upload();
  await docker("start", server.name);
  await server.ready();
  return Math.round((Date.now() - from) / 100) / 10;
}

const byName = (rows) => new Map(rows.map((row) => [row.name, row]));
const sum = (values) => values.reduce((total, value) => total + value, 0);

/** Рейтинг дня складывается из своих частей, места стоят положенных очков, пары посчитаны верно. */
function audit(title, day, rules) {
  const wrong = [];
  const factor = day.multiplier;
  for (const row of day.rows) {
    const parts = ["speedPoints", "volumePoints", "crownPoints", "racePoints", "trainPoints", "duelPoints", "betPoints", "eventPoints", "gamePoints", "pairPoints"];
    if (row.points !== sum(parts.map((part) => row[part] ?? 0))) wrong.push(`${row.name}: сумма`);
    if (row.speedPoints !== (row.speedPlace ? (rules.day.speedPoints[row.speedPlace - 1] ?? 0) * factor : 0)) wrong.push(`${row.name}: скорость`);
    if (row.volumePoints !== (row.volumePlace ? (rules.day.volumePoints[row.volumePlace - 1] ?? 0) * factor : 0)) wrong.push(`${row.name}: объём`);
    if (row.crownPoints !== row.crowns * rules.crowns.pointsPerCrownAtDayEnd * factor) wrong.push(`${row.name}: короны`);
    if (row.kid && (row.speedPlace !== null || row.speedPoints + row.crownPoints + row.racePoints !== 0)) wrong.push(`${row.name}: очки за скорость или время`);
  }
  const grown = day.rows.filter((row) => !row.kid && row.runs > 0).sort((a, b) => b.topSpeed - a.topSpeed);
  if (grown.length > 0 && grown[0].speedPlace !== 1) wrong.push("первое место по скорости не у самого быстрого взрослого");
  if (sum(day.rows.map((row) => row.duelPoints)) !== 0) wrong.push("дуэли: сумма не ноль");
  if (day.pairs) {
    const people = byName(day.rows);
    if (new Set(day.pairs.flatMap((pair) => pair.names)).size !== NAMES.length) wrong.push("пары: не все");
    for (const pair of day.pairs) {
      const own = sum(pair.names.map((name) => people.get(name).points - people.get(name).pairPoints));
      if (pair.score !== own * (pair.names.length === 1 ? 2 : 1)) wrong.push(`пара ${pair.names.join(" + ")}`);
    }
  }
  check(title, wrong.length === 0 && day.rows.length === NAMES.length, wrong);
}

/** Общий зачёт — сумма дней, а пропущенный день закрыт худшим из своих. */
function auditWeek(title, standings, days) {
  const wrong = [];
  for (const row of standings.rows) {
    const own = days.map((day) => byName(day.rows).get(row.name));
    const points = own.map((item) => item.points);
    const missed = own.findIndex((item, index) => item.runs === 0 && standings.dates[index] < standings.today);
    if (missed >= 0 && own.some((item) => item.runs > 0)) points[missed] = Math.min(...own.filter((item) => item.runs > 0).map((item) => item.points));
    if (row.points !== sum(points) || !isDeepStrictEqual(row.days, points)) wrong.push([row.name, row.days, points]);
  }
  check(title, wrong.length === 0, wrong);
}

const memberOf = (crew, name) => crew.phones[name].id;
const as = (crew, name) => ({ token: crew.phones[name].token });
async function duel(crew, from, to, body) {
  const made = await must("POST", "/v1/duels", { ...as(crew, from), body: { opponent: memberOf(crew, to), ...body } }, 201);
  await must("POST", `/v1/duels/${made.duel.id}/accept`, as(crew, to));
  return made.duel.id;
}
const settledDuel = async (crew, id) => {
  const item = (await look(crew, "Иван", "/v1/duels")).duels.find((other) => other.id === id);
  return { status: item.status, winner: NAMES.find((name) => memberOf(crew, name) === item.winner) ?? null };
};
/** Дуэли и события двух групп начинаются в один миг: иначе граница отрезка попадёт между разными точками трека. */
async function align(main, twin) {
  for (const table of ["duels", "events"]) {
    await stand.db().query(
      `update ${table} t set starts_at = m.starts_at, ends_at = m.ends_at from ${table} m
       where t.cup_id = $2 and m.cup_id = $1 and m.kind = t.kind and t.status = 'active' and m.status = 'active'`,
      [main.cup, twin.cup],
    );
  }
}
const event = (crew, kind) => must("POST", "/v1/events", { ...as(crew, "Иван"), body: { kind } }, 201);

try {
  // ================= Канун: группа, дети, кубок =================
  await stand.setTime(at(0, "18:00"));
  server = await stand.startServer({ env: { AUTO_EVENTS: "0" } });
  const rules = await must("GET", "/v1/config");
  const cup = await gather("Idre Cup 2027");
  await stand.setTime(at(0, "18:20")); // защита от перебора: 30 входов за 10 минут с одного адреса
  const twin = await gather("Те же на связи");
  await stand.db().query("insert into rider_plans (rider_id, plan) select rider_id, $2 from participants where id = $1", [
    memberOf(cup, "Иван"),
    { stay: { title: SECRET_PLACE, lat: 61.88, lon: 12.84, from: DATES[0], to: DATES[2] }, lessons: [] },
  ]);
  await askAll(cup, SCREENS);
  check("16 человек, 6 детей: группа, вход детей по коду, кубок 3–5 января", (await look(cup, "Иван", "/v1/me")).participants.length === 16);
  check("семнадцатому места нет", (await api("POST", "/v1/groups/join", { token: (await must("POST", "/v1/profile", { body: { name: "Гость" } })).token, body: { code: cup.code } })).body.error === "group_full");

  // Треки трёх дней. pace — темп человека; дни отличаются зерном. У детей темп не ниже: скорость не должна сказаться.
  const ride = (day, blocks) => {
    for (const [index, name] of NAMES.entries()) {
      const pace = 0.75 + ((index * 7) % 16) * 0.03;
      const points = blocks.flatMap(([from, to], block) => skiing({ seed: day * 100 + block * 20 + index, from: at(day, from), to: at(day, to), pace }));
      for (const crew of crews) crew.phones[name].points.push(...points);
    }
  };
  const planned = (day, name, trail, clock, plus, speed) => {
    for (const crew of crews) crew.phones[name].points.push(...trailRide(trail, at(day, clock) + plus, speed));
  };
  const order = () => crews.forEach((crew) => Object.values(crew.phones).forEach((phone) => phone.points.sort((a, b) => a[0] - b[0])));

  // ================= День 1: очки не зависят от связи =================
  ride(1, [["09:30", "10:50"], ["12:55", "13:50"]]);
  // Паровоз из пяти на 28-й: ребёнок быстрее всех, но корона и автогонки — взрослым.
  for (const [name, plus, speed] of [["Иван", 0, 15], ["Олег", 12, 13.5], ["Анна", 30, 12.5], ["Юля мл.", 45, 19], ["Макс", 50, 14]]) planned(1, name, 28, "11:20", plus, speed);
  for (const [name, plus, speed] of [["Макс", 0, 19], ["Анна Б.", 20, 16], ["Олег Б.", 300, 12]]) planned(1, name, 20, "11:35", plus, speed);
  order();
  const silent = ["Юля", "Анна Б.", "Олег мл."];
  for (const name of silent) cup.phones[name].online = false;

  await tick(at(1, "10:00"));
  await stand.setTime(at(1, "10:15"));
  const outage = await crash();
  await tick(at(1, "10:16"));
  check("сервер упал посреди дня: телефоны дослали своё сами", lostUploads > 0 && Object.values(twin.phones).every((phone) => phone.sent > at(1, "10:14")), `не было ${outage} с, оборвалось отправок ${lostUploads}`);
  for (const crew of crews) await event(crew, "best");
  await align(cup, twin);
  await tick(at(1, "10:50"));
  // Одну пачку телефон отправил дважды: ответ не дошёл. И ещё раз — всё заново, по одной.
  cup.phones["Олег"].sent = 0;
  await send(cup.phones["Олег"], { twice: true });
  const copies = await stand.db().query("select count(*)::int as count from track_points where rider_id = (select rider_id from participants where id = $1)", [memberOf(cup, "Олег")]);
  same("повторные пачки точек не добавили", copies.rows[0].count, cup.phones["Олег"].points.filter((point) => point[0] <= at(1, "10:50") + 60 && point[0] <= cup.phones["Олег"].sent).length);

  await tick(at(1, "11:10"));
  for (const crew of crews) await event(crew, "explore");
  const races = [];
  for (const crew of crews) {
    const id = await duel(crew, "Макс", "Олег Б.", { kind: "race", trail: 20, minutes: 60 });
    races.push(id);
    await must("POST", `/v1/duels/${id}/bet`, { ...as(crew, "Света мл."), body: { pick: memberOf(crew, "Макс") } });
    await must("POST", `/v1/duels/${id}/bet`, { ...as(crew, "Анна"), body: { pick: memberOf(crew, "Олег Б.") } });
  }
  await align(cup, twin);
  cup.phones["Макс"].online = false; // принял вызов и остался без связи до вечера
  const kidDuels = [
    await api("POST", "/v1/duels", { ...as(cup, "Света"), body: { opponent: memberOf(cup, "Юля мл."), kind: "speed", minutes: 30 } }),
    await api("POST", "/v1/duels", { ...as(cup, "Юля мл."), body: { opponent: memberOf(cup, "Света"), kind: "race", trail: 28, minutes: 60 } }),
  ];
  same("на скорость и время ребёнка не вызвать, и сам он не может", kidDuels.map((reply) => [reply.status, reply.body.error]), [[403, "kid_profile"], [403, "kid_profile"]]);
  await tick(at(1, "11:50"));
  await tick(at(1, "12:35"));
  const early = await settledDuel(cup, races[0]);
  await tick(at(1, "12:55"));
  for (const crew of crews) await duel(crew, "Иван мл.", "Света", { kind: "endurance", minutes: 60 });
  await align(cup, twin);
  await tick(at(1, "13:10"));
  for (const crew of crews) await event(crew, "double");
  await align(cup, twin);
  await askAll(cup, SCREENS);

  // База перезапускается под работающим сервером.
  const beforeDb = await docker("inspect", "-f", "{{.State.StartedAt}}", server.name);
  await stand.restartDb();
  await server.ready();
  await tick(at(1, "13:50"));
  check("база перезапустилась посреди дня, сервер не упал", (await docker("inspect", "-f", "{{.State.StartedAt}}", server.name)) === beforeDb);
  await tick(at(1, "14:30"));
  await askAll(cup, SCREENS);

  // Вечер: у всех есть связь.
  await stand.setTime(at(1, "19:00"));
  for (const phone of Object.values(cup.phones)) phone.online = true;
  await tick(at(1, "19:01"));
  const plain = (day) => ({
    rows: Object.fromEntries(day.rows.map(({ id: _id, place: _place, ...row }) => [row.name, row])),
    trains: day.trains,
  });
  const [dayOne, dayTwin] = [await look(cup, "Иван", "/v1/day"), await look(twin, "Иван", "/v1/day")];
  same("день, отправленный вечером, даёт те же очки, что отправленный сразу", plain(dayOne), plain(dayTwin));
  const late = await settledDuel(cup, races[0]);
  same("дуэль телефона без связи: вечером итог исправился", [early.winner, late.winner], ["Олег Б.", "Макс"]);
  const eventsOf = async (crew) => (await look(crew, "Иван", "/v1/events")).events.map((item) => [item.kind, item.awards.map((award) => `${award.name} ${award.points}`).sort()]);
  same("события дня — те же награды", await eventsOf(cup), await eventsOf(twin));
  audit("день 1: очки складываются, у детей ничего за скорость", dayOne, rules);
  const train = dayOne.trains.find((item) => item.number === 28 && item.riders.length === 5);
  check("паровоз из пяти вместе с ребёнком и телефоном без связи", train?.riders.includes("Юля мл.") && train.riders.includes("Макс") && train.points === 2, train ?? "нет");
  const crowns = byName((await look(cup, "Анна", "/v1/crowns")).trails.map((trail) => ({ ...trail, name: String(trail.number) })));
  same("короны: 28-я у Ивана (ребёнок был быстрее), 20-я у Макса", [crowns.get("28").holder?.name, crowns.get("20").holder?.name], ["Иван", "Макс"]);
  const rows = byName(dayOne.rows);
  check("автогонки: Иван обогнал Олега и Анну, у детей побед нет", rows.get("Иван").raceWins >= 2 && dayOne.rows.every((row) => !row.kid || row.raceWins === 0), rows.get("Иван").raceWins >= 2 ? "" : rows.get("Иван"));
  same("ставки: ребёнок угадал, Анна нет", [rows.get("Света мл.").betPoints, rows.get("Анна").betPoints], [1, -1]);

  // Викторина; сервер падает на четвёртом вопросе.
  await stand.setTime(at(1, "20:00"));
  const quiz = (await must("POST", "/v1/games", { ...as(cup, "Иван"), body: { kind: "quiz" } }, 201)).game;
  const quizStart = quiz.closesAt - 10 - quiz.quiz.count * 28;
  const right = {};
  let hidden = true;
  let beforeCrash = null;
  const scoresNow = async () => Object.fromEntries((await look(cup, "Иван", "/v1/games")).games[0].quiz.scores.map((row) => [row.name, row.score]));
  for (let index = 0; index < quiz.quiz.count; index += 1) {
    await stand.setTime(quizStart + 10 + index * 28 + 2);
    const state = (await look(cup, "Анна", "/v1/games")).games[0].quiz;
    const tv = await must("GET", `/tv/${cup.code}/state`);
    if (state.phase !== "question" || "correct" in state || "correct" in tv.quiz) hidden = false;
    const answers = await Promise.all(NAMES.map((name, person) => api("POST", `/v1/games/${quiz.id}/answer`, { ...as(cup, name), body: { question: index, choice: (person + index) % state.question.options.length } })));
    if (answers.some((reply) => reply.status !== 200)) problems.push(`викторина: ответ не принят ${JSON.stringify(answers.find((reply) => reply.status !== 200).body)}`);
    if (index === 3) {
      beforeCrash = await scoresNow();
      await crash();
      same("викторина пережила падение сервера: очки на месте", await scoresNow(), beforeCrash);
    }
    await stand.setTime(quizStart + 10 + index * 28 + 22);
    const shown = (await look(cup, "Анна", "/v1/games")).games[0].quiz;
    NAMES.forEach((name, person) => (right[name] = (right[name] ?? 0) + Number((person + index) % state.question.options.length === shown.correct)));
  }
  check("викторина: ответ не виден до показа ни на телефоне, ни на телевизоре", hidden);
  await stand.setTime(quiz.closesAt + 1);
  const quizOver = (await look(cup, "Иван", "/v1/games")).games[0];
  const quizDay = byName((await look(cup, "Иван", "/v1/day")).rows);
  check("викторина закончилась, места 6/4/2/1 попали в день", quizOver.status === "finished" && quizOver.results.every((row) => row.points === (rules.evening.gamePoints[row.place - 1] ?? 0) && quizDay.get(row.name).gamePoints === row.points && row.score > 0 === right[row.name] > 0), quizOver.results);

  // «Блеф»: собирает не админ, десять своих, двое гостей; сервер падает посреди вопроса.
  await stand.setTime(at(1, "20:30"));
  const players = ["Юля", "Иван", "Олег", "Анна", "Макс", "Света", "Иван Б.", "Юля мл.", "Иван мл.", "Анна мл."];
  let bluff = (await must("POST", "/v1/bluff", { ...as(cup, "Юля"), body: {} }, 201)).bluff;
  const play = async (name, step, body = {}) => must("POST", `/v1/bluff/${bluff.id}/${step}`, { ...as(cup, name), body });
  await Promise.all(players.slice(1).map((name) => play(name, "join")));
  const guests = [];
  for (const name of ["Гость раз", "Гость два"]) guests.push({ name, key: (await must("POST", `/play/${bluff.code}/join`, { body: { name } }, 201)).key });
  const guestSays = (guest, step, body) => must("POST", `/play/${bluff.code}/${step}`, { token: guest.key, body });
  const truths = { Макс: "Катается на санках", Анна: "Поёт в подъёмнике", "Юля мл.": "Лепит снежного кота", "Гость раз": "Считает лифты" };
  await Promise.all(players.map((name) => play(name, "truth", truths[name] ? { text: truths[name] } : { skip: true })));
  for (const guest of guests) await guestSays(guest, "truth", truths[guest.name] ? { text: truths[guest.name] } : { skip: true });
  bluff = (await play("Юля", "start")).bluff;
  let secret = true;
  let survived = false;
  const lies = Object.fromEntries([...players, "Гость раз", "Гость два"].map((name, index) => [name, `Небылица номер ${["один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять", "сто", "тысяча"][index]}`]));
  while (bluff.phase !== "finished") {
    const { round, question } = bluff;
    const truth = truths[question.heroName];
    const others = players.filter((name) => name !== question.heroName);
    const outside = guests.filter((guest) => guest.name !== question.heroName);
    if (round === 0) await play(others[0], "lie", { round, text: lies[others[0]] });
    if (round === 0) {
      await crash();
      const back = await look(cup, others[0], `/v1/bluff/${bluff.id}`);
      survived = back.bluff.phase === "lie" && back.bluff.lie === lies[others[0]] && (await must("GET", `/play/${bluff.code}/state`, { token: guests[1].key })).bluff.me.name === "Гость два";
    }
    for (const reply of [await look(cup, others[1], `/v1/bluff/${bluff.id}`), await must("GET", `/tv/${cup.code}/state`), await must("GET", `/play/${bluff.code}/state`)]) if (JSON.stringify(reply).includes(truth)) secret = false;
    await Promise.all([...others.slice(round === 0 ? 1 : 0).map((name) => play(name, "lie", { round, text: lies[name] })), ...outside.map((guest) => guestSays(guest, "lie", { round, text: lies[guest.name] }))]);
    const options = (await look(cup, others[0], `/v1/bluff/${bluff.id}`)).bluff.options;
    // Первый, четвёртый и седьмой угадывают, остальные верят первой чужой небылице.
    const choice = async (index, read) => {
      const mine = (await read()).bluff;
      return (index % 3 === 0 ? mine.options.find((option) => option.text === truth) : mine.options.find((option) => !option.own && option.text !== truth)).id;
    };
    if (!options.some((option) => option.text === truth)) problems.push("«Блеф»: правды нет среди вариантов");
    const picks = await Promise.all([
      ...others.map(async (name, index) => [() => play(name, "pick", { round, option: choices.get(name) }), name, await choice(index, () => look(cup, name, `/v1/bluff/${bluff.id}`))]),
      ...outside.map(async (guest) => [() => guestSays(guest, "pick", { round, option: choices.get(guest.name) }), guest.name, await choice(1, () => must("GET", `/play/${bluff.code}/state`, { token: guest.key }))]),
    ]);
    const choices = new Map(picks.map(([, name, option]) => [name, option]));
    await Promise.all(picks.map(([send]) => send()));
    bluff = (await look(cup, "Юля", `/v1/bluff/${bluff.id}`)).bluff;
    while (bluff.phase === "reveal" && bluff.round === round) bluff = (await play("Юля", "next", { round, phase: "reveal" })).bluff;
  }
  check("«Блеф» пережил падение сервера: ложь, фаза и вход гостя на месте", survived);
  check("«Блеф»: правда не видна до раскрытия", secret);
  const bluffDay = byName((await look(cup, "Иван", "/v1/day")).rows);
  const bluffPoints = bluff.results.filter((row) => !row.guest).every((row) => bluffDay.get(row.name).gamePoints === (quizDay.get(row.name).gamePoints ?? 0) + row.cupPoints);
  check("«Блеф» с гостями: места своих попали в день, гости без очков кубка", bluff.rounds === 4 && bluffPoints && bluff.results.filter((row) => row.guest).every((row) => row.cupPoints === null) && !bluffDay.has("Гость раз"), bluff.results);

  const ceremony = await look(cup, "Света", "/v1/ceremony");
  const fastest = dayOne.rows.filter((row) => !row.kid).sort((a, b) => b.topSpeed - a.topSpeed)[0];
  check("итоги дня: быстрее всех взрослый, есть награды, дуэли, игры, паровоз", ceremony.fastest.name === fastest.name && ceremony.antiprizes.length > 0 && ceremony.duels.length === 2 && ceremony.games.length === 2 && ceremony.trains.length > 0 && ceremony.events.length === 3, ceremony.fastest.name === fastest.name ? "" : ceremony.fastest);
  await askAll(cup, ["/v1/ceremony", "/v1/replay", ...SCREENS]);

  // ================= День 2: парный, события по расписанию =================
  // Ночью сервер обновился: новый контейнер на той же базе, расписание событий включено.
  await server.remove();
  await stand.setTime(at(2, "08:00"));
  server = await stand.startServer({ name: "api-2" });
  crews.pop(); // второй группе хватит одного дня; её данные остаются в базе
  crews.push(twin);
  const main = [cup];
  const resting = "Юля"; // отдыхает: день закроет джокер
  const tracksBefore = cup.phones[resting].points.length;
  ride(2, [["09:20", "10:40"], ["12:30", "13:50"]]);
  cup.phones[resting].points.length = tracksBefore;
  for (const phone of Object.values(twin.phones)) phone.online = false;
  order();
  for (const name of ["Иван Б.", "Света", "Анна мл."]) cup.phones[name].online = false;
  const pairsMorning = (await look(cup, "Иван", "/v1/day")).pairs.map((pair) => [...pair.names].sort()).sort();
  for (let minutes = 9 * 60 + 25; minutes <= 15 * 60 + 20; minutes += 12) {
    await tick(at(2, `${Math.floor(minutes / 60)}:${minutes % 60}`), main);
    await askAll(cup, ["/v1/day", "/v1/duels", "/v1/events"], [NAMES[minutes % 16], NAMES[(minutes + 5) % 16]]);
  }
  await stand.setTime(at(2, "18:30"));
  for (const phone of Object.values(cup.phones)) phone.online = true;
  await tick(at(2, "18:31"), main);
  const auto = (await look(cup, "Олег", "/v1/events")).events;
  const gaps = auto.map((item) => item.startsAt).sort().map((start, index, all) => (index === 0 ? Infinity : start - all[index - 1]));
  check("события по расписанию: прошли, не раньше 9:30 и не подряд", auto.length >= 1 && auto.length <= 3 && auto.every((item) => item.status === "finished" && item.startsAt >= at(2, "09:30") && item.startsAt < at(2, "15:00")) && gaps.every((gap) => gap >= 30 * 60), auto.map((item) => item.kind).join(", ") || "ни одного");
  const reaction = (await must("POST", "/v1/games", { ...as(cup, "Иван"), body: {} }, 201)).game;
  await Promise.all(NAMES.map((name, index) => must("POST", `/v1/games/${reaction.id}/result`, { ...as(cup, name), body: { times: [250 + index * 10, 300, index === 3 ? null : 280] } })));
  same("«Реакция»: шестнадцать ответов разом, игра закончилась", (await look(cup, "Иван", "/v1/games")).games[0].results.slice(0, 2).map((row) => [row.name, row.points]), [["Иван", 6], ["Олег", 4]]);
  const dayTwo = await look(cup, "Иван", "/v1/day");
  same("парный день: пары те же весь день", dayTwo.pairs.map((pair) => [...pair.names].sort()).sort(), pairsMorning);
  audit("день 2: очки и бонусы пар складываются", dayTwo, rules);

  // Копия базы, как у backup.sh, и второй сервер на восстановленной базе: ответы те же.
  await askAll(cup, ["/v1/standings"]);
  const size = await stand.copyBase("restored");
  const copy = await stand.startServer({ name: "copy", database: "restored" });
  await stand.setTime(at(2, "19:00"));
  const steady = (value) => JSON.parse(JSON.stringify(value, (key, item) => (["now", "left", "lastUsedAt", "updatedAt"].includes(key) ? undefined : item)));
  const paths = [...SCREENS, `/v1/day?date=${DATES[0]}`, "/v1/ceremony", "/v1/profile", "/v1/profile/kids", "/v1/profile/seasons", "/v1/profile/achievements", `/v1/groups/${cup.group}`];
  // Архив последних дней сервер после запуска досчитывает сам, в фоне: несовпавшее спрашиваем ещё раз.
  const differ = new Map();
  const copyStarted = Date.now();
  let left = NAMES.flatMap((name) => paths.map((path) => [name, path]));
  while (left.length > 0 && Date.now() - copyStarted < 20_000) {
    const again = [];
    differ.clear();
    await pool(left, 8, async ([name, path]) => {
      const [ours, theirs] = await Promise.all([server, copy].map((side) => call(side.base, "GET", path, as(cup, name))));
      if (ours.status === theirs.status && isDeepStrictEqual(steady(ours.body), steady(theirs.body))) return;
      again.push([name, path]);
      differ.set(path, difference(steady(theirs.body), steady(ours.body)).slice(0, 3).join("; "));
    });
    left = again;
    if (left.length > 0) await sleep(1000);
  }
  check("восстановленная копия базы отвечает так же, входить заново не нужно", differ.size === 0, differ.size ? [...differ].map(([path, what]) => `${path} ${what}`).join("\n") : `копия ${Math.round(size / 1e5) / 10} МБ, сверено ${NAMES.length * paths.length} ответов, всё готово через ${Math.round((Date.now() - copyStarted) / 1000)} с`);
  await copy.remove();

  // ================= День 3: последний, очки вдвойне =================
  ride(3, [["10:00", "11:40"]]);
  for (const [name, plus, speed] of [["Света", 0, 14], ["Олег", 20, 17], ["Олег мл.", 40, 16]]) planned(3, name, 31, "12:00", plus, speed);
  order();
  cup.phones["Макс Б."].online = false;
  cup.phones["Света"].online = false;
  await tick(at(3, "10:20"), main);
  // Событие из расписания могло уже начаться: охоту запускает админ, когда место свободно.
  let hunt = null;
  let hunted = false;
  for (let minutes = 20; minutes < 100; minutes += 6) {
    await tick(at(3, `${10 + Math.floor(minutes / 60)}:${minutes % 60}`), main);
    await askAll(cup, ["/v1/events"], ["Юля мл.", "Анна"]);
    if (!hunted) {
      const started = await api("POST", "/v1/events", { ...as(cup, "Иван"), body: { kind: "hunt" } });
      if (started.status === 201) [hunted, hunt] = [true, started.body.event];
    }
  }
  await tick(at(3, "11:45"), main);
  await duel(cup, "Света", "Олег", { kind: "race", trail: 31, minutes: 60 });
  for (const clock of ["12:20", "13:20", "15:30"]) await tick(at(3, clock), main);
  await stand.setTime(at(3, "19:00"));
  cup.phones["Макс Б."].online = true;
  await tick(at(3, "19:01"), main);
  const hunting = (await look(cup, "Иван", "/v1/events")).events.find((item) => item.id === hunt?.id);
  const top = (await look(cup, "Иван", "/v1/standings")).rows;
  check("охота на лидера: лидер — взрослый, детей нет", hunting?.status === "finished" && GROWN.some((name) => memberOf(cup, name) === hunting.leader) && hunting.entries.length === GROWN.length, hunting ?? "не началась");
  audit("день 3: очки вдвойне", await look(cup, "Иван", "/v1/day"), rules);
  check("последний день удваивает, ставка дуэли — нет", (await look(cup, "Иван", "/v1/day")).multiplier === 2 && Math.abs(byName((await look(cup, "Иван", "/v1/day")).rows).get("Олег").duelPoints) === 5);

  // ================= Наутро: итог сохраняется в полдень =================
  await stand.setTime(at(4, "10:00"));
  cup.phones["Света"].online = true;
  const [half, rest] = [cup.phones["Света"].points.filter((point) => point[0] < at(3, "11:00")), cup.phones["Света"].points];
  cup.phones["Света"].points = half;
  await send(cup.phones["Света"]);
  const morning = await look(cup, "Иван", "/v1/standings");
  const lateDay = byName((await look(cup, "Иван", `/v1/day?date=${DATES[2]}`)).rows).get("Света");
  check("точки, дошедшие до полудня следующего дня, в зачёте", lateDay.vertical > 0 && byName(morning.rows).get("Света").vertical === byName(top).get("Света").vertical + lateDay.vertical, { lateDay });
  const days = [];
  for (const date of DATES) days.push(await look(cup, "Иван", `/v1/day?date=${date}`));
  auditWeek("общий зачёт — сумма дней, пропуск закрыт джокером", morning, days);
  check("джокер у того, кто отдыхал", byName(morning.rows).get(resting).joker === 1);
  await stand.setTime(at(4, "12:01"));
  const saved = await look(cup, "Иван", `/v1/groups/${cup.group}/cups/${cup.cup}`);
  const final = await look(cup, "Иван", "/v1/standings");
  same("итог кубка сохранён и равен утренней таблице", [saved.cup.resultsSaved, final.rows, final.jerseys], [true, morning.rows, morning.jerseys]);
  check("победитель — первый в таблице", saved.cup.winner === null ? final.rows[0].points === final.rows[1].points : saved.cup.winner.name === final.rows[0].name, `${final.rows[0].name}, ${final.rows[0].points}`);
  const seasonBefore = byName((await look(cup, "Иван", "/v1/season")).rows).get("Света");
  cup.phones["Света"].points = rest;
  await stand.setTime(at(4, "13:00"));
  await send(cup.phones["Света"]);
  same("точки после полудня итог не меняют", (await look(cup, "Иван", "/v1/standings")).rows, final.rows);
  check("а в зачёт сезона попадают", byName((await look(cup, "Иван", "/v1/season")).rows).get("Света").vertical > seasonBefore.vertical);

  // ================= Всё ли на месте и никто не видит лишнего =================
  await askAll(cup, [...SCREENS, `/v1/groups/${cup.group}`, `/v1/groups/${cup.group}/cups/${cup.cup}`, ...DATES.map((date) => `/v1/ceremony?date=${date}`), "/v1/profile", "/v1/profile/achievements"]);
  await askAll(twin, SCREENS, ["Иван", "Юля мл."]);
  const seasons = await look(cup, "Юля мл.", "/v1/profile/seasons");
  const kidSeason = await look(cup, "Юля мл.", `/v1/profile/seasons/${seasons.seasons[0].id}`);
  const strangerDay = kidSeason.days?.[0]?.id;
  const closed = await Promise.all([
    api("GET", `/v1/groups/${cup.group}`, as(twin, "Иван")),
    api("GET", `/v1/groups/${cup.group}/cups/${cup.cup}`, as(twin, "Иван")),
    api("GET", `/v1/participants/${memberOf(cup, "Анна")}/avatar`, as(twin, "Иван")),
    api("GET", `/v1/profile/days/${strangerDay}`, as(cup, "Анна")),
    api("POST", `/v1/profile/kids/00000000-0000-4000-8000-000000000000/code`, { ...as(cup, "Анна"), body: {} }),
    api("POST", `/v1/participants/${memberOf(cup, "Юля мл.")}/restore`, { ...as(cup, "Анна"), body: {} }),
  ]);
  check("чужая группа, чужой день и чужой ребёнок закрыты", strangerDay && closed.every((reply) => [403, 404].includes(reply.status)), closed.every((reply) => [403, 404].includes(reply.status)) ? "" : closed.map((reply) => reply.status));
  check("в ответах нет скорости детей, чужих планов, групп и ключей", leaks.size === 0, leaks.size ? [...leaks].slice(0, 12).join("; ") : `проверено ответов: ${seen}`);
  const stored = await stand.db().query("select p.name, count(*)::int as count from track_points t join participants p on p.rider_id = t.rider_id where p.group_id = $1 group by 1", [cup.group]);
  const short = stored.rows.filter((row) => row.count !== new Set(cup.phones[row.name].points.map((point) => point[0])).size);
  check("ни одна точка не потерялась", short.length === 0 && stored.rows.length === 16, short.length ? short : `${sum(stored.rows.map((row) => row.count))} точек`);
  const errors = (await server.logs()).split("\n").filter((line) => /error|ошибк|не посчит|не сохран/i.test(line));
  check("в журнале сервера нет ошибок", errors.length === 0, errors.slice(0, 5));
} catch (error) {
  problems.push("сценарий оборвался");
  console.error(error);
  if (server) console.error((await server.logs().catch(() => "")).split("\n").slice(-25).join("\n"));
} finally {
  await stand.close();
  await sleep(0);
}
console.log(problems.length === 0 ? "\nРепетиция прошла целиком." : `\nНе так: ${problems.length}\n- ${problems.join("\n- ")}`);
process.exitCode = problems.length === 0 ? 0 : 1;

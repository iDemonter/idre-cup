// Демо-кубок для проверки приложения: пять участников и треки за три дня у вершины Idre Fjäll.
// Запуск при работающем сервере:  node tools/seed-demo.js http://127.0.0.1:8080
// С переменной DATABASE_URL (та же база, что у сервера) в демо появляются законченная и идущая дуэли.
// Печатает код кубка и токены участников (JSON).

const server = (process.argv[2] ?? "http://127.0.0.1:8080").replace(/\/$/, "");

async function call(method, path, { token, body } = {}) {
  const res = await fetch(server + path, {
    method,
    headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`${method} ${path}: ${res.status} ${JSON.stringify(json)}`);
  return json;
}

// Круг: подъём на 200 м и спуск с заданной скоростью, точка в секунду.
function lap(start, speed, east) {
  const points = [];
  const lat0 = 61.8881;
  const lon0 = 12.8587 + east / 52_456;
  let t = start;
  let north = 0;
  for (let second = 0; second < 280; second += 1) {
    north += 5;
    points.push([t, lat0 + north / 111_320, lon0, 680 + (second / 280) * 200, 5, 5]);
    t += 1;
  }
  let alt = 880;
  while (alt > 680) {
    north -= speed;
    alt -= speed * 0.15;
    points.push([t, lat0 + north / 111_320, lon0, alt, speed, 5]);
    t += 1;
  }
  return points;
}

const now = Math.floor(Date.now() / 1000);
// Кубок начался вчера: сегодня второй день, он парный. Позавчерашние треки в зачёт не идут.
const startsOn = new Date((now - 86_400) * 1000).toISOString().slice(0, 10);

// Имя и скорости спусков (м/с) по дням: позавчера, вчера, сегодня.
const people = [
  ["Иван", [[19, 17], [21.2, 18, 16], [20.4, 18.5]]],
  ["Олег", [[20.5, 15], [19, 17], [18.2]]],
  ["Анна", [[16, 15, 14], [17.5, 16, 15, 14], [16.8, 15, 14]]],
  ["Макс", [[22.3], [], [21.7, 12]]],
  ["Юля", [[14, 13], [15.5, 14], []]],
];

const created = await call("POST", "/v1/cups", { body: { cupName: "Idre Cup 2027", name: people[0][0], startsOn, prize: "Ужин за счёт остальных" } });
const tokens = { [people[0][0]]: created.token };
for (const [name] of people.slice(1)) {
  tokens[name] = (await call("POST", "/v1/join", { body: { code: created.cup.code, name } })).token;
}
await call("PATCH", "/v1/cup", { token: created.token, body: { home: { lat: 61.88634, lon: 12.83393 } } });

for (const [index, [name, days]] of people.entries()) {
  for (const [dayIndex, speeds] of days.entries()) {
    const daysAgo = 2 - dayIndex;
    // Сегодняшние круги заканчиваются несколько минут назад, чтобы попасть в «живые» позиции.
    let start = now - daysAgo * 86_400 - speeds.length * 420 - 120;
    const points = [];
    for (const speed of speeds) {
      const one = lap(start, speed, index * 150 - 300);
      points.push(...one);
      start = one.at(-1)[0] + 60;
    }
    if (points.length > 0) await call("POST", "/v1/tracks", { token: tokens[name], body: { points } });
  }
}

// Спуски по настоящим трассам, чтобы в демо были короны и одна автогонка (Иван и Олег на 28-й).
const { readFileSync } = await import("node:fs");
const trails = JSON.parse(readFileSync(new URL("../config/trails.json", import.meta.url), "utf8")).trails;

function ride(number, start, speed) {
  const trail = trails.find((item) => item.number === number);
  const points = [];
  let t = start;
  let walked = 0;
  for (let index = 1; index < trail.coords.length; index += 1) {
    const [lat1, lon1] = trail.coords[index - 1];
    const [lat2, lon2] = trail.coords[index];
    const length = Math.hypot((lat2 - lat1) * 111_320, (lon2 - lon1) * 52_456);
    for (let done = 0; done < length; done += speed) {
      const share = done / length;
      points.push([t, lat1 + (lat2 - lat1) * share, lon1 + (lon2 - lon1) * share, 840 - ((walked + done) / trail.length) * 160, speed, 5]);
      t += 1;
    }
    walked += length;
  }
  return points;
}

const early = now - 3 * 3600;
const rides = [
  ["Иван", 28, early, 15], ["Олег", 28, early + 12, 13.5], ["Иван", 20, early + 900, 16],
  // Анна стартует на 28-й через полминуты после Ивана: втроём с Олегом это паровоз.
  ["Анна", 28, early + 30, 12.5],
  ["Анна", 20, early + 300, 14], ["Анна", 31, early + 1500, 12], ["Макс", 24, early + 600, 19], ["Макс", 11, early + 1800, 17],
];
for (const [name, number, start, speed] of rides) {
  await call("POST", "/v1/tracks", { token: tokens[name], body: { points: ride(number, start, speed) } });
}

// Дуэли: одна законченная (Иван выиграл у Олега гонку на 28-й), одна идущая и один вызов Ивану.
// Время дуэли сдвигается прямо в базе, поэтому нужен DATABASE_URL; без него дуэли остаются только что начатыми.
const ids = {};
for (const person of (await call("GET", "/v1/me", { token: created.token })).participants) ids[person.name] = person.id;
const duel = async (from, to, body) => {
  const made = await call("POST", "/v1/duels", { token: tokens[from], body: { opponent: ids[to], ...body } });
  return made.duel.id;
};
const race = await duel("Олег", "Иван", { kind: "race", trail: 28, minutes: 60 });
// Ставки зрителей: пока вызов ждёт ответа, Анна ставит на Ивана, Юля — на Олега.
const bet = (who, id, on) => call("POST", `/v1/duels/${id}/bet`, { token: tokens[who], body: { pick: ids[on] } });
await bet("Анна", race, "Иван");
await bet("Юля", race, "Олег");
await call("POST", `/v1/duels/${race}/accept`, { token: tokens["Иван"] });
const endurance = await duel("Анна", "Макс", { kind: "endurance", minutes: 120 });
await bet("Олег", endurance, "Анна");
await call("POST", `/v1/duels/${endurance}/accept`, { token: tokens["Макс"] });
if (process.env.DATABASE_URL) {
  const { default: pg } = await import("pg");
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await db.connect();
  const shift = (id, from, to) =>
    db.query("update duels set starts_at = now() - make_interval(secs => $2), ends_at = now() - make_interval(secs => $3) where id = $1", [id, from, to]);
  await shift(race, 3.2 * 3600, 2.2 * 3600);
  await shift(endurance, 45 * 60, -75 * 60);
  await db.end();
  await call("GET", "/v1/duels", { token: created.token }); // сервер подводит итог законченной дуэли
}
await duel("Юля", "Иван", { kind: "speed", minutes: 30 });

// События: утром была «Новая трасса» (закончена), сейчас идёт «Охота на лидера».
// Как и дуэлям, время им сдвигается в базе, поэтому нужен DATABASE_URL.
if (process.env.DATABASE_URL) {
  const { default: pg } = await import("pg");
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await db.connect();
  const shift = (id, from, to) =>
    db.query("update events set starts_at = now() - make_interval(secs => $2), ends_at = now() - make_interval(secs => $3) where id = $1", [id, from, to]);
  const explore = await call("POST", "/v1/events", { token: created.token, body: { kind: "explore" } });
  await shift(explore.event.id, 3 * 3600 + 60, 3 * 3600 - 45 * 60);
  await call("GET", "/v1/events", { token: created.token }); // сервер подводит итог
  const hunt = await call("POST", "/v1/events", { token: created.token, body: { kind: "hunt" } });
  await shift(hunt.event.id, 18 * 60, -12 * 60);
  await db.end();
}

// Вечер: «Реакция» сыграна всеми.
const game = await call("POST", "/v1/games", { token: created.token, body: {} });
const reactionTimes = { Иван: [231, 248, 219], Олег: [265, 240, 252], Анна: [214, null, 226], Макс: [198, 207, 221], Юля: [289, 274, 301] };
for (const [name, times] of Object.entries(reactionTimes)) {
  await call("POST", `/v1/games/${game.game.id}/result`, { token: tokens[name], body: { times } });
}

// Личный план Ивана: свой домик и лыжная школа детей сегодня (план кладёт в базу владелец сервера,
// через API его не записать). Всё выдумано: домик стоит в Fjällbyn, группы и время — не настоящие.
// Занятие идёт прямо сейчас, чтобы на снимке «Моего дня» была карточка «забрать».
if (process.env.DATABASE_URL) {
  const { cleanPlan } = await import("../src/plan.js");
  const { default: pg } = await import("pg");
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await db.connect();
  const stockholm = (seconds) => {
    const parts = Object.fromEntries(
      new Intl.DateTimeFormat("sv-SE", { timeZone: "Europe/Stockholm", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
        .formatToParts(new Date(seconds * 1000))
        .map((part) => [part.type, part.value]),
    );
    return { day: `${parts.year}-${parts.month}-${parts.day}`, clock: `${parts.hour}:${parts.minute}` };
  };
  const today = stockholm(now).day;
  const inDays = (days) => stockholm(now + days * 86_400).day;
  // Начало полчаса назад, конец через час; около полуночи не переходим на другие сутки.
  const start = stockholm(now - 1800).day === today ? stockholm(now - 1800).clock : "00:00";
  const end = stockholm(now + 3600).day === today ? stockholm(now + 3600).clock : "23:59";
  const plan = cleanPlan({
    stay: { title: "Наш домик", lat: 61.88437, lon: 12.83965, from: inDays(-1), to: inDays(5) },
    lessons: [
      { title: "Лыжная школа", who: "младшие", group: "Knatte nivå 2", from: today, to: inDays(2), start, end, place: { name: "Väst mellan", lat: 61.89115, lon: 12.82893 } },
      { title: "Лыжная школа", who: "старшая", group: "Patrull nivå 1", from: today, to: inDays(2), start, end, place: { name: "Askes skidområde", lat: 61.89076, lon: 12.82697 } },
    ],
  });
  await db.query(
    "insert into rider_plans (rider_id, plan) select rider_id, $2 from participants where id = $1",
    [ids["Иван"], plan],
  );
  await db.end();
}

// «Мои сезоны»: архив дней считается после приёма трека с задержкой, а запрос списка сезонов досчитывает его сразу.
// После этого у каждого участника дни и спуски уже лежат в архиве. Сервер без этих запросов демо-кубку не мешает.
for (const name of Object.keys(tokens)) {
  try {
    await call("GET", "/v1/profile/seasons", { token: tokens[name] });
  } catch (error) {
    console.error(`Архив катания для демо не посчитан: ${error.message}`);
    break;
  }
}

console.log(JSON.stringify({ server, code: created.cup.code, tokens }, null, 2));

// Демо-кубок для проверки приложения: пять участников и треки за три дня у вершины Idre Fjäll.
// У Ивана для «Моих сезонов» есть ещё прошлый сезон и дни на Åre.
// Запуск при работающем сервере:  node tools/seed-demo.js http://127.0.0.1:8080
// С переменной DATABASE_URL (та же база, что у сервера) в демо появляются законченная и идущая дуэли.
// С переменной DEMO_GROUPS=1 в группе демо появляются ещё прошедший кубок «Idre Cup 2026» с сохранённым итогом
// и шестой участник вне состава идущего кубка (для экранов группы и прошедшего кубка; API.md, «Группы и кубки» →
// «Демо-данные»). Без неё демо прежнее: снимки экрана, снятые с него, не меняются.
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

// Вечер: партия «Блефа» сыграна всеми, по одному вопросу про Макса и Анну.
const bluff = async (name, step, body) => (await call("POST", `/v1/bluff${step}`, { token: tokens[name], body })).bluff;
const bluffId = (await bluff("Иван", "", {})).id;
const bluffTruths = { Макс: "Доедает чужой бутерброд", Анна: "Поёт в подъёмнике" };
for (const name of ["Олег", "Анна", "Макс", "Юля"]) await bluff(name, `/${bluffId}/join`, {});
for (const name of Object.keys(tokens)) await bluff(name, `/${bluffId}/truth`, bluffTruths[name] ? { text: bluffTruths[name] } : { skip: true });
let bluffState = await bluff("Иван", `/${bluffId}/start`, {});
const bluffLies = { Иван: "Спит в кафе с открытым ртом", Олег: "Спорит с инструктором", Анна: "Ищет вторую палку", Макс: "Катается на санках", Юля: "Ждёт закрытый подъёмник" };
while (bluffState.phase !== "finished") {
  const { round, question } = bluffState;
  const guessers = Object.keys(tokens).filter((name) => name !== question.heroName);
  for (const name of guessers) bluffState = await bluff(name, `/${bluffId}/lie`, { round, text: bluffLies[name] });
  // Иван и Юля находят правду, остальные верят лжи Ивана.
  const optionOf = (text) => bluffState.options.find((option) => option.text === text).id;
  const truth = optionOf(bluffTruths[question.heroName]);
  const trap = optionOf(bluffLies["Иван"]);
  for (const name of guessers) bluffState = await bluff(name, `/${bluffId}/pick`, { round, option: ["Иван", "Юля"].includes(name) ? truth : trap });
  while (bluffState.phase === "reveal" && bluffState.round === round) {
    bluffState = await bluff("Иван", `/${bluffId}/next`, { round, phase: "reveal" });
  }
}

// Группа для экранов группы и прошедшего кубка — только по просьбе: дни прошедшего кубка попадают в зачёт сезона
// и в «Мои сезоны», а шестой участник — в список людей, и снимки экрана обычного демо от этого изменились бы.
// Прошедший кубок: месяц назад, три дня, в составе четверо из пяти.
if (process.env.DEMO_GROUPS === "1") {
  const group = (await call("GET", "/v1/groups", { token: created.token })).activeGroup;
  // Полдень по UTC, а не текущая минута: иначе вечером часть спусков уходит за полночь, в день после кубка,
  // и победитель меняется в зависимости от времени запуска.
  const first = Math.floor(now / 86_400 - 30) * 86_400 + 12 * 3600;
  const pastSpeeds = { Иван: [[18, 16], [19.5]], Олег: [[20, 17], [17, 16]], Анна: [[16], [16.5, 15]], Макс: [[21], []] };
  for (const [index, [name, days]] of Object.entries(pastSpeeds).entries()) {
    for (const [dayIndex, speeds] of days.entries()) {
      let start = first + dayIndex * 86_400 - speeds.length * 420;
      const points = [];
      for (const speed of speeds) {
        const one = lap(start, speed, index * 150 - 300);
        points.push(...one);
        start = one.at(-1)[0] + 60;
      }
      if (points.length > 0) await call("POST", "/v1/tracks", { token: tokens[name], body: { points } });
    }
  }
  // Спуски по трассам, чтобы у прошедшего кубка были короны: 28-я у Ивана, 20-я и 31-я у Олега, 24-я у Макса.
  const pastRides = [
    ["Макс", 24, first + 2 * 3600, 18],
    ["Олег", 28, first + 86_400 + 3600, 14], ["Иван", 28, first + 86_400 + 4200, 15.5],
    ["Анна", 20, first + 86_400 + 4800, 13], ["Олег", 20, first + 86_400 + 5400, 15], ["Олег", 31, first + 86_400 + 6600, 13],
  ];
  for (const [name, number, start, speed] of pastRides) {
    await call("POST", "/v1/tracks", { token: tokens[name], body: { points: ride(number, start, speed) } });
  }
  await call("POST", `/v1/groups/${group}/cups`, {
    token: created.token,
    body: {
      name: "Idre Cup 2026",
      startsOn: new Date((first - 86_400) * 1000).toISOString().slice(0, 10),
      days: 3,
      prize: "Глинтвейн",
      members: Object.keys(pastSpeeds).map((name) => ids[name]),
    },
  });
  // Даша вошла в группу новым запросом уже во время кубка: она в группе и в зачёте сезона, но не в составе кубка.
  const dasha = await call("POST", "/v1/profile", { body: { name: "Даша" } });
  tokens["Даша"] = dasha.token;
  await call("POST", "/v1/groups/join", { token: dasha.token, body: { code: created.cup.code } });
  await call("POST", "/v1/tracks", { token: dasha.token, body: { points: lap(now - 540, 17.3, 450) } });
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

// «Мои сезоны»: у Ивана есть ещё прошлый сезон и второй курорт (Åre), чтобы было что показать в списке сезонов,
// в итогах «за всё время» и в истории по трассе.
// - День на Åre девять дней назад идёт обычным путём, как с телефона. Он в нынешнем сезоне, поэтому виден
//   и в зачёте сезона кубка: у Ивана там на день и на курорт больше.
// - Прошлый сезон (январь–март) сервер с телефона не примет: точки старше 60 дней он отбрасывает. Они кладутся
//   прямо в базу, а записи архива строит то же заполнение прошлого, что и на сервере (src/backfill-archive.js).
//   Нужен DATABASE_URL; без него прошлого сезона в демо нет. В зачёт сезона кубка (с 1 ноября) эти дни не идут.
const are = JSON.parse(readFileSync(new URL("../config/resorts.json", import.meta.url), "utf8")).resorts.find((resort) => resort.id === "are");
const round = (value, digits) => Number(value.toFixed(digits));

/** Путь по линии с заданной скоростью, точка в секунду, последняя — в конце линии. Возвращает время после пути. */
function follow(points, line, start, speed, altFrom, altTo) {
  const east = 111_320 * Math.cos((line[0][0] * Math.PI) / 180);
  const lengths = line.slice(1).map(([lat, lon], index) => Math.hypot((lat - line[index][0]) * 111_320, (lon - line[index][1]) * east));
  const total = lengths.reduce((sum, length) => sum + length, 0);
  let t = start;
  let index = 0;
  let before = 0;
  for (let done = 0; ; done += speed) {
    const at = Math.min(done, total);
    while (index < lengths.length - 1 && at > before + lengths[index]) {
      before += lengths[index];
      index += 1;
    }
    const share = lengths[index] > 0 ? (at - before) / lengths[index] : 0;
    const [lat1, lon1] = line[index];
    const [lat2, lon2] = line[index + 1];
    points.push([t, round(lat1 + (lat2 - lat1) * share, 6), round(lon1 + (lon2 - lon1) * share, 6), round(altFrom + ((altTo - altFrom) * at) / total, 1), speed, 5]);
    t += 1;
    if (at >= total) return t;
  }
}

// Круг: вверх по линии подъёмника, вниз по трассе. Высоты низа и верха — как на местности.
const areLap = (liftName, trailId, bottom, top) => ({
  up: are.lifts.find((lift) => lift.name === liftName).coords,
  down: are.trails.find((trail) => trail.id === trailId).coords,
  bottom,
  top,
});
// На Idre Fjäll линий подъёмников у сервера нет: подъём идёт вдоль той же трассы, метров на тридцать восточнее.
const idreLap = (number, bottom, top) => {
  const down = trails.find((trail) => trail.number === number).coords;
  return { up: [...down].reverse().map(([lat, lon]) => [lat, lon + 0.0006]), down, bottom, top };
};
const laps = {
  fjallgard: areLap("Å34 - Fjällgårdsexpressen", "are:104", 633, 806),
  tott: areLap("Å35 - Tottliften", "are:102", 544, 774),
  jarven: areLap("B44 - Järvenliften", "are:122", 584, 696),
  28: idreLap(28, 679, 822),
  20: idreLap(20, 684, 883),
  24: idreLap(24, 684, 887),
  31: idreLap(31, 685, 806),
};

/** Точки дня с 10:30 по шведскому времени. list — круги: [какой круг, скорость спуска в м/с]. */
function skiDay(date, list) {
  const points = [];
  let t = Date.parse(`${date}T09:30:00Z`) / 1000;
  let last = null;
  for (const [key, speed] of list) {
    const lap = laps[key];
    // Перед кругом в другом месте — перерыв без точек.
    if (last && last !== lap) t += 25 * 60;
    t = follow(points, lap.up, t, 4.5, lap.bottom, lap.top) + 20;
    t = follow(points, lap.down, t, speed, lap.top, lap.bottom) + 60;
    last = lap;
  }
  return points;
}

const utcYear = new Date(now * 1000).getUTCFullYear();
// Сезон идёт с 1 июля: прошлый сезон кончился в этом году, если сейчас июль или позже, иначе — в прошлом.
const lastSeasonYear = new Date(now * 1000).getUTCMonth() >= 6 ? utcYear : utcYear - 1;
const lastSeason = [
  [`${lastSeasonYear}-01-17`, [[28, 13], [20, 14], [28, 14.2], [24, 12], [20, 15]]],
  [`${lastSeasonYear}-02-14`, [["fjallgard", 13], ["fjallgard", 14.5], ["tott", 12.5], ["tott", 14], ["tott", 15]]],
  [`${lastSeasonYear}-02-15`, [["tott", 13.5], ["tott", 15.5], ["jarven", 11], ["jarven", 12]]],
  [`${lastSeasonYear}-03-07`, [[28, 14.6], [31, 12], [20, 15.5], [24, 13.5], [28, 15.2], [20, 16]]],
];
const areDay = skiDay(new Date((now - 9 * 86_400) * 1000).toISOString().slice(0, 10), [["fjallgard", 14], ["fjallgard", 15.6], ["tott", 14.8], ["jarven", 12.5]]);

// Сбой здесь не должен ломать демо-кубок: без этих дней «Мои сезоны» просто беднее.
try {
  // Сервер принимает не больше 5000 точек за раз.
  for (let start = 0; start < areDay.length; start += 4000) {
    await call("POST", "/v1/tracks", { token: tokens["Иван"], body: { points: areDay.slice(start, start + 4000) } });
  }
  if (process.env.DATABASE_URL) {
    const { default: pg } = await import("pg");
    const { createArchiveStore } = await import("../src/archive-store.js");
    const { loadResorts } = await import("../src/season.js");
    const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8"));
    const db = new pg.Pool({ connectionString: process.env.DATABASE_URL, max: 2 });
    try {
      const riderId = (await db.query("select rider_id from participants where id = $1", [ids["Иван"]])).rows[0].rider_id;
      for (const [date, list] of lastSeason) {
        const points = skiDay(date, list);
        const column = (index) => points.map((point) => point[index]);
        await db.query(
          `insert into track_points (rider_id, participant_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
           select $1, $2, to_timestamp(u.t), u.lat, u.lon, u.alt, u.speed, u.acc
           from unnest($3::double precision[], $4::double precision[], $5::double precision[], $6::real[], $7::real[], $8::real[])
             as u(t, lat, lon, alt, speed, acc)
           on conflict do nothing`,
          [riderId, ids["Иван"], column(0), column(1), column(2), column(3), column(4), column(5)],
        );
      }
      await createArchiveStore({ db, resorts: loadResorts(rules), rules }).backfill({ riderId });
    } finally {
      await db.end();
    }
  }
} catch (error) {
  console.error(`Демо для «Моих сезонов» неполное: ${error.message}`);
}

// «Мои сезоны»: архив дней считается после приёма трека с задержкой, а запрос списка сезонов досчитывает его сразу.
// После этого у каждого участника дни и спуски уже лежат в архиве. Сервер без этих запросов демо-кубку не мешает.
// Второй круг — ачивки: сервер выдаёт их по готовому архиву всех участников, поэтому не раньше первого.
for (const name of Object.keys(tokens)) {
  try {
    await call("GET", "/v1/profile/seasons", { token: tokens[name] });
  } catch (error) {
    console.error(`Архив катания для демо не посчитан: ${error.message}`);
    break;
  }
}
for (const name of Object.keys(tokens)) {
  try {
    await call("GET", "/v1/profile/achievements", { token: tokens[name] });
  } catch (error) {
    console.error(`Ачивки для демо не посчитаны: ${error.message}`);
    break;
  }
}

console.log(JSON.stringify({ server, code: created.cup.code, tokens }, null, 2));

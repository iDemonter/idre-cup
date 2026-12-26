// Телефон был без связи и отдал трек вечером: очки те же, что у трека, отправленного сразу (API.md, «Дуэли», «События дня»).
// И посчитанное по точкам, которое сервер держит в памяти. Находки генеральной репетиции (tools/rehearsal.js).
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:net";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { migrate } from "../src/migrate.js";
import { cupDate, databaseUrl, freshDb, lap, noonOf, options, startServer, trailRide } from "./support.js";

let db;
let server;
let call;

// Всё происходит вчера, во третий день кубка из пяти (второй — парный, а пары у групп разные): дуэли и события давно закончились, а кубок ещё идёт.
const DAY = cupDate(-1);
const NOON = noonOf(DAY);

before(async () => {
  if (options.skip) return;
  db = await freshDb("late_test");
  await migrate(db, () => {});
  server = await startServer(db);
  call = server.call;
});

after(async () => {
  server?.close();
  await db?.end();
});

const get = async (who, path) => {
  const answer = await call("GET", path, { token: who.token });
  assert.equal(answer.status, 200, `${path}: ${JSON.stringify(answer.body)}`);
  return answer.body;
};
async function send(who, points) {
  for (let from = 0; from < points.length; from += 2000) {
    const answer = await call("POST", "/v1/tracks", { token: who.token, body: { points: points.slice(from, from + 2000) } });
    assert.equal(answer.status, 200, JSON.stringify(answer.body));
  }
}

/** Группа из трёх человек с кубком, начавшимся три дня назад. */
async function newCrew() {
  const crew = {};
  for (const name of ["Иван", "Олег", "Анна"]) {
    const made = await call("POST", "/v1/profile", { body: { name } });
    crew[name] = { name, token: made.body.token };
  }
  const { group } = (await call("POST", "/v1/groups", { token: crew["Иван"].token, body: { name: "Опоздавшие" } })).body;
  for (const name of ["Олег", "Анна"]) await call("POST", "/v1/groups/join", { token: crew[name].token, body: { code: group.code } });
  const made = await call("POST", `/v1/groups/${group.id}/cups`, { token: crew["Иван"].token, body: { name: "Кубок", startsOn: cupDate(0), days: 5 } });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  crew.cup = made.body.cup.id;
  await db.query("update cups set starts_on = $2 where id = $1", [crew.cup, cupDate(-3)]);
  for (const person of (await get(crew["Иван"], "/v1/me")).participants) crew[person.name].id = person.id;
  return crew;
}

const duel = async (crew, kind, trail, from, to) =>
  (
    await db.query(
      `insert into duels (cup_id, challenger_id, opponent_id, kind, trail, minutes, stake, status, starts_at, ends_at)
       values ($1, $2, $3, $4, $5, 60, 5, 'active', to_timestamp($6), to_timestamp($7)) returning id`,
      [crew.cup, crew["Иван"].id, crew["Олег"].id, kind, trail, from, to],
    )
  ).rows[0].id;
const event = (crew, kind, from, to, leader = null) =>
  db.query(
    `insert into events (cup_id, day, kind, status, starts_at, ends_at, leader_id)
     values ($1, $2, $3, 'active', to_timestamp($4), to_timestamp($5), $6)`,
    [crew.cup, DAY, kind, from, to, leader],
  );

// Олег быстрее в обеих дуэлях, проехал новую трассу, побил себя и обогнал лидера, но его телефон был без связи.
const tracks = () => ({
  Иван: [...lap(NOON, { peakSpeed: 14 }), ...lap(NOON + 1000, { peakSpeed: 15 }), ...trailRide(1, NOON + 2000, 9), ...lap(NOON + 3700, { peakSpeed: 10 })],
  Олег: [...lap(NOON + 5, { peakSpeed: 12, east: 40 }), ...lap(NOON + 1005, { peakSpeed: 20, east: 40 }), ...trailRide(1, NOON + 2100, 13), ...lap(NOON + 3700, { peakSpeed: 9, east: 40 })],
  Анна: [...lap(NOON, { peakSpeed: 10, east: 80 }), ...lap(NOON + 3700, { peakSpeed: 11, east: 80 })],
});

async function playDay(crew) {
  crew.duels = [await duel(crew, "speed", null, NOON + 900, NOON + 1900), await duel(crew, "race", 1, NOON + 1950, NOON + 3600)];
  await db.query("insert into duel_bets (duel_id, participant_id, pick_id, stake) values ($1, $2, $3, 1)", [crew.duels[0], crew["Анна"].id, crew["Олег"].id]);
  await event(crew, "best", NOON + 900, NOON + 1900);
  await event(crew, "explore", NOON + 1950, NOON + 3000);
  await event(crew, "hunt", NOON + 900, NOON + 1901, crew["Иван"].id);
}

/** Что видно в группе, без id: у двух групп должно совпасть. */
async function picture(crew) {
  const names = new Map(["Иван", "Олег", "Анна"].map((name) => [crew[name].id, name]));
  const day = await get(crew["Анна"], `/v1/day?date=${DAY}`);
  const duels = (await get(crew["Анна"], "/v1/duels")).duels;
  return {
    winners: crew.duels.map((id) => names.get(duels.find((item) => item.id === id).winner) ?? null),
    rows: Object.fromEntries(day.rows.map(({ id: _id, ...row }) => [row.name, row])),
    standings: (await get(crew["Анна"], "/v1/standings")).rows.map((row) => [row.name, row.points]),
    ceremony: (await get(crew["Анна"], `/v1/ceremony?date=${DAY}`)).fastest,
  };
}
const withoutIds = (value) => JSON.parse(JSON.stringify(value, (key, item) => (key === "id" ? undefined : item)));

test("день, отправленный вечером, даёт те же дуэли, ставки, события и очки, что отправленный сразу", options, async () => {
  const [prompt, late] = [await newCrew(), await newCrew()];
  for (const crew of [prompt, late]) await playDay(crew);
  for (const [name, points] of Object.entries(tracks())) await send(prompt[name], points);
  for (const name of ["Иван", "Анна"]) await send(late[name], tracks()[name]);

  const expected = await picture(prompt);
  assert.deepEqual(expected.winners, ["Олег", "Олег"]);
  assert.ok(expected.rows["Олег"].eventPoints >= 10, "best, explore и hunt");
  const before = await picture(late);
  assert.deepEqual(before.winners, ["Иван", "Иван"], "итоги подведены без Олега");
  assert.equal(before.rows["Анна"].betPoints, -1);

  // Вечером телефон отдаёт день пачками, одна приходит дважды.
  const day = tracks()["Олег"];
  await send(late["Олег"], day.slice(0, 700));
  await send(late["Олег"], day.slice(0, 700));
  await send(late["Олег"], day.slice(700));
  assert.deepEqual(withoutIds(await picture(late)), withoutIds(expected));
  assert.equal((await db.query("select count(*)::int as count from duels where cup_id = $1 and settled_at is null", [late.cup])).rows[0].count, 0);
});

test("пачка записалась, а сервер упал: повтор той же пачки всё равно пересчитывает итог", options, async () => {
  const crew = await newCrew();
  await playDay(crew);
  await send(crew["Иван"], tracks()["Иван"]);
  assert.deepEqual((await picture(crew)).winners, ["Иван", "Иван"]);
  // Точки уже в базе, но отметить итог сервер не успел.
  const points = tracks()["Олег"];
  await db.query(
    `insert into track_points (rider_id, participant_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
     select p.rider_id, p.id, to_timestamp(u.t), u.lat, u.lon, u.alt, u.speed, 5
     from participants p, unnest($2::float8[], $3::float8[], $4::float8[], $5::real[], $6::real[]) as u(t, lat, lon, alt, speed) where p.id = $1`,
    [crew["Олег"].id, ...[0, 1, 2, 3, 4].map((column) => points.map((point) => point[column]))],
  );
  server.close(); // после перезапуска память сервера пуста
  server = await startServer(db);
  call = server.call;
  await send(crew["Олег"], points);
  assert.deepEqual((await picture(crew)).winners, ["Олег", "Олег"]);
});

test("базу вернули из копии: по подтверждённым точкам телефон узнаёт, откуда досылать, и день сходится", options, async () => {
  const crew = await newCrew();
  await playDay(crew);
  for (const [name, points] of Object.entries(tracks())) await send(crew[name], points);
  const expected = await picture(crew);
  const oleg = crew["Олег"];
  const points = tracks()["Олег"];
  // Последняя точка каждой принятой пачки, как в приложении (UploadMark.known).
  const known = points.filter((_, index) => index % 60 === 59 || index === points.length - 1).map((point) => point[0].toFixed(3));
  const last = async (who, times) => (await get(who, `/v1/tracks/last${times ? `?known=${times}` : ""}`)).last;
  assert.equal(await last(oleg, known), points.at(-1)[0]);

  // Копия снята посреди дня: что пришло после неё, пропало. Телефон успел прислать новую точку, и по одной последней пропажи не видно.
  const copied = points[Math.floor(points.length / 3)][0];
  await db.query("delete from track_points where rider_id = (select rider_id from participants where id = $1) and ts > to_timestamp($2)", [oleg.id, copied]);
  const fresh = [NOON + 7200, ...points.at(-1).slice(1)];
  await send(oleg, [fresh]);
  assert.equal(await last(oleg), fresh[0]);
  assert.equal(await last(oleg, [...known, fresh[0]]), copied);

  await send(oleg, [...points.filter((point) => point[0] > copied), fresh]);
  assert.equal(await last(oleg, [...known, fresh[0]]), fresh[0]);
  assert.deepEqual(withoutIds(await picture(crew)), withoutIds(expected));

  // Чужие точки своими не считаются, мусор в known не мешает.
  assert.equal(await last(crew["Анна"], fresh[0]), tracks()["Анна"].at(-1)[0]);
  assert.equal(await last(oleg, "abc,,NaN,1e400,-5"), fresh[0]);
});

test("поздние точки не меняют сохранённый итог кубка и итог с тем, кто удалил профиль", options, async () => {
  const saved = await newCrew();
  const left = await newCrew();
  for (const crew of [saved, left]) {
    await playDay(crew);
    await send(crew["Иван"], tracks()["Иван"]);
    assert.deepEqual((await picture(crew)).winners, ["Иван", "Иван"]);
  }
  const winners = async (crew) => (await db.query("select winner_id, settled_at from duels where cup_id = $1 order by starts_at", [crew.cup])).rows;
  const before = [await winners(saved), await winners(left)];
  await db.query("insert into cup_results (cup_id, rules_version, results) values ($1, 1, '{}')", [saved.cup]);
  await db.query("update participants set removed_at = now() where id = $1", [left["Иван"].id]);
  await db.query("delete from track_points where rider_id = (select rider_id from participants where id = $1)", [left["Иван"].id]);
  for (const crew of [saved, left]) await send(crew["Олег"], tracks()["Олег"]);
  await get(left["Анна"], "/v1/duels");
  assert.deepEqual([await winners(saved), await winners(left)], before);
});

test("точки только что пришедшей пачки видны во всех таблицах сразу", options, async () => {
  const crew = await newCrew();
  const anna = crew["Анна"];
  const see = async () => {
    const day = (await get(anna, `/v1/day?date=${DAY}`)).rows.find((row) => row.name === "Олег");
    const week = (await get(anna, "/v1/standings")).rows.find((row) => row.name === "Олег");
    const season = (await get(anna, "/v1/season")).rows.find((row) => row.name === "Олег");
    return [day.runs, week.vertical, season.vertical];
  };
  assert.deepEqual(await see(), [0, 0, 0]);
  await send(crew["Олег"], lap(NOON, { peakSpeed: 12 }));
  const first = await see();
  assert.equal(first[0], 1);
  assert.ok(first[1] > 0 && first[1] === first[2]);
  // Пачка раньше уже принятых точек: время последней точки дня не меняется.
  await send(crew["Олег"], lap(NOON - 3600, { peakSpeed: 12 }));
  const second = await see();
  assert.equal(second[0], 2);
  assert.ok(second[1] > first[1] && second[1] === second[2]);
  // Другой день на этот не влияет, а в зачёт кубка и сезона входит.
  await send(crew["Олег"], lap(noonOf(cupDate(-2)), { peakSpeed: 12 }));
  const third = await see();
  assert.equal(third[0], 2);
  assert.ok(third[1] > second[1] && third[1] === third[2]);
});

test("итоги дня и повтор, открытые всеми разом, у всех одинаковые; у другой группы — свои", options, async () => {
  const [crew, other] = [await newCrew(), await newCrew()];
  await send(crew["Олег"], tracks()["Олег"]);
  await send(other["Анна"], tracks()["Анна"]);
  for (const path of [`/v1/ceremony?date=${DAY}`, `/v1/replay?date=${DAY}`]) {
    const answers = await Promise.all([crew, other].flatMap((item) => ["Иван", "Олег", "Анна"].map((name) => get(item[name], path))));
    for (const answer of answers.slice(1, 3)) assert.deepEqual(answer, answers[0]);
    for (const answer of answers.slice(4)) assert.deepEqual(answer, answers[3]);
    assert.ok(JSON.stringify(answers[0]).includes("Олег") && !JSON.stringify(answers[0]).includes(other["Анна"].id));
    assert.ok(!JSON.stringify(answers[3]).includes(crew["Олег"].id));
  }
});

test("экран без новых точек не считает всё заново: запросов к базе немного", options, async () => {
  const crew = await newCrew();
  for (const [name, points] of Object.entries(tracks())) await send(crew[name], points);
  const paths = ["/v1/day", "/v1/standings", "/v1/season", "/v1/events"];
  for (const path of paths) await get(crew["Анна"], path);
  const query = db.query;
  const counts = {};
  try {
    for (const path of paths) {
      let count = 0;
      db.query = (...args) => {
        count += 1;
        return query.apply(db, args);
      };
      await get(crew["Анна"], path);
      counts[path] = count;
    }
  } finally {
    db.query = query;
  }
  // Раньше каждый участник за каждый день добавлял запрос: у 16 человек на шестой день — сотни на экран.
  for (const path of paths) assert.ok(counts[path] <= 40, JSON.stringify(counts));
});

test("база оборвала все соединения: сервер остаётся жив; при остановке начатый запрос доводится до ответа", options, async () => {
  const port = await new Promise((resolve) => {
    const probe = createServer().listen(0, () => {
      const free = probe.address().port;
      probe.close(() => resolve(free));
    });
  });
  const pool = await freshDb("late_index_test");
  const url = new URL(databaseUrl);
  url.searchParams.set("application_name", "late_index_test");
  url.searchParams.set("options", "-c search_path=late_index_test");
  const child = spawn(process.execPath, [fileURLToPath(new URL("../src/index.js", import.meta.url))], {
    env: { ...process.env, PORT: String(port), DATABASE_URL: url.href, AUTO_EVENTS: "0" },
    stdio: "ignore",
  });
  const health = () => fetch(`http://127.0.0.1:${port}/health`).then((res) => res.json()).catch(() => null);
  const untilUp = async () => {
    for (let attempt = 0; attempt < 100; attempt += 1) {
      if ((await health())?.db) return true;
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
    return false;
  };
  try {
    assert.ok(await untilUp(), "сервер поднялся");
    const cut = await pool.query("select pg_terminate_backend(pid) from pg_stat_activity where application_name = 'late_index_test'");
    assert.ok(cut.rowCount > 0);
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.equal(child.exitCode, null, "процесс не остановился");
    assert.ok(await untilUp());

    if (process.platform === "win32") return; // там сигнал останавливает процесс сразу, проверять нечего
    const lock = await pool.connect();
    await lock.query("begin; lock table riders in access exclusive mode");
    const slow = fetch(`http://127.0.0.1:${port}/v1/profile`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Света" }),
    });
    await new Promise((resolve) => setTimeout(resolve, 300));
    const stopped = new Promise((resolve) => child.once("exit", resolve));
    child.kill("SIGTERM");
    await new Promise((resolve) => setTimeout(resolve, 300));
    await lock.query("commit");
    lock.release();
    assert.equal((await slow).status, 201);
    assert.equal(await stopped, 0);
  } finally {
    child.kill();
    await pool.end();
  }
});

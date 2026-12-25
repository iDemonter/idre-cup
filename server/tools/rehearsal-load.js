// Замер: 16 телефонов опрашивают временный сервер одновременно, позади шесть полных дней кубка по пять часов записи.
//   node tools/rehearsal-load.js
// Нужен Docker. Рабочий сервер не участвует: стенд поднимается сам и удаляется в конце (rehearsal-kit.js).

import { call, docker, openStand, percentile, pool, skiing, sleep } from "./rehearsal-kit.js";

const DAYS = 6;
const HOURS = 5;
const PHONES = 16;
const ROUNDS = 3;

const started = Date.now();
const log = (text) => console.log(`${String(Math.round((Date.now() - started) / 1000)).padStart(3)} с  ${text}`);
const stand = await openStand();
try {
  const server = await stand.startServer({ env: { AUTO_EVENTS: "0" } });
  const api = (...args) => call(server.base, ...args);
  const today = new Intl.DateTimeFormat("sv-SE", { timeZone: "Europe/Stockholm" }).format(new Date());
  const morning = (offset) => Date.parse(`${today}T08:00:00Z`) / 1000 + offset * 86_400;
  const first = new Date(morning(1 - DAYS) * 1000).toISOString().slice(0, 10);

  const cup = (await api("POST", "/v1/cups", { body: { cupName: "Нагрузка", name: "Участник 1", startsOn: first } })).body;
  const phones = [{ token: cup.token }];
  for (let index = 2; index <= PHONES; index += 1) phones.push((await api("POST", "/v1/join", { body: { code: cup.cup.code, name: `Участник ${index}` } })).body);
  const ids = (await api("GET", "/v1/me", { token: cup.token })).body.participants.map((person) => person.id);

  // Прошлые дни кладутся прямо в базу: приём проверяет rehearsal.js. Одно катание на человека, по дням — со сдвигом.
  let points = 0;
  await pool(phones, 4, async (_phone, index) => {
    const day = skiing({ seed: index + 1, from: morning(0), to: morning(0) + HOURS * 3600, pace: 0.8 + index * 0.02 });
    const column = (position) => day.map((point) => point[position]);
    for (let offset = 1 - DAYS; offset <= 0; offset += 1) {
      const saved = await stand.db().query(
        `insert into track_points (rider_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
         select (select rider_id from participants where id = $1), to_timestamp(u.t + $8), u.lat, u.lon, u.alt, u.speed, u.acc
         from unnest($2::float8[], $3::float8[], $4::float8[], $5::real[], $6::real[], $7::real[]) as u(t, lat, lon, alt, speed, acc)`,
        [ids[index], ...[0, 1, 2, 3, 4, 5].map(column), offset * 86_400],
      );
      points += saved.rowCount;
    }
  });
  await stand.db().query("analyze track_points");
  log(`${PHONES} человек, ${DAYS} дней, ${points} точек`);

  const failures = [];
  const measure = async (path, token) => {
    const from = performance.now();
    const reply = await api("GET", path, { token });
    if (reply.status !== 200) failures.push(`${path}: ${reply.status}`);
    return performance.now() - from;
  };
  const cold = [];
  await server.ready();
  for (const path of ["/v1/standings", "/v1/day", "/v1/season"]) cold.push(`${path} ${Math.round(await measure(path, phones[0].token))} мс`);
  log(`первый запрос после запуска: ${cold.join(", ")}`);

  // Как в приложении: рейтинг, «Главная» и вкладка дуэлей спрашивают это вместе; рядом телефоны шлют свежие точки.
  const paths = ["/v1/me", "/v1/day", "/v1/standings", "/v1/crowns", "/v1/duels", "/v1/events", "/v1/season", "/v1/live", "/v1/games", "/v1/profile"];
  const times = new Map(paths.map((path) => [path, []]));
  const uploads = [];
  await api("POST", "/v1/events", { token: cup.token, body: { kind: "explore" } });
  let peak = 0;
  let wall = 0;
  for (let round = 0; round < ROUNDS; round += 1) {
    const from = performance.now();
    await Promise.all(phones.map(async (phone, index) => {
      const at = Date.now() / 1000 - 30;
      const fresh = Array.from({ length: 30 }, (_, second) => [at + second, 61.8881 + index * 1e-4, 12.8587, 800, 3, 5]);
      const sent = performance.now();
      const reply = await api("POST", "/v1/tracks", { token: phone.token, body: { points: fresh } });
      if (reply.status !== 200) failures.push(`/v1/tracks: ${reply.status}`);
      uploads.push(performance.now() - sent);
      await Promise.all(paths.map(async (path) => times.get(path).push(await measure(path, phone.token))));
    }));
    wall = Math.max(wall, performance.now() - from);
    const memory = await docker("stats", "--no-stream", "--format", "{{.MemUsage}}", server.name);
    peak = Math.max(peak, parseFloat(memory));
  }
  log(`${ROUNDS} волны: все ${PHONES} телефонов спрашивают ${paths.length} экранов в один миг, сразу после новых точек. Самая долгая волна ${Math.round(wall)} мс`);
  for (const [path, values] of [["POST /v1/tracks", uploads], ...times]) {
    console.log(`       ${path.padEnd(16)} середина ${String(Math.round(percentile(values, 0.5))).padStart(5)} мс, 95% ${String(Math.round(percentile(values, 0.95))).padStart(5)} мс`);
  }

  // Вечер: все разом открывают итоги дня и повтор.
  for (const path of ["/v1/ceremony", "/v1/replay"]) {
    const evening = await Promise.all(phones.map((phone) => measure(path, phone.token)));
    log(`${path} у всех разом: середина ${Math.round(percentile(evening, 0.5))} мс, самый долгий ${Math.round(Math.max(...evening))} мс`);
  }

  // Обычный час: экраны открыты у всех, каждый спрашивает раз в 20 секунд со своим сдвигом.
  const calm = [];
  const until = Date.now() + 12_000;
  await Promise.all(phones.map(async (phone, index) => {
    await sleep((index * 6000) / PHONES);
    while (Date.now() < until) {
      const next = sleep(6000); // втрое чаще приложения
      calm.push(...(await Promise.all(["/v1/day", "/v1/standings", "/v1/events", "/v1/duels"].map((path) => measure(path, phone.token)))));
      await next;
    }
  }));
  log(`экраны открыты у всех, опрос втрое чаще приложения: середина ${Math.round(percentile(calm, 0.5))} мс, 95% ${Math.round(percentile(calm, 0.95))} мс`);
  const restarts = await docker("inspect", "-f", "{{.RestartCount}}", server.name);
  log(`память сервера до ${Math.round(peak)} МБ из 256, падений ${restarts}, отказов ${failures.length} ${[...new Set(failures)].slice(0, 5).join("; ")}`);
  if (failures.length > 0) console.log((await server.logs()).split("\n").slice(-15).join("\n"));
  if (failures.length > 0 || restarts !== "0") process.exitCode = 1;
} finally {
  await stand.close();
}

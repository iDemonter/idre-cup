// Общее для репетиции поездки (rehearsal.js) и замера нагрузки (rehearsal-load.js): временный Postgres и настоящий
// образ сервера в Docker, перевод часов, треки. Всё, что создано, помечено меткой idre-rehearsal и удаляется в конце.
// Рабочего сервера и его базы здесь нет и быть не может: адреса — только свои контейнеры на 127.0.0.1.

import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import pg from "pg";
import { Phone, loadHill, ski } from "../test/day-sim.js";

const run = promisify(execFile);
export const docker = async (...args) => (await run("docker", args, { maxBuffer: 1 << 28 })).stdout.trim();
export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const here = (path) => fileURLToPath(new URL(path, import.meta.url));

/** Стенд: своя сеть, своя база, образ из server/Dockerfile с теми же ограничениями, что в docker-compose.yml. */
export async function openStand({ fakeClock = false } = {}) {
  const id = `idre-rehearsal-${process.pid}`;
  const image = "idre-rehearsal-api";
  await docker("build", "-q", "-t", image, here(".."));
  await docker("network", "create", "--label", "idre-rehearsal=1", id);
  await docker(
    "run", "-d", "--name", `${id}-db`, "--network", id, "--label", "idre-rehearsal=1", "-p", "127.0.0.1::5432",
    "-e", "POSTGRES_USER=idrecup", "-e", "POSTGRES_PASSWORD=rehearsal", "-e", "POSTGRES_DB=idrecup", "postgres:17-alpine",
  );
  const portOf = async (name, port) => (await docker("port", name, String(port))).split("\n")[0].split(":").at(-1);
  // Свои часы базы: функция now() из схемы rehearsal стоит раньше системной.
  const path = fakeClock ? `?options=${encodeURIComponent("-c search_path=public,rehearsal,pg_catalog")}` : "";
  const connect = async (database = "idrecup") => {
    const pool = new pg.Pool({ connectionString: `postgres://idrecup:rehearsal@127.0.0.1:${await portOf(`${id}-db`, 5432)}/${database}`, max: 4 });
    pool.on("error", () => {}); // базу перезапускают нарочно
    return pool;
  };
  const dbReady = async () => {
    for (let attempt = 0; attempt < 120; attempt += 1) {
      // Сначала образ поднимает временную базу без сети: готова та, что отвечает по TCP.
      const ok = await docker("exec", `${id}-db`, "pg_isready", "-h", "127.0.0.1", "-U", "idrecup", "-d", "idrecup").catch(() => "");
      if (ok.includes("accepting")) return;
      await sleep(250);
    }
    throw new Error("База не поднялась");
  };
  await dbReady();
  let db = await connect();
  if (fakeClock) {
    await db.query(`create schema rehearsal;
      create table rehearsal.clock (shift interval not null);
      insert into rehearsal.clock values ('0');
      create function rehearsal.now() returns timestamptz language sql stable
        as 'select pg_catalog.now() + (select shift from rehearsal.clock)'`);
  }

  let shift = 0;
  const servers = [];
  /** Сервер из образа. Второй нужен, чтобы проверить восстановленную базу. */
  async function startServer({ name = "api", database = "idrecup", env = {} } = {}) {
    const container = `${id}-${name}`;
    const args = ["run", "-d", "--name", container, "--network", id, "--label", "idre-rehearsal=1", "-p", "127.0.0.1::8080", "-p", "127.0.0.1::9999",
      "--restart", "unless-stopped", "--read-only", "--cap-drop", "ALL", "--memory", "256m",
      "-e", "APP_VERSION=rehearsal", "-e", `DATABASE_URL=postgres://idrecup:rehearsal@${id}-db:5432/${database}${path}`];
    for (const [key, value] of Object.entries(env)) args.push("-e", `${key}=${value}`);
    if (fakeClock) args.push("-v", `${here("rehearsal-clock.js")}:/clock/clock.mjs:ro`, "-e", "NODE_OPTIONS=--import=/clock/clock.mjs", "-e", `REHEARSAL_SHIFT=${shift}`);
    await docker(...args, image);
    const server = { name: container, base: "", clock: "" };
    server.address = async () => {
      server.base = `http://127.0.0.1:${await portOf(container, 8080)}`;
      server.clock = `http://127.0.0.1:${await portOf(container, 9999)}`;
    };
    server.ready = async () => {
      for (let attempt = 0; attempt < 240; attempt += 1) {
        await server.address().catch(() => {});
        const health = await fetch(`${server.base}/health`).then((res) => res.json()).catch(() => null);
        if (health?.db) {
          if (fakeClock) await fetch(`${server.clock}/?shift=${shift}`, { method: "POST" });
          return;
        }
        await sleep(100);
      }
      throw new Error(`Сервер не поднялся: ${await docker("logs", "--tail", "20", container)}`);
    };
    server.logs = async () => run("docker", ["logs", container], { maxBuffer: 1 << 28 }).then(({ stdout, stderr }) => stdout + stderr);
    server.remove = () => docker("rm", "-f", container);
    servers.push(server);
    await server.ready();
    return server;
  }

  return {
    id,
    db: () => db,
    dbReady,
    startServer,
    /** Перевести часы базы и серверов. Дальше время идёт само. */
    async setTime(seconds) {
      shift = Math.round(seconds * 1000 - Date.now());
      await db.query("update rehearsal.clock set shift = make_interval(secs => $1)", [shift / 1000]);
      await Promise.all(servers.map((server) => fetch(`${server.clock}/?shift=${shift}`, { method: "POST" }).catch(() => {})));
    },
    now: () => (Date.now() + shift) / 1000,
    async restartDb() {
      await docker("restart", "-t", "5", `${id}-db`);
      await dbReady();
      await db.end().catch(() => {});
      db = await connect();
    },
    /** То же, что делают backup.sh и восстановление из deploy.md: pg_dump → gzip → psql в новую базу. */
    async copyBase(target) {
      await docker("exec", `${id}-db`, "sh", "-c",
        `set -e; pg_dump -U idrecup -d idrecup | gzip > /tmp/copy.sql.gz; gunzip -c /tmp/copy.sql.gz | tail -n 5 | grep -q 'PostgreSQL database dump complete';
         createdb -U idrecup ${target}; gunzip -c /tmp/copy.sql.gz | psql -q -U idrecup -d ${target} -v ON_ERROR_STOP=1 > /dev/null`);
      return Number(await docker("exec", `${id}-db`, "stat", "-c", "%s", "/tmp/copy.sql.gz"));
    },
    async close() {
      await db.end().catch(() => {});
      for (const server of servers) await server.remove().catch(() => {});
      await docker("rm", "-f", "-v", `${id}-db`).catch(() => {});
      await docker("network", "rm", id).catch(() => {});
    },
  };
}

/** Запрос к серверу. Ответ с ошибкой не бросает исключение: его проверяет тот, кто спрашивал. */
export async function call(base, method, path, { token, body } = {}) {
  const res = await fetch(base + path, {
    method,
    headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, body: text.startsWith("{") ? JSON.parse(text) : text, bytes: text.length };
}

/** Работа пачкой: не больше width дел сразу. */
export async function pool(items, width, work) {
  const queue = [...items.entries()];
  await Promise.all(Array.from({ length: width }, async () => {
    for (let next = queue.shift(); next; next = queue.shift()) await work(next[1], next[0]);
  }));
}

export function percentile(values, share) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * share))] ?? 0;
}

// --- Треки.

const hill = loadHill();
const trails = JSON.parse(readFileSync(new URL("../config/trails.json", import.meta.url), "utf8")).trails;
const round = (value, digits) => Number(value.toFixed(digits));

/** Катание по настоящим трассам и лифтам Idre с шумом GPS (test/day-sim.js), точка в секунду, с from до to. */
export function skiing({ seed, from, to, pace }) {
  const phone = new Phone(hill, { seed, start: from });
  while (phone.t < to) ski(phone, 1, { pace });
  return phone.points
    .filter((point) => point.t < to)
    .map((point) => [point.t, round(point.lat, 6), round(point.lon, 6), round(point.alt, 1), round(point.speed, 2), point.acc]);
}

/** Спуск ровно по линии зачётной трассы: известны и трасса, и время на ней. */
export function trailRide(number, start, speed) {
  const { coords } = trails.find((item) => item.number === number);
  const lengths = coords.slice(1).map(([lat, lon], index) => Math.hypot((lat - coords[index][0]) * 111_320, (lon - coords[index][1]) * 52_456));
  const total = lengths.reduce((sum, length) => sum + length, 0);
  const points = [];
  for (let second = 0; ; second += 1) {
    const walked = Math.min(second * speed, total);
    let part = 0;
    let before = 0;
    while (part < lengths.length - 1 && walked > before + lengths[part]) before += lengths[part++];
    const share = lengths[part] ? (walked - before) / lengths[part] : 0;
    const [a, b] = [coords[part], coords[part + 1]];
    points.push([start + second, round(a[0] + (b[0] - a[0]) * share, 6), round(a[1] + (b[1] - a[1]) * share, 6), round(840 - (walked / total) * 160, 1), speed, 5]);
    if (walked >= total) return points;
  }
}


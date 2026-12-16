// Выдуманный день на склоне Idre Fjäll по настоящим линиям трасс и лифтов и настоящему рельефу:
// дорога на машине, подъёмы, спуски, очереди, обед в домике, дыры в записи. Со всеми грехами
// GPS телефона: место и высота плывут, в помещении прыгают, скорость бывает неизвестна.
// Нужен, чтобы проверять разбор трека без горы. Случайность с зерном: день каждый раз один и тот же.

import { readFileSync } from "node:fs";

const resource = (name) => JSON.parse(readFileSync(new URL(`../../app/IdreCup/Resources/${name}`, import.meta.url), "utf8"));

/** Модель горы: линии и высоты, метры от вершины. */
export function loadHill(suffix = "") {
  const data = resource(`pistes${suffix}.json`);
  const grid = resource(`terrain${suffix}.json`);
  const [lat0, lon0] = data.summit;
  const east = 111_320 * Math.cos((lat0 * Math.PI) / 180);
  const local = ([lat, lon]) => [(lon - lon0) * east, (lat - lat0) * 111_320];
  const world = ([x, y]) => [lat0 + y / 111_320, lon0 + x / east];
  const height = ([x, y]) => {
    const column = Math.min(Math.max((x - grid.west) / grid.step, 0), grid.cols - 1.001);
    const row = Math.min(Math.max((grid.north - y) / grid.step, 0), grid.rows - 1.001);
    const c = Math.floor(column);
    const r = Math.floor(row);
    const at = (rr, cc) => grid.heights[rr * grid.cols + cc] / 10;
    const top = at(r, c) * (1 - column + c) + at(r, c + 1) * (column - c);
    const bottom = at(r + 1, c) * (1 - column + c) + at(r + 1, c + 1) * (column - c);
    return grid.base + top * (1 - row + r) + bottom * (row - r);
  };
  const oriented = (coords, downhill) => {
    const line = coords.map(local);
    return height(line[0]) > height(line.at(-1)) === downhill ? line : line.reverse();
  };
  return { data, local, world, height, oriented };
}

export function random(seed) {
  let state = seed >>> 0;
  const uniform = () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const normal = () => Math.sqrt(-2 * Math.log(uniform() || 1e-9)) * Math.cos(2 * Math.PI * uniform());
  return { uniform, normal };
}

/** Запись телефона: раз в секунду точка с шумом. Возвращает ещё и правду: что было на самом деле. */
export class Phone {
  constructor(hill, { seed = 1, start = Date.UTC(2026, 11, 28, 8, 0) / 1000, noise = 1 } = {}) {
    this.hill = hill;
    this.rng = random(seed);
    this.t = start;
    this.noise = noise;
    this.points = [];
    this.truth = [];
    this.drift = { x: 0, y: 0, z: 0 };
    this.place = [0, 0];
    this.silent = 0;
  }

  /** Плавающая ошибка: держится tau секунд, размах sigma. */
  wander(key, sigma, tau) {
    const keep = Math.exp(-1 / tau);
    this.drift[key] = this.drift[key] * keep + this.rng.normal() * sigma * Math.sqrt(1 - keep * keep);
    return this.drift[key] * this.noise;
  }

  tick(place, speed, { indoor = false, altitude = null } = {}) {
    this.place = place;
    this.t += 1;
    const dx = this.wander("x", indoor ? 18 : 4, indoor ? 40 : 30);
    const dy = this.wander("y", indoor ? 18 : 4, indoor ? 40 : 30);
    const dz = this.wander("z", indoor ? 9 : 2.5, indoor ? 240 : 60);
    if (this.silent > 0) {
      this.silent -= 1;
      return;
    }
    const [lat, lon] = this.hill.world([place[0] + dx, place[1] + dy]);
    const known = indoor ? this.rng.uniform() > 0.5 : true;
    this.points.push({
      t: this.t,
      lat,
      lon,
      alt: altitude ?? this.hill.height(place) + dz,
      speed: known ? Math.max(0, speed + this.rng.normal() * 0.3 * this.noise) : -1,
      acc: indoor ? 35 : 5,
    });
  }

  /** Едем вдоль линии. speed — число или функция доли пути; turns — размах поворотов, м. */
  travel(line, speed, { kind = null, name = null, turns = 0 } = {}) {
    const lengths = line.slice(1).map((point, index) => Math.hypot(point[0] - line[index][0], point[1] - line[index][1]));
    const total = lengths.reduce((sum, length) => sum + length, 0);
    const start = this.t;
    let walked = 0;
    while (walked < total) {
      let rest = walked;
      let part = 0;
      while (part < lengths.length - 1 && rest > lengths[part]) rest -= lengths[part++];
      const share = lengths[part] ? Math.min(rest / lengths[part], 1) : 0;
      const [a, b] = [line[part], line[part + 1]];
      const side = turns * Math.sin(walked / 14);
      const nx = lengths[part] ? -(b[1] - a[1]) / lengths[part] : 0;
      const ny = lengths[part] ? (b[0] - a[0]) / lengths[part] : 0;
      const now = Math.max(typeof speed === "function" ? speed(walked / total) : speed, 0);
      this.tick([a[0] + (b[0] - a[0]) * share + nx * side, a[1] + (b[1] - a[1]) * share + ny * side], now);
      walked += Math.max(now, 0.2);
    }
    this.place = line.at(-1);
    if (kind) this.truth.push({ kind, name, start, end: this.t, vertical: Math.abs(this.hill.height(line.at(-1)) - this.hill.height(line[0])) });
  }

  wait(seconds, options) {
    for (let second = 0; second < seconds; second += 1) this.tick(this.place, 0, options);
  }

  /** Телефон молчит: точек нет, время идёт. */
  hole(seconds) {
    this.silent = seconds;
  }
}

/** Скорость лифта, м/с. */
const LIFT_SPEED = { chair_lift: 4.8, gondola: 5, cable_car: 9, platter: 3, "t-bar": 3, drag_lift: 3, magic_carpet: 0.7 };

const far = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);

/** Катаемся: от места, где стоим, к ближайшему большому лифту, наверх, вниз по одной из трасс, и так laps раз. */
export function ski(phone, laps, { pace = 1 } = {}) {
  const { hill, rng } = phone;
  const lifts = hill.data.lifts
    .filter((lift) => LIFT_SPEED[lift.kind] > 1 && lift.length > 450)
    .map((lift) => ({ ...lift, line: hill.oriented(lift.coords, false) }));
  const pistes = hill.data.pistes.filter((piste) => piste.length > 400).map((piste) => ({ ...piste, line: hill.oriented(piste.coords, true) }));
  let last = null;
  for (let lap = 0; lap < laps; lap += 1) {
    const options = lifts
      .map((lift) => ({ lift, gap: far(lift.line[0], phone.place), down: pistes.filter((piste) => far(piste.line[0], lift.line.at(-1)) < 200 && hill.height(piste.line[0]) <= hill.height(lift.line.at(-1)) + 8 && piste.id !== last) }))
      .filter((option) => option.down.length > 0)
      .sort((a, b) => a.gap - b.gap);
    const { lift, down } = options[0];
    // Докатиться до лифта, постоять в очереди.
    phone.travel([phone.place, lift.line[0]], 3, { kind: hill.height(phone.place) - hill.height(lift.line[0]) >= 20 ? "run" : null, name: "перегон" });
    phone.wait(20 + rng.uniform() * 150);
    // Кресло иногда останавливают.
    const stopAt = rng.uniform() < 0.4 ? rng.uniform() : 2;
    const half = Math.max(1, Math.floor(lift.line.length * Math.min(stopAt, 1)));
    if (stopAt <= 1 && half < lift.line.length - 1) {
      const start = phone.t;
      phone.travel(lift.line.slice(0, half + 1), LIFT_SPEED[lift.kind]);
      phone.wait(45);
      phone.travel(lift.line.slice(half), LIFT_SPEED[lift.kind]);
      phone.truth.push({ kind: "lift", name: lift.name, start, end: phone.t, vertical: hill.height(lift.line.at(-1)) - hill.height(lift.line[0]) });
    } else {
      phone.travel(lift.line, LIFT_SPEED[lift.kind], { kind: "lift", name: lift.name });
    }
    const piste = down[Math.floor(rng.uniform() * down.length)];
    last = piste.id;
    phone.travel([phone.place, piste.line[0]], 2);
    phone.wait(15 + rng.uniform() * 60);
    const peak = (9 + rng.uniform() * 10) * pace;
    const wave = rng.uniform() * 6;
    // Иногда передышка посреди трассы.
    const rest = rng.uniform() < 0.5 ? 0.3 + rng.uniform() * 0.4 : 2;
    let rested = false;
    const speed = (share) => {
      if (!rested && share > rest) {
        rested = true;
        phone.wait(30 + rng.uniform() * 90);
      }
      return 3 + (peak - 3) * Math.sin(Math.max(share, 0.03) * Math.PI) ** 0.5 * (0.85 + 0.15 * Math.sin(share * 25 + wave));
    };
    phone.travel(piste.line, speed, { kind: "run", name: piste.name, turns: 6 });
  }
}

/** Машина по кольцу вокруг горы: дорога с подъёмами и спусками, 50–80 км/ч. */
export function drive(phone, line, kmh = 70) {
  const peak = kmh / 3.6;
  phone.travel(line, (share) => Math.max(4, peak * Math.min(1, share * 12, (1 - share) * 12) * (0.9 + 0.1 * Math.sin(share * 40))), { kind: "car" });
}

// Разбор трека на выдуманном, но правдоподобном дне (day-sim.js): настоящие трассы, лифты и рельеф Idre,
// шум GPS, домик, машина. Настоящих записей со склона пока нет.

import assert from "node:assert/strict";
import { test } from "node:test";
import { analyze } from "../src/analyzer.js";
import { Phone, drive, loadHill, ski } from "./day-sim.js";

const hill = loadHill();
const SKICENTER = [-1239, -389];
// Дорога вокруг горы к Skicenter: с подъёмами и спусками.
const ROAD = [[-5500, -3000], [-4200, -2400], [-3000, -1500], [-1800, -900], SKICENTER];
const RING = [...ROAD, [-2500, -1200], [-3800, 500], [-2000, 2400], [300, 2600], [2400, 1200]];

const bottomOf = (code) => hill.oriented(hill.data.lifts.find((lift) => lift.code === code).coords, false)[0];
const phoneAt = (place, seed) => {
  const phone = new Phone(hill, { seed });
  phone.place = place;
  return phone;
};
const lifts = (list) => list.filter((item) => item.kind === "lift");
const overlap = (a, b) => Math.min(a.end, b.end) - Math.max(a.start, b.start);

/** Каждый подъём найден один раз, между подъёмами ровно один спуск, перепад сходится. */
function checkSkiing(phone, stats) {
  const rides = lifts(phone.truth);
  const found = lifts(stats.segments);
  assert.equal(found.length, rides.length, "подъёмы");
  for (const [index, ride] of rides.entries()) {
    assert.ok(overlap(ride, found[index]) > 0.9 * (ride.end - ride.start), `подъём ${ride.name}`);
    assert.ok(Math.abs(found[index].vertical - ride.vertical) < 20, `перепад ${ride.name}: ${found[index].vertical} вместо ${ride.vertical}`);
  }
  for (let index = 0; index + 1 < rides.length; index += 1) {
    const until = rides[index + 1].start;
    const runs = stats.segments.filter((item) => item.kind === "run" && item.start >= rides[index].end - 30 && item.end <= until + 30);
    assert.ok(runs.length >= 1, `после ${rides[index].name} есть спуск`);
  }
}

test("разбор: катание четырёх разных дней, подъёмы и спуски находятся все", () => {
  for (const seed of [1, 2, 3, 4]) {
    const phone = phoneAt(bottomOf("H"), seed);
    ski(phone, 14);
    const stats = analyze(phone.points);
    checkSkiing(phone, stats);
    assert.ok(stats.runs >= 13 && stats.runs <= 16, `спусков ${stats.runs}`);
    assert.ok(stats.topSpeed * 3.6 < 72, `скорость ${stats.topSpeed * 3.6}`);
  }
});

test("разбор: обед в домике не даёт спусков, хотя высота и место плывут", () => {
  for (const seed of [1, 2, 3, 4, 5, 6]) {
    const phone = phoneAt(SKICENTER, seed);
    phone.wait(3500, { indoor: true });
    assert.deepEqual(analyze(phone.points).segments, [], `зерно ${seed}`);
  }
});

test("разбор: неизвестная высота (0) — не пропасть в 660 метров", () => {
  const phone = phoneAt(SKICENTER, 5);
  for (let part = 0; part < 60; part += 1) phone.wait(20, part % 3 ? { indoor: true } : { indoor: true, altitude: 0 });
  assert.deepEqual(analyze(phone.points).segments, []);
});

test("разбор: машина — не спуск и не подъём", () => {
  for (const kmh of [40, 60, 80]) {
    const phone = phoneAt(RING[0], 7);
    drive(phone, RING, kmh);
    const stats = analyze(phone.points);
    assert.deepEqual(stats.segments, [], `${kmh} км/ч`);
    assert.equal(stats.topSpeed, 0);
    assert.ok(stats.totalDistance < 500, "дорога в путь дня не входит");
  }
});

test("разбор: целый день — дорога, катание, обед, катание, дорога домой", () => {
  const phone = phoneAt(ROAD[0], 11);
  drive(phone, ROAD);
  phone.wait(600); // ботинки
  ski(phone, 6);
  phone.travel([phone.place, SKICENTER], 3);
  phone.truth.push({ kind: "run", name: "к обеду", start: 0, end: 0, vertical: 0 });
  phone.wait(3000, { indoor: true });
  ski(phone, 6);
  phone.travel([phone.place, SKICENTER], 3);
  phone.wait(600);
  const skiingEnds = phone.t;
  drive(phone, [...ROAD].reverse());
  const stats = analyze(phone.points);
  assert.equal(lifts(stats.segments).filter((item) => item.start < skiingEnds).length >= 12, true);
  assert.ok(stats.segments.every((item) => item.end <= skiingEnds), "после катания ничего");
  assert.ok(stats.segments[0].start > phone.points[0].t + 300, "до катания ничего");
  assert.ok(stats.topSpeed * 3.6 < 72, "рекорд скорости поставлен не на машине");
});

test("разбор: канатная дорога Åre едет быстро, но это подъём, а не машина", () => {
  const are = loadHill("-are");
  const cable = are.data.lifts.find((lift) => lift.kind === "cable_car");
  const line = are.oriented(cable.coords, false);
  // Кабина едет по тросу, а не по рельефу: высота между станциями растёт ровно.
  const [low, high] = [are.height(line[0]), are.height(line.at(-1))];
  const span = Math.hypot(line.at(-1)[0] - line[0][0], line.at(-1)[1] - line[0][1]);
  const wire = (place) => low + (high - low) * Math.min(1, Math.hypot(place[0] - line[0][0], place[1] - line[0][1]) / span);
  const phone = new Phone({ ...are, height: wire }, { seed: 3 });
  phone.place = line[0];
  phone.wait(120);
  phone.travel(line, 9, { kind: "lift", name: cable.name });
  phone.wait(60);
  const stats = analyze(phone.points);
  assert.equal(stats.segments.length, 1);
  assert.equal(stats.segments[0].kind, "lift");
});

test("разбор: дыра в записи посреди дня не рождает спусков", () => {
  const phone = phoneAt(bottomOf("H"), 8);
  ski(phone, 3);
  phone.hole(400);
  ski(phone, 3);
  const stats = analyze(phone.points);
  assert.ok(stats.runs <= 8, `спусков ${stats.runs}`);
  assert.ok(stats.segments.every((item) => item.vertical < 420));
});

test("разбор: целый день записи считается быстро", () => {
  const phone = phoneAt(bottomOf("H"), 9);
  ski(phone, 45);
  assert.ok(phone.points.length > 20_000);
  const started = performance.now();
  analyze(phone.points);
  assert.ok(performance.now() - started < 1000);
});

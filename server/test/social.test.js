// Паровоз, ставки зрителей и антипризы: чистые функции, база не нужна.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { antiprizes, apartness, betScores, findTrains, longestBreak, trainPoints, trainScores } from "../src/social.js";

const rules = JSON.parse(readFileSync(new URL("../config/rules.json", import.meta.url), "utf8"));
const train = rules.train;
const run = (id, number, start) => ({ id, number, start, seconds: 60 });

test("паровоз: трое в окне — состав, двое — нет", () => {
  assert.deepEqual(findTrains([run("a", 28, 0), run("b", 28, 20)], train), [], "двое — это автогонка, не паровоз");
  const three = findTrains([run("a", 28, 0), run("b", 28, 20), run("c", 28, 60)], train);
  assert.equal(three.length, 1);
  assert.deepEqual(three[0].ids, ["a", "b", "c"]);
  assert.equal(three[0].points, 1);
  assert.deepEqual(findTrains([run("a", 28, 0), run("b", 28, 20), run("c", 28, 61)], train), [], "третий опоздал на секунду");
  assert.deepEqual(findTrains([run("a", 28, 0), run("b", 28, 20), run("c", 29, 30)], train), [], "третий на другой трассе");
});

test("паровоз: длиннее состав — больше очков, но не выше потолка", () => {
  assert.equal(trainPoints(2, train), 0);
  assert.equal(trainPoints(3, train), 1);
  assert.equal(trainPoints(4, train), 2);
  assert.equal(trainPoints(8, train), 2, "потолок таблицы");
  const five = findTrains(["a", "b", "c", "d", "e"].map((id, index) => run(id, 28, index * 10)), train);
  assert.equal(five[0].ids.length, 5);
  assert.equal(five[0].points, 2);
});

test("паровоз: один человек в составе считается один раз, окно идёт от первого старта", () => {
  // «a» проехал трассу дважды подряд: второго участника он не заменяет.
  assert.deepEqual(findTrains([run("a", 28, 0), run("a", 28, 40), run("b", 28, 50)], train), []);
  // Цепочка 0, 50, 100: от первого до третьего 100 секунд — состава нет.
  assert.deepEqual(findTrains([run("a", 28, 0), run("b", 28, 50), run("c", 28, 100)], train), []);
  // Два состава на одной трассе в разное время.
  const two = findTrains([...["a", "b", "c"].map((id) => run(id, 28, 0)), ...["a", "b", "c"].map((id) => run(id, 28, 3600))], train);
  assert.equal(two.length, 2);
});

test("паровоз: дневные пределы — раз на трассу и не больше трёх в день", () => {
  const all = ["a", "b", "c"];
  const sameTrail = findTrains([0, 1000, 2000, 3000].flatMap((start) => all.map((id) => run(id, 28, start))), train);
  assert.equal(sameTrail.length, 4);
  assert.deepEqual(trainScores(sameTrail, train).get("a"), { points: 1, count: 1 }, "одну трассу не набить");

  const manyTrails = findTrains([20, 24, 26, 28, 31].flatMap((number, index) => all.map((id) => run(id, number, index * 1000))), train);
  assert.equal(manyTrails.length, 5);
  assert.deepEqual(trainScores(manyTrails, train).get("a"), { points: 3, count: 3 }, "в зачёт идут три состава");

  // В зачёт идут самые длинные: четвёрка на 28-й важнее троек.
  const mixed = findTrains(
    [
      ...all.map((id) => run(id, 20, 0)),
      ...all.map((id) => run(id, 24, 1000)),
      ...all.map((id) => run(id, 26, 2000)),
      ...[...all, "d"].map((id) => run(id, 28, 3000)),
    ],
    train,
  );
  assert.deepEqual(trainScores(mixed, train).get("a"), { points: 4, count: 3 });
  assert.deepEqual(trainScores(mixed, train).get("d"), { points: 2, count: 1 });
  assert.equal(trainScores(mixed, train).get("x"), undefined, "кто не ехал в составе, очков не получает");
});

test("ставки: угадал +1, не угадал −1, ничья возвращает", () => {
  const scores = betScores([
    { participantId: "anna", pickId: "oleg", winnerId: "oleg", stake: 1 },
    { participantId: "anna", pickId: "ivan", winnerId: "max", stake: 1 },
    { participantId: "julia", pickId: "ivan", winnerId: "max", stake: 1 },
    { participantId: "julia", pickId: "ivan", winnerId: null, stake: 1 },
  ]);
  assert.deepEqual(scores.get("anna"), { points: 0, won: 1, lost: 1 });
  assert.deepEqual(scores.get("julia"), { points: -1, won: 0, lost: 1 });
});

// Точки раз в 5 секунд: едет со скоростью speed, стоит при speed = 0.
function track(from, to, { lat = 61.888, lon = 12.858, speed = 8 } = {}) {
  const points = [];
  for (let t = from; t <= to; t += 5) points.push({ t, lat: lat + ((t - from) * speed) / 111_320 / 50, lon, speed });
  return points;
}

test("антипризы: самый долгий перерыв считает и стоянку, и молчание записи", () => {
  const moving = track(0, 600);
  assert.equal(longestBreak(moving, 0, 600, 1.5), 0);
  const lunch = [...track(0, 600), ...track(605, 2405, { speed: 0 }), ...track(2410, 3000)];
  assert.ok(Math.abs(longestBreak(lunch, 0, 3000, 1.5) - 1805) <= 10, "обед полчаса");
  const paused = [...track(0, 600), ...track(2400, 3000)];
  assert.ok(Math.abs(longestBreak(paused, 0, 3000, 1.5) - 1800) <= 10, "запись молчала полчаса");
  assert.equal(longestBreak(lunch, 0, 600, 1.5), 0, "вне отрезка от первого до последнего спуска не считаем");
});

test("антипризы: потеряшка — дальше всех от остальных, нужно трое на склоне", () => {
  const near = { points: track(0, 1200) };
  const alsoNear = { points: track(0, 1200, { lon: 12.859 }) };
  const far = { points: track(0, 1200, { lon: 12.9 }) };
  assert.ok(apartness(far, [near, alsoNear], 60, 10) > 2000);
  assert.ok(apartness(near, [alsoNear, far], 60, 10) < apartness(far, [near, alsoNear], 60, 10));
  assert.equal(apartness(far, [near], 60, 10), null, "с одним соседом не считаем");
  assert.equal(apartness({ points: track(0, 120) }, [near, alsoNear], 60, 10), null, "слишком мало общих минут");
});

const anti = rules.evening.antiprizes;
const rider = (id, name, extra = {}) => ({
  id,
  name,
  firstLift: 1000,
  firstRun: 1300,
  lastRun: 20_000,
  topSpeed: 15,
  trails: 0,
  points: track(1300, 3000),
  ...extra,
});

test("антипризы: каждому катавшемуся по одному, пока есть кто-то без антиприза", () => {
  const riders = [
    // Иван лучший сразу в двух: раньше всех и позже всех.
    rider("i", "Иван", { firstLift: 900, lastRun: 30_000, topSpeed: 20, trails: 3 }),
    rider("o", "Олег", { firstLift: 950, lastRun: 29_000, topSpeed: 18, trails: 2 }),
    rider("a", "Анна", { firstLift: 1100, lastRun: 21_000, topSpeed: 12, trails: 1 }),
  ];
  const prizes = antiprizes(riders, anti, 1.5);
  const who = Object.fromEntries(prizes.map((prize) => [prize.kind, prize.name]));
  assert.equal(who.lark, "Иван");
  assert.equal(who.lastHero, "Олег", "Иван уже с антипризом — берём следующего");
  assert.equal(new Set(prizes.slice(0, 3).map((prize) => prize.id)).size, 3, "первые три антиприза у троих разных");
  assert.ok(riders.every((one) => prizes.some((prize) => prize.id === one.id)), "назвали каждого");
  assert.equal(who.tourist, undefined, "без долгого перерыва «Туриста» нет");
});

test("антипризы: один катавшийся, никто не катался, день без трека у участника", () => {
  assert.deepEqual(antiprizes([], anti, 1.5), []);
  const alone = antiprizes([rider("i", "Иван", { trails: 2 })], anti, 1.5);
  assert.ok(alone.length >= 1);
  assert.ok(alone.every((prize) => prize.name === "Иван"));
  assert.ok(!alone.some((prize) => prize.kind === "lost" || prize.kind === "slow"), "сравнивать не с кем");
  // Кто не катался, в список катавшихся не попадает и антиприз не получает.
  const two = antiprizes([rider("i", "Иван"), rider("o", "Олег", { firstLift: 800 })], anti, 1.5);
  assert.ok(two.every((prize) => ["Иван", "Олег"].includes(prize.name)));
  assert.equal(two.find((prize) => prize.kind === "lark").name, "Олег");
});

test("антипризы: турист и коллекционер получают значения", () => {
  const lunch = [...track(1300, 2000), ...track(2005, 4405, { speed: 0 }), ...track(4410, 5000)];
  const prizes = antiprizes(
    [rider("i", "Иван", { points: lunch, lastRun: 5000, trails: 4 }), rider("o", "Олег", { firstLift: 900, lastRun: 3000 })],
    anti,
    1.5,
  );
  const tourist = prizes.find((prize) => prize.kind === "tourist");
  assert.equal(tourist.name, "Иван");
  assert.ok(Math.abs(tourist.value - 40) <= 1, `перерыв ${tourist.value} мин`);
});

test("антипризы: лишние награды расходятся по разным людям, жаворонок — самый ранний выход на склон", () => {
  // Анна лучшая и в «Коллекционере», и в «Тихоходе», но у всех уже по антипризу: второй уходит следующему.
  const riders = [
    rider("a", "Анна", { firstLift: 5000, firstRun: 900, lastRun: 10_000, topSpeed: 10, trails: 5 }),
    rider("i", "Иван", { firstLift: 1000, lastRun: 30_000, topSpeed: 11, trails: 4 }),
  ];
  const prizes = antiprizes(riders, anti, 1.5);
  assert.equal(prizes.find((prize) => prize.kind === "lark").name, "Анна", "первый спуск раньше первого записанного подъёма");
  const perPerson = new Map();
  for (const prize of prizes) perPerson.set(prize.name, (perPerson.get(prize.name) ?? 0) + 1);
  assert.ok(Math.abs((perPerson.get("Анна") ?? 0) - (perPerson.get("Иван") ?? 0)) <= 1, JSON.stringify([...perPerson]));
});

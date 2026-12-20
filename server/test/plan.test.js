// Личный план: проверка формата без базы. Координаты и даты здесь выдуманные.

import assert from "node:assert/strict";
import { test } from "node:test";
import { cleanPlan, PlanError } from "../src/plan.js";

const lesson = {
  title: "Лыжная школа",
  who: "дети",
  group: "Группа 1",
  from: "2027-02-15",
  to: "2027-02-19",
  start: "10:00",
  end: "11:30",
  place: { name: "Сбор у подъёмника", lat: 61.89, lon: 12.83 },
};

test("план: жильё и занятия проходят, лишние поля отбрасываются", () => {
  const plan = cleanPlan({
    stay: { title: " Наш  домик ", lat: 61.88, lon: 12.84, from: "2027-02-14", to: "2027-02-21", note: "лишнее" },
    lessons: [{ ...lesson, price: 1000 }],
    booking: "лишнее",
  });
  assert.deepEqual(plan.stay, { title: "Наш домик", lat: 61.88, lon: 12.84, from: "2027-02-14", to: "2027-02-21" });
  assert.equal(plan.lessons.length, 1);
  assert.equal(plan.lessons[0].price, undefined);
  assert.deepEqual(plan.lessons[0].place, { name: "Сбор у подъёмника", lat: 61.89, lon: 12.83 });
  assert.equal(plan.booking, undefined);
});

test("план: только занятия, без жилья; who и group необязательны", () => {
  const plan = cleanPlan({ lessons: [{ ...lesson, who: undefined, group: "" }] });
  assert.equal(plan.stay, null);
  assert.equal(plan.lessons[0].who, null);
  assert.equal(plan.lessons[0].group, null);
});

test("план: ошибки формата", () => {
  const bad = [
    null,
    [],
    {},
    { stay: { title: "Домик", lat: 61.88, from: "2027-02-14", to: "2027-02-21" } },
    { stay: { title: "Домик", lat: 61.88, lon: 12.84, from: "2027-02-21", to: "2027-02-14" } },
    { lessons: [{ ...lesson, start: "11:30", end: "10:00" }] },
    { lessons: [{ ...lesson, start: "9:00" }] },
    { lessons: [{ ...lesson, from: "4 января" }] },
    { lessons: [{ ...lesson, place: { name: "Сбор" } }] },
    { lessons: [{ ...lesson, title: "x".repeat(41) }] },
    { lessons: Array(7).fill(lesson) },
  ];
  for (const raw of bad) assert.throws(() => cleanPlan(raw), PlanError, JSON.stringify(raw));
});

// Программа и часы курорта по дням (docs/spec-additions-resort-day-2026-12.md).
// Таблица — config/resort-day.json: её вносят вручную по сайту курорта, формат описан в ней самой.
// Здесь она разворачивается по датам. Что уже прошло и что сейчас открыто, считает телефон: ответ живёт у него без связи.

import { readFileSync } from "node:fs";

const DAY_MS = 86_400_000;
/** Сколько дней можно спросить за раз. */
export const MAX_DAYS = 14;

export const loadResortDays = () => JSON.parse(readFileSync(new URL("../config/resort-day.json", import.meta.url), "utf8")).resorts;

const time = (date) => Date.parse(`${date}T00:00:00Z`);
const shift = (date, days) => new Date(time(date) + days * DAY_MS).toISOString().slice(0, 10);

/** День недели по ISO: 1 — понедельник, 7 — воскресенье. */
export const weekdayOf = (date) => new Date(time(date)).getUTCDay() || 7;

/** Номер недели по ISO: так недели считает курорт («vecka 2–6»). Неделя принадлежит году своего четверга. */
export function weekOf(date) {
  const thursday = time(date) + (4 - weekdayOf(date)) * DAY_MS;
  const newYear = Date.UTC(new Date(thursday).getUTCFullYear(), 0, 1);
  return Math.floor((thursday - newYear) / DAY_MS / 7) + 1;
}

function inWeeks(week, list) {
  return list.some((item) => {
    if (!Array.isArray(item)) return item === week;
    const [first, last] = item;
    return first <= last ? week >= first && week <= last : week >= first || week <= last;
  });
}

/** Действует ли строка таблицы в этот день: нужны все указанные в ней условия. */
export function applies(rule, date) {
  if (rule.from && date < rule.from) return false;
  if (rule.to && date > rule.to) return false;
  if (rule.dates && !rule.dates.includes(date)) return false;
  if (rule.except?.includes(date)) return false;
  if (rule.days && !rule.days.includes(weekdayOf(date))) return false;
  return !rule.weeks || inWeeks(weekOf(date), rule.weeks);
}

/** События дня по времени начала. */
export function programOn(table, date) {
  const found = table.program.flatMap(({ when, ...event }) =>
    when.filter((rule) => applies(rule, date)).map((rule) => ({ ...event, ...rule })));
  return found
    .map((item) => ({
      id: item.id,
      title: item.title,
      original: item.original,
      start: item.start,
      end: item.end ?? null,
      place: item.place,
      map: item.map ?? null,
      note: item.note ?? null,
      price: item.price ?? null,
      booking: item.booking ? table.booking : null,
      text: item.text,
    }))
    .sort((a, b) => a.start.localeCompare(b.start) || a.title.localeCompare(b.title, "ru"));
}

/** Часы места в этот день: решает последняя подходящая строка. opens = null — закрыто, closes = null — до позднего. */
export function hoursOn(place, date) {
  const rule = place.when.findLast((item) => applies(item, date));
  const opens = rule && !rule.closed ? rule.opens : null;
  return { id: place.id, opens, closes: opens ? rule.closes ?? null : null, note: opens ? rule.note ?? null : null };
}

/** Дни с from, для которых есть данные: вне сезона таблицы дней нет. */
export function daysFrom(table, from, count) {
  return Array.from({ length: count }, (_, index) => shift(from, index))
    .filter((date) => date >= table.from && date <= table.to)
    .map((date) => ({
      date,
      program: programOn(table, date),
      hours: table.hours.map((place) => hoursOn(place, date)),
    }));
}

/** Ответ GET /v1/resorts/:resort/days. Таблицы для курорта нет — пустые списки. */
export function resortDays(resort, table, from, count) {
  return {
    resort: { id: resort.id, name: resort.name },
    source: table?.source ?? null,
    checkedAt: table?.checkedAt ?? null,
    places: (table?.hours ?? []).map(({ id, name, group, place, labels, menu }) => ({ id, name, group, place, labels: labels ?? [], menu: menu ?? null })),
    days: table ? daysFrom(table, from, count) : [],
  };
}

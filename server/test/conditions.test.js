// Разбор страниц курортов на сохранённых образцах (без сети).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { closingTime, dayState, htmlLines, mergeSkistar, parseDateRange, parseEdsasdalen, parseFlottsbro, parseHours, parseIdre, parseSkiStockholm, parseSkistar, summarizeForecast } from "../src/conditions.js";

const lines = (name) => readFileSync(new URL(`./fixtures/${name}`, import.meta.url), "utf8").split(/\r?\n/).filter(Boolean);

test("htmlLines: теги, скрипты и сущности", () => {
  assert.deepEqual(htmlLines("<div>Temperatur &amp; vind</div><script>x()</script><p> 5&nbsp;m/s </p><b>&#246;ppen</b>"), ["Temperatur & vind", "5 m/s", "öppen"]);
});

test("часы работы: каждый день и по дням недели", () => {
  assert.deepEqual(parseHours("🕘 09.00-17.00"), { opens: "09:00", closes: "17:00", days: null });
  assert.deepEqual(parseHours("🕘 Mån–tors 09.00-17.00").days, [1, 2, 3, 4]);
  assert.deepEqual(parseHours("Fre–sön 07.00–19.00"), { opens: "07:00", closes: "19:00", days: [5, 6, 0] });
  assert.equal(parseHours("Öppnar 8 februari"), null);
});

test("Idre Fjäll: счётчики, снег, погода, лифты с часами", () => {
  const status = parseIdre(lines("idre-status.txt"));
  assert.deepEqual(status.lifts, { open: 2, total: 24 });
  assert.deepEqual(status.snow, { piste: 45, terrain: 38, fresh: 4 });
  assert.deepEqual(status.weather.top, { temp: -12, wind: 6, gust: 9, direction: "NV" });
  assert.equal(status.liftList.length, 3);
  const tall = status.liftList.find((lift) => lift.code === "L");
  assert.equal(tall.hours.length, 2);
  assert.equal(tall.status, "open");
  assert.equal(status.liftList.find((lift) => lift.code === "G").comment, "Vind");
  assert.equal(closingTime(status, 2), "16:00", "вторник: Nord 6:an и Talliften до 16:00");
  assert.equal(closingTime(status, 6), "16:30", "суббота: Talliften до 16:30");
});

test("SkiStar: лифты, трассы, часы без вечернего катания, погода, снег", () => {
  const status = parseSkistar(lines("skistar-are-by.txt"));
  // Открытые считаем по списку: счётчик в заголовке («3 av 16 … för säsongen») — про сезон, а не про сегодня.
  assert.deepEqual(status.lifts, { open: 3, total: 4 });
  assert.deepEqual(status.pistes, { open: 2, total: 3 });
  assert.deepEqual(status.liftList.map((lift) => [lift.code, lift.status]), [["Å22", "open"], ["Å30", "closed"], ["Å33", "open"], ["Å40", "open"]]);
  assert.deepEqual(status.pisteList.map((piste) => piste.ref), ["31", "32", "57"]);
  assert.equal(status.hours.find((rule) => rule.code === "Å22").closes, "16:30");
  assert.equal(status.season, "11 december - 7 februari");
  assert.equal(closingTime(status, 3), "16:30", "Bergbanan до 22:00 — вечернее катание, не считается");
  assert.deepEqual(status.weather.top, { temp: -6, wind: 8, gust: 9 });
  assert.equal(status.weather.sky, "Dimma");
  assert.deepEqual(status.snow, { terrain: 29, piste: 40, last24h: 9, last72h: 19 });
});

test("прогноз MET Norway: сводка на день", () => {
  const json = JSON.parse(readFileSync(new URL("./fixtures/met-forecast.json", import.meta.url), "utf8"));
  const forecast = summarizeForecast(json, "Europe/Stockholm");
  assert.ok(forecast.day.min <= forecast.day.max);
  assert.equal(forecast.day.text, "небольшой снег");
  assert.ok(forecast.hours.length <= 12);
});

test("Ski Stockholm (Väsjöbacken): счётчики и часы по дням недели", () => {
  const status = parseSkiStockholm(lines("skistockholm-vasjobacken.txt"));
  assert.deepEqual(status.pistes, { open: 3, total: 5 });
  assert.deepEqual(status.lifts, { open: 4, total: 5 });
  assert.equal(status.liftList.length, 5);
  assert.deepEqual(status.pisteList.map((piste) => piste.name), ["Familjebacken", "Slingan", "Huvudbacken", "Klubbacken"]);
  assert.equal(closingTime(status, 6), "16:00", "суббота 10–16");
  assert.equal(closingTime(status, 2), "21:00", "будни: горка работает только вечером, до 21:00");
});

// --- Страницы целиком, сохранённые 16.12.2026 до открытия лифтов (среда).
const WEDNESDAY = 3;
const DEC16 = { year: 2026, month: 12, day: 16 };
const tally = (list) => list.reduce((sum, item) => ({ ...sum, [item.status]: (sum[item.status] ?? 0) + 1 }), {});

test("даты сезона: с одним и двумя месяцами", () => {
  assert.deepEqual(parseDateRange("10-17 december"), { from: { month: 12, day: 10 }, to: { month: 12, day: 17 } });
  assert.deepEqual(parseDateRange("8 februari-2 maj*"), { from: { month: 2, day: 8 }, to: { month: 5, day: 2 } });
  assert.equal(parseDateRange("Tor-sön"), null);
  assert.equal(parseHours("Torpliften 09.00-15.00").days, null, "Torpliften — не четверг");
});

test("Idre Fjäll 16.12: список трасс со статусом и лифт без буквы", () => {
  const status = parseIdre(lines("idre-2026-12-16.txt"));
  assert.equal(status.pisteList.length, 41);
  assert.deepEqual(tally(status.pisteList), { open: 11, closed: 30 }, "как в счётчике 11/41");
  assert.deepEqual(status.pisteList.find((piste) => piste.ref === "28"), { ref: "28", name: "Carvingsvängen", status: "closed", comment: null });
  assert.equal(status.pisteList.find((piste) => piste.ref === "13").comment, "Nedre delen öppen");
  assert.equal(status.liftList.length, 24, "вместе с Nordtransporten без буквы");
  assert.deepEqual(tally(status.liftList), { open: 7, closed: 17 });
  assert.equal(closingTime(status, WEDNESDAY, DEC16), "17:00");
  assert.equal(dayState(status, WEDNESDAY, DEC16).day, "open");
});

test("SkiStar Åre 16.12: блок «Avvikelser» не удваивает лифты, открытое считается по списку", () => {
  const town = parseSkistar(lines("skistar-are-by-2026-12-16.txt"));
  assert.equal(town.liftList.filter((lift) => lift.name === "Bräckeliften").length, 1);
  assert.deepEqual(town.liftList.find((lift) => lift.code === "Å21").hours, [{ opens: "09:30", closes: "16:30", days: null }]);
  assert.equal(town.pisteList.find((piste) => piste.name === "Garden (belyst parkområde)").ref, null, "парк без номера");
  const are = mergeSkistar([town, parseSkistar(lines("skistar-are-hogzon-2026-12-16.txt"))]);
  assert.equal(are.lifts.total, are.liftList.length);
  assert.equal(are.lifts.open, are.liftList.filter((lift) => lift.status === "open").length);
  assert.equal(closingTime(are, WEDNESDAY, DEC16), "16:30", "VM8:an и Bräckeliften до 16:30; Bergbanan до 22:00 — вечер; правила с 18 декабря не считаются");
});

test("SkiStar Duved 16.12: один открытый лифт, а не два", () => {
  const status = parseSkistar(lines("skistar-duved-2026-12-16.txt"));
  assert.equal(status.liftList.filter((lift) => lift.code === "D2").length, 1);
  assert.deepEqual(status.lifts, { open: 1, total: 12 });
  assert.deepEqual(status.pistes, { open: 1, total: 19 });
});

test("SkiStar Vemdalsskalet 16.12: закрыт по средам, хотя за сезон открыто 5 лифтов", () => {
  const status = parseSkistar(lines("skistar-vemdalsskalet-2026-12-16.txt"));
  assert.deepEqual(status.lifts, { open: 0, total: 13 });
  assert.deepEqual(status.pistes, { open: 0, total: 26 });
  assert.equal(closingTime(status, WEDNESDAY, DEC16), null, "закрытый курорт не закрывается в 15:00");
  assert.deepEqual(dayState(status, WEDNESDAY, DEC16), { day: "closed", next: { year: 2026, month: 12, day: 17, opens: "09:00" } });
});

test("SkiStar Björnrike 16.12: сезон с 18 декабря", () => {
  const status = parseSkistar(lines("skistar-bjornrike-2026-12-16.txt"));
  assert.deepEqual(status.lifts, { open: 0, total: 15 });
  assert.deepEqual(dayState(status, WEDNESDAY, DEC16), { day: "preseason", next: { year: 2026, month: 12, day: 18, opens: "09:00" } });
  assert.equal(dayState(status, 6, { year: 2027, month: 1, day: 2 }).day, "closed", "в сезон, но всё стоит");
});

test("Ski Stockholm до сезона: закрыто, списки без парка и лыжни", () => {
  const town = parseSkiStockholm(lines("skistockholm-ekebyhovsbacken-forsasong.txt"));
  assert.deepEqual(town.liftList.map((lift) => [lift.name, lift.status]), [["Barnliften", "closed"], ["Stora liften", "closed"]]);
  assert.equal(town.pisteList.length, 6);
  assert.equal(dayState(town, WEDNESDAY, DEC16).day, "preseason");
  const north = parseSkiStockholm(lines("skistockholm-vasjobacken-forsasong.txt"));
  assert.equal(north.liftList.length, 5, "Parkliften — лифт, а не раздел «Park»");
  const open = parseSkiStockholm(lines("skistockholm-vasjobacken.txt"));
  assert.equal(open.liftList[0].status, null, "открыты 4 из 5: какой стоит, сайт не говорит");
  assert.equal(dayState(open, WEDNESDAY, DEC16).day, "open");
});

test("пустая страница: ничего не известно, а не «0 открыто»", () => {
  for (const parse of [parseIdre, parseSkistar, parseSkiStockholm, parseEdsasdalen, parseFlottsbro]) {
    const status = parse(["Tekniskt fel"]);
    assert.equal(status.lifts, null);
    assert.equal(status.pistes, null);
    assert.equal(dayState(status, WEDNESDAY, DEC16).day, null);
    assert.equal(closingTime(status, WEDNESDAY, DEC16), null);
  }
});

test("Hammarbybacken (SkiStar, вне сезона): списки без статуса, счётчик «0 / 4» на сейчас", () => {
  const status = parseSkistar(lines("skistar-hammarbybacken-forsasong.txt"));
  assert.deepEqual(status.liftList.map((lift) => [lift.code, lift.name, lift.status]), [["A", "Sickla", "closed"], ["B", "Globen", "closed"], ["C", "Lilla sickla", "closed"], ["D", "Lilla Globen", "closed"]]);
  assert.deepEqual(status.pisteList.map((piste) => piste.name), ["Vemdalen", "Sälen", "Trysil", "Åre"], "у трасс горки только названия");
  assert.deepEqual(status.pistes, { open: 0, total: 4 });
  assert.equal(dayState(status, WEDNESDAY, DEC16).day, "preseason");
});

test("Edsåsdalen: таблицы трасс и лифтов, прошлогодние часы не берём", () => {
  const page = lines("edsasdalen-forsasong.txt");
  const status = parseEdsasdalen(page, new Date("2026-12-16T08:00:00Z"));
  assert.deepEqual(status.pistes, { open: 0, total: 13 });
  assert.deepEqual(status.lifts, { open: 0, total: 6 });
  assert.equal(status.pisteList.find((piste) => piste.name === "Köjabacken").status, "closed");
  assert.deepEqual(status.hours, []);
  assert.equal(dayState(status, WEDNESDAY, DEC16).day, "preseason");
  // Тот же сезон, один лифт открыт, с примечанием.
  const open = page.map((line) => line.replace("25/26", "26/27"));
  open.splice(open.indexOf("Köjaliften") + 2, 1, "Öppen", "Till kl 15");
  const season = parseEdsasdalen(open, new Date("2027-02-10T08:00:00Z"));
  assert.deepEqual(season.lifts, { open: 1, total: 6 });
  assert.equal(season.liftList.find((lift) => lift.name === "Köjaliften").comment, "Till kl 15");
  assert.equal(closingTime(season, 3, { year: 2027, month: 2, day: 10 }), "16:00");
});

test("Flottsbro: до сезона известно только, что закрыто", () => {
  const status = parseFlottsbro(["Öppettider skidanläggning", "Skidbacken har stängt för säsongen. Vi siktar på att öppna efter jul beroende på väderlek."]);
  assert.equal(status.lifts, null);
  assert.equal(dayState(status, WEDNESDAY, DEC16).day, "preseason");
});

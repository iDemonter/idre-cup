// Заполнение архива катания за прошлые дни: строит записи дней, спусков и трасс из сырых точек
// для всех профилей (таблицы миграции 012). Сырые точки не меняет.
//
// Запуск на сервере:  docker compose exec api node src/backfill-archive.js
//
//   --rider <id>      только один профиль
//   --recalculate     пересчитать и те дни, чьи точки не менялись: нынешними правилами и разбором.
//                     Это «пересчёт прошлого» из спецификации; без него прошлые записи не трогаются.
//
// Повторный запуск безопасен: запись с тем же отпечатком точек не переписывается.
// Имён и координат не печатает: только идентификаторы профилей и числа записей.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import pg from "pg";
import { createArchiveStore } from "./archive-store.js";
import { loadResorts } from "./season.js";

const args = process.argv.slice(2);
const riderAt = args.indexOf("--rider");
const riderId = riderAt >= 0 ? args[riderAt + 1] : null;
const force = args.includes("--recalculate");
if (riderAt >= 0 && !/^[0-9a-f-]{36}$/i.test(riderId ?? "")) {
  console.error("После --rider нужен идентификатор профиля");
  process.exit(2);
}
if (!process.env.DATABASE_URL) {
  console.error("Нужна переменная DATABASE_URL");
  process.exit(2);
}

const rules = JSON.parse(readFileSync(fileURLToPath(new URL("../config/rules.json", import.meta.url)), "utf8"));
const db = new pg.Pool({ connectionString: process.env.DATABASE_URL, max: 2 });
const store = createArchiveStore({ db, resorts: loadResorts(rules), rules, log: (message, error) => console.error(message, error?.message ?? "") });

const started = Date.now();
let total;
try {
  total = await store.backfill({
    riderId,
    force,
    report: (id, counts) =>
      console.log(`${id}: записано ${counts.written}, удалено ${counts.removed}${counts.failed ? `, не посчитано суток ${counts.failed}` : ""}`),
  });
} finally {
  await db.end();
}
console.log(
  `Готово за ${Math.round((Date.now() - started) / 1000)} с. Профилей с точками: ${total.riders}, записей дня записано: ${total.written}, удалено: ${total.removed}.` +
    (total.failed ? ` Не посчитано суток: ${total.failed}, см. ошибки выше.` : ""),
);
process.exit(total.failed ? 1 : 0);

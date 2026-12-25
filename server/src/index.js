import pg from "pg";
import { createApp } from "./app.js";
import { migrate } from "./migrate.js";

const port = Number(process.env.PORT ?? 8080);
const version = process.env.APP_VERSION ?? "dev";

// Без DATABASE_URL сервер стартует, но /health покажет db: false.
const db = process.env.DATABASE_URL
  ? new pg.Pool({ connectionString: process.env.DATABASE_URL, max: 5, connectionTimeoutMillis: 10_000 })
  : null;
// База перезапустилась или связь с ней оборвалась: пул заводит новые соединения сам. Без обработчика такое событие
// останавливает весь сервер.
db?.on("error", (error) => console.error(`Соединение с базой оборвалось: ${error.message}`));

// База в соседнем контейнере может подняться позже сервера: ждём её до минуты.
if (db) {
  for (let attempt = 1; ; attempt += 1) {
    try {
      await migrate(db);
      break;
    } catch (error) {
      if (attempt >= 30) throw error;
      console.log(`База ещё не готова (${error.message}), попытка ${attempt}`);
      await new Promise((resolve) => setTimeout(resolve, 2000));
    }
  }
}

// AUTO_EVENTS=0 выключает события по расписанию (для демо и проверок); вручную админ запускает их всегда.
// APPLE_AUDIENCE: идентификатор приложения для входа через Apple (несколько — через запятую). Обычно менять не нужно.
const app = createApp({
  db,
  version,
  autoEvents: process.env.AUTO_EVENTS !== "0",
  appleAudience: process.env.APPLE_AUDIENCE || undefined,
});

// Архив катания: пересчёт, который ждал в очереди при прошлой остановке сервера, подбирается после запуска.
app.locals.archive?.catchUp().catch((error) => console.error("Архив катания: пересчёт после запуска не удался", error));

// Итоги кубков, у которых настал срок (полдень следующего дня после кубка): при запуске и дальше раз в 10 минут.
if (app.locals.groups) {
  const saveDue = () => app.locals.groups.saveDue();
  saveDue();
  setInterval(saveDue, 600_000).unref();
}

// «Блеф»: брошенные партии доигрываются, ответы вчерашних стираются в полдень.
if (app.locals.bluff) {
  const sweep = () => app.locals.bluff.sweep().catch((error) => console.error("Партии «Блефа» не прибраны", error));
  sweep();
  setInterval(sweep, 600_000).unref();
}

// «Тайные задания»: утром раздаются, брошенные партии доигрываются, вчерашнее стирается в полдень.
if (app.locals.missions) {
  const sweep = () => app.locals.missions.sweep().catch((error) => console.error("Тайные задания не розданы или не прибраны", error));
  sweep();
  setInterval(sweep, 600_000).unref();
}

// Ачивки: полученное записывается раз в час у всех, даже если человек профиль не открывал.
if (app.locals.achievements) {
  const sweep = () => app.locals.achievements.sweep().catch((error) => console.error("Ачивки не посчитаны", error));
  sweep();
  setInterval(sweep, 3_600_000).unref();
}

const server = app.listen(port, () => {
  console.log(`Idre Cup server ${version} слушает порт ${port}`);
});

// Обновление посреди дня: начатые запросы доводятся до ответа, но не дольше пяти секунд.
async function shutdown() {
  const closed = new Promise((resolve) => server.close(resolve));
  server.closeIdleConnections();
  await Promise.race([closed, new Promise((resolve) => setTimeout(resolve, 5000))]);
  if (db) await db.end();
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);

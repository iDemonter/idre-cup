// Личные планы: жильё и занятия. План принадлежит профилю (человеку), а не участию в кубке.
// Запуск на сервере, в контейнере api:
//
//   docker compose exec -T api node src/plan-cli.js people                 профили, их кубки и у кого есть план
//   docker compose exec -T api node src/plan-cli.js set <id> [<id> ...] < plan.json   один план нескольким профилям
//   docker compose exec -T api node src/plan-cli.js show <id>
//   docker compose exec -T api node src/plan-cli.js clear <id> [<id> ...]
//
// <id> — id профиля из списка people. Формат plan.json — в docs/spec-additions-family-2026-12.md.
// Файл с планом в репозиторий не кладём.

import pg from "pg";
import { cleanPlan, PlanError } from "./plan.js";

const [command, ...ids] = process.argv.slice(2);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function readStdin() {
  const chunks = [];
  for await (const chunk of process.stdin) chunks.push(chunk);
  return Buffer.concat(chunks).toString("utf8");
}

function fail(message) {
  console.error(message);
  process.exit(1);
}

if (!["people", "set", "show", "clear"].includes(command)) {
  fail("Команды: people | set <id>... < plan.json | show <id> | clear <id>...");
}
if (command !== "people" && (ids.length === 0 || !ids.every((id) => UUID.test(id)))) {
  fail("Нужен id профиля (uuid). Список: node src/plan-cli.js people");
}

let plan;
if (command === "set") {
  try {
    plan = cleanPlan(JSON.parse(await readStdin()));
  } catch (error) {
    fail(error instanceof PlanError || error instanceof SyntaxError ? `План не принят: ${error.message}` : String(error));
  }
}

const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
await db.connect();
try {
  if (command === "people") {
    const rows = await db.query(
      `select r.id, r.name, string_agg(c.name, ', ' order by p.joined_at) as cups, max(plan.rider_id::text) is not null as has_plan
         from riders r
         left join participants p on p.rider_id = r.id and p.removed_at is null
         left join cups c on c.id = p.cup_id
         left join rider_plans plan on plan.rider_id = r.id
        where r.deleted_at is null
        group by r.id, r.name, r.created_at
        order by r.created_at`,
    );
    for (const row of rows.rows) {
      console.log(`${row.id}  ${row.name} · ${row.cups ?? "без группы"}${row.has_plan ? "  [план]" : ""}`);
    }
  } else if (command === "show") {
    const found = await db.query("select plan, updated_at from rider_plans where rider_id = $1", [ids[0]]);
    console.log(found.rows[0] ? JSON.stringify(found.rows[0].plan, null, 2) : "Плана нет");
  } else if (command === "set") {
    for (const id of ids) {
      const known = await db.query("select 1 from riders where id = $1 and deleted_at is null", [id]);
      if (known.rows.length === 0) fail(`Профиля ${id} нет`);
    }
    for (const id of ids) {
      await db.query(
        `insert into rider_plans (rider_id, plan) values ($1, $2)
         on conflict (rider_id) do update set plan = excluded.plan, updated_at = now()`,
        [id, plan],
      );
    }
    console.log(`План записан: ${ids.length} ${ids.length === 1 ? "профиль" : "профиля"}. Телефон увидит его при следующем входе в приложение.`);
  } else if (command === "clear") {
    const removed = await db.query("delete from rider_plans where rider_id = any($1::uuid[])", [ids]);
    console.log(`Планов убрано: ${removed.rowCount}`);
  }
} finally {
  await db.end();
}

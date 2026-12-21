// Личный план: своё жильё и занятия (например, лыжная школа детей).
// План принадлежит профилю и лежит только в базе (таблица rider_plans). Отдаётся только владельцу
// в GET /v1/me и GET /v1/profile; при смене или выходе из группы не теряется.
// Через API его не записать: план кладёт владелец сервера командой src/plan-cli.js.
// В репозиторий настоящие планы не попадают: в них адреса и расписание семьи.

export class PlanError extends Error {}

/** План профиля или null. */
export async function loadPlan(db, riderId) {
  const found = await db.query("select plan from rider_plans where rider_id = $1", [riderId]);
  return found.rows[0]?.plan ?? null;
}

const MAX_TEXT = 40;
const MAX_LESSONS = 6;

function text(value, field, { optional = false } = {}) {
  if (value === undefined || value === null || value === "") {
    if (optional) return null;
    throw new PlanError(`Нужно поле ${field}`);
  }
  if (typeof value !== "string") throw new PlanError(`${field}: нужна строка`);
  const clean = value.trim().replace(/\s+/g, " ");
  if (clean.length < 1 || clean.length > MAX_TEXT) throw new PlanError(`${field}: от 1 до ${MAX_TEXT} символов`);
  return clean;
}

function date(value, field) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(Date.parse(value))) {
    throw new PlanError(`${field}: дата в виде 2027-02-14`);
  }
  return value;
}

function clock(value, field) {
  const match = typeof value === "string" ? /^([01]\d|2[0-3]):([0-5]\d)$/.exec(value) : null;
  if (!match) throw new PlanError(`${field}: время в виде 10:00`);
  return value;
}

function point(value, field) {
  const { lat, lon } = value ?? {};
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
    throw new PlanError(`${field}: нужны lat и lon`);
  }
  return { lat, lon };
}

function span(value, field) {
  const from = date(value.from, `${field}.from`);
  const to = date(value.to, `${field}.to`);
  if (from > to) throw new PlanError(`${field}: from позже to`);
  return { from, to };
}

/**
 * Проверяет план и приводит его к виду, который уходит в приложение.
 * Лишние поля отбрасываются: в приложение попадает только то, что оно умеет показать.
 * @returns {{ stay: object | null, lessons: object[] }}
 */
export function cleanPlan(raw) {
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) throw new PlanError("План: нужен объект JSON");

  let stay = null;
  if (raw.stay !== undefined && raw.stay !== null) {
    stay = {
      title: text(raw.stay.title, "stay.title"),
      ...point(raw.stay, "stay"),
      ...span(raw.stay, "stay"),
    };
  }

  const lessons = raw.lessons ?? [];
  if (!Array.isArray(lessons)) throw new PlanError("lessons: нужен массив");
  if (lessons.length > MAX_LESSONS) throw new PlanError(`lessons: не больше ${MAX_LESSONS}`);
  const cleanLessons = lessons.map((lesson, index) => {
    const field = `lessons[${index}]`;
    if (lesson === null || typeof lesson !== "object") throw new PlanError(`${field}: нужен объект`);
    const start = clock(lesson.start, `${field}.start`);
    const end = clock(lesson.end, `${field}.end`);
    if (start >= end) throw new PlanError(`${field}: start должно быть раньше end`);
    return {
      title: text(lesson.title, `${field}.title`),
      who: text(lesson.who, `${field}.who`, { optional: true }),
      group: text(lesson.group, `${field}.group`, { optional: true }),
      ...span(lesson, field),
      start,
      end,
      place: { name: text(lesson.place?.name, `${field}.place.name`), ...point(lesson.place, `${field}.place`) },
    };
  });

  if (stay === null && cleanLessons.length === 0) throw new PlanError("План пустой: нужны stay или lessons");
  return { stay, lessons: cleanLessons };
}

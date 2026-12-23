// Ачивки профиля (docs/spec-additions-achievements-2026-12.md): условия, уровни, прогресс и выдача.
//
// Условия считаются из того, что сервер уже хранит: архив катания (ride_days, ride_trail_passes), кубки и их итоги,
// дуэли, викторины. Очков ачивки не дают. Полученный уровень пишется в rider_achievements с датой и больше
// не меняется; прогресс считается при каждом запросе. Видит ачивки только владелец.
//
// Пороги и тексты — config/achievements.json, цвета трасс Idre — config/idre-colors.json.

import { readFileSync } from "node:fs";
import { OFF_CATALOG } from "./archive.js";
import { findTrains } from "./social.js";

const read = (name) => JSON.parse(readFileSync(new URL(`../config/${name}`, import.meta.url), "utf8"));
const COLORS = ["green", "blue", "red", "black"];
const IDRE = "idre:"; // трассы кубка: в кубке считаются только они, как в /v1/day

const addDays = (date, days) => new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
/** Личный сезон — зима с 1 июля, как в «Моих сезонах». */
const seasonOf = (date) => (Number(date.slice(5, 7)) >= 7 ? Number(date.slice(0, 4)) : Number(date.slice(0, 4)) - 1);
const byDate = (a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0);

export const loadAchievementRules = () => read("achievements.json");

/** Каталог для расчёта: цвет каждой трассы и трассы курортов, которые можно «собрать». */
export function achievementCatalog(resorts, config) {
  const idre = read("idre-colors.json").colors;
  const colors = new Map();
  for (const resort of resorts) {
    for (const trail of resort.info) {
      const color = trail.difficulty ?? idre[trail.id];
      if (COLORS.includes(color)) colors.set(trail.id, color);
    }
  }
  const collections = resorts
    .map((resort) => ({ id: resort.id, trails: new Set(resort.info.map((trail) => trail.id)) }))
    .filter((resort) => resort.trails.size >= config.collectionMinTrails);
  return { colors, collections, places: new Set(resorts.map((resort) => resort.id)) };
}

/** Сумма по группам (сезон, кубок, день): лучшая сумма и день, когда каждый порог взят впервые. */
function bestSum(entries, levels) {
  const sums = new Map();
  const dates = levels.map(() => null);
  let value = 0;
  for (const { group, date, amount } of entries) {
    const sum = (sums.get(group) ?? 0) + amount;
    sums.set(group, sum);
    value = Math.max(value, sum);
    levels.forEach((level, index) => {
      if (sum >= level && (dates[index] === null || date < dates[index])) dates[index] = date;
    });
  }
  return { value, dates, targets: levels };
}

/** Счётчик событий: каждое добавляет единицу, порог взят в день события с этим номером. */
const counted = (dates, levels) =>
  bestSum(
    [...dates].sort().map((date) => ({ group: "all", date, amount: 1 })),
    levels,
  );

// Медали за короны: у детского профиля их нет (docs/spec-additions-kids-2026-12.md).
const CROWN_MEDALS = ["regicide", "throne"];

/** Короны на вечер каждого закрытого дня кубка: трасса → { id, seconds, end } и кто вообще показал на ней время. */
function crownEvenings(cup, passes) {
  const holders = new Map();
  const riders = new Map();
  const evenings = [];
  for (const date of cup.closedDates) {
    for (const pass of passes.filter((item) => item.date === date)) {
      if (!riders.has(pass.number)) riders.set(pass.number, new Set());
      riders.get(pass.number).add(pass.id);
      const best = holders.get(pass.number);
      // При равном времени король тот, кто проехал раньше: как bestTimes в api.js.
      if (!best || pass.seconds < best.seconds || (pass.seconds === best.seconds && pass.end < best.end)) holders.set(pass.number, pass);
    }
    evenings.push({
      date,
      holders: new Map([...holders].map(([number, pass]) => [number, pass.id])),
      contested: new Set([...riders].filter(([, ids]) => ids.size >= 2).map(([number]) => number)),
    });
  }
  return evenings;
}

/** Сумма очков участников после каждого дня кубка по сохранённому итогу. */
function runningPoints(results) {
  const total = new Map();
  return results.dayTables.map((table) => {
    for (const row of table.rows) total.set(row.id, (total.get(row.id) ?? 0) + row.points);
    return { date: table.date, points: new Map(total) };
  });
}

/** Единственный, у кого больше (sign = 1) или меньше (sign = −1) всех очков; иначе null. */
function soleEdge(points, sign) {
  const ranked = [...points].sort((a, b) => sign * (b[1] - a[1]));
  return ranked.length >= 2 && ranked[0][1] !== ranked[1][1] ? ranked[0][0] : null;
}

/**
 * Условия всех ачивок по данным одного профиля. Чистая функция, без базы.
 * @param {object} data
 *   days: { date, place, vertical, runs }[]; trails: { date, trail }[] — пройденные трассы;
 *   cups: { me, startsOn, days, geofence, closedDates, results: { rows, dayTables } | null,
 *           passes: { id, kid, number, date, start, end, seconds }[] }[] — кубки с датами, где профиль в составе,
 *           passes — проходы трасс Idre всем составом;
 *   duelWins: дата[]; quizzes: { date, right, total }[]
 * @param {object} config config/achievements.json
 * @param {object} catalog achievementCatalog(resorts, config)
 * @param {object} trainRules rules.json, train
 * @returns {Map<string, { value: number, dates: (string|null)[], targets: number[], place?: string|null }>}
 *   dates — день, когда взят каждый уровень; targets — пороги (0 — порога пока нет)
 */
export function evaluate(data, config, catalog, trainRules) {
  const levels = Object.fromEntries(config.groups.flatMap((group) => group.items.map((item) => [item.id, item.levels])));
  const days = [...data.days].sort(byDate);
  const trails = [...data.trails].sort(byDate);
  const result = new Map();

  // --- Катание.
  const inCup = (cup, day) =>
    day.date >= cup.startsOn && day.date <= addDays(cup.startsOn, cup.days - 1) && (!cup.geofence || day.place.startsWith("idre-"));
  result.set("everest", bestSum(
    data.cups.flatMap((cup, index) => days.filter((day) => inCup(cup, day)).map((day) => ({ group: index, date: day.date, amount: day.vertical }))),
    levels.everest,
  ));
  result.set("vertical", bestSum(days.map((day) => ({ group: seasonOf(day.date), date: day.date, amount: day.vertical })), levels.vertical));
  result.set("marathon", bestSum(days.map((day) => ({ group: day.date, date: day.date, amount: day.runs })), levels.marathon));

  const seenColors = new Set();
  const colorSteps = [];
  for (const { date, trail } of trails) {
    const color = catalog.colors.get(trail);
    if (!color || seenColors.has(`${date}|${color}`)) continue;
    seenColors.add(`${date}|${color}`);
    colorSteps.push({ group: date, date, amount: 1 });
  }
  result.set("colors", bestSum(colorSteps, levels.colors));

  const firstPass = new Map();
  for (const { date, trail } of trails) if (!firstPass.has(trail)) firstPass.set(trail, date);
  const collections = catalog.collections.map((resort) => {
    const passed = [...resort.trails].filter((trail) => firstPass.has(trail)).map((trail) => firstPass.get(trail)).sort();
    const target = resort.trails.size;
    return { value: passed.length, targets: [target], dates: [passed.length === target ? passed.at(-1) : null], place: resort.id };
  });
  // Собранный курорт — первый по дате; пока такого нет — тот, где пройдена наибольшая доля.
  const done = collections.filter((item) => item.dates[0]).sort((a, b) => (a.dates[0] < b.dates[0] ? -1 : 1))[0];
  const share = (item) => item.value / item.targets[0];
  result.set("collection", done ?? collections.reduce((top, item) => (top && share(top) >= share(item) ? top : item), null) ?? { value: 0, targets: [0], dates: [null] });

  const firstVisit = new Map();
  for (const day of days) if (catalog.places.has(day.place) && !firstVisit.has(day.place)) firstVisit.set(day.place, day.date);
  result.set("traveler", counted(firstVisit.values(), levels.traveler));

  // --- Соревнование.
  result.set("duelist", counted(data.duelWins, levels.duelist));

  const everyday = { value: 0, targets: [0], dates: [null] };
  let everydayShare = -1;
  const regicides = [];
  const comebacks = [];
  const throne = { value: 0, targets: levels.throne, dates: [null] };
  const led = [];
  const bigTrains = [];
  let longest = 0;

  for (const cup of data.cups) {
    const last = addDays(cup.startsOn, cup.days - 1);
    if (cup.days >= config.cupMinDays) {
      const value = new Set(days.filter((day) => inCup(cup, day)).map((day) => day.date)).size;
      const complete = value === cup.days;
      if (complete && (everyday.dates[0] === null || last < everyday.dates[0])) Object.assign(everyday, { value, targets: [cup.days], dates: [last] });
      else if (everyday.dates[0] === null && value / cup.days > everydayShare) Object.assign(everyday, { value, targets: [cup.days] });
      if (!complete) everydayShare = Math.max(everydayShare, value / cup.days);
    }

    // Детские проходы корон не занимают; в паровозах ниже они на равных.
    const evenings = crownEvenings(cup, cup.passes.filter((pass) => !pass.kid));
    const streaks = new Map();
    for (const evening of evenings) {
      for (const number of new Set([...streaks.keys(), ...evening.holders.keys()])) {
        const streak = evening.holders.get(number) === cup.me ? (streaks.get(number) ?? 0) + 1 : 0;
        streaks.set(number, streak);
        if (!evening.contested.has(number)) continue;
        throne.value = Math.max(throne.value, Math.min(streak, config.throneDays));
        if (streak >= config.throneDays && (throne.dates[0] === null || evening.date < throne.dates[0])) throne.dates[0] = evening.date;
      }
    }

    if (cup.results) {
      const standing = runningPoints(cup.results);
      evenings.forEach((evening, index) => {
        if (index === 0) return;
        const before = evenings[index - 1];
        const points = standing.find((item) => item.date === before.date)?.points;
        const leader = points ? soleEdge(points, 1) : null;
        if (!leader || leader === cup.me) return;
        for (const [number, holder] of evening.holders) {
          if (holder === cup.me && before.holders.get(number) === leader) regicides.push(evening.date);
        }
      });
      const final = cup.results.rows.find((row) => row.id === cup.me);
      const wasLast = standing.slice(0, -1).some((item) => item.points.size >= config.comeback.minRiders && soleEdge(item.points, -1) === cup.me);
      if (cup.days >= config.cupMinDays && wasLast && final && final.place <= config.comeback.topPlace) comebacks.push(last);
    }

    // --- Компания: паровозы закрытых дней.
    for (const date of cup.closedDates) {
      const starts = cup.passes.filter((pass) => pass.date === date);
      for (const train of findTrains(starts, trainRules)) {
        if (!train.ids.includes(cup.me)) continue;
        longest = Math.max(longest, train.ids.length);
        if (train.ids[0] === cup.me) led.push(date);
        if (train.ids.length >= config.bigTrainRiders) bigTrains.push(date);
      }
    }
  }
  result.set("regicide", counted(regicides, levels.regicide));
  result.set("throne", throne);
  result.set("comeback", counted(comebacks, levels.comeback));
  result.set("everyday", everyday);
  result.set("engineer", counted(led, levels.engineer));
  result.set("train", { value: longest, targets: levels.train, dates: [bigTrains.sort()[0] ?? null] });

  const quizzes = [...data.quizzes].filter((quiz) => quiz.total > 0).sort(byDate);
  const perfect = quizzes.find((quiz) => quiz.right === quiz.total);
  const bestQuiz = perfect ?? quizzes.reduce((top, quiz) => (top && top.right / top.total >= quiz.right / quiz.total ? top : quiz), null);
  result.set("quiz", { value: bestQuiz?.right ?? 0, targets: [bestQuiz?.total ?? 0], dates: [perfect?.date ?? null] });
  return result;
}

/**
 * Подключает GET /v1/profile/achievements.
 * @returns {{ award, sweep }} award(riderId) — посчитать и записать полученное; sweep() — то же для всех профилей
 */
export function mountAchievements(app, { db, rules, resorts, riderAuth, archive, log = console.error }) {
  const config = loadAchievementRules();
  const catalog = achievementCatalog(resorts, config);
  const resortNames = new Map(resorts.map((resort) => [resort.id, resort.name]));
  const closeHour = rules.cup?.saveResultsHour ?? 12;

  async function load(riderId) {
    const [days, trails, cups, duels, quizzes] = await Promise.all([
      db.query(
        `select to_char(local_date, 'YYYY-MM-DD') as date, place, vertical_m as vertical, runs
         from ride_days where rider_id = $1 order by local_date`,
        [riderId],
      ),
      db.query(
        `select distinct to_char(d.local_date, 'YYYY-MM-DD') as date, p.trail_id as trail
         from ride_trail_passes p join ride_days d on d.id = p.day_id where d.rider_id = $1 and d.place <> $2`,
        [riderId, OFF_CATALOG],
      ),
      // Кубки с датами, в составе которых профиль есть. closed_until — последний закрытый день: он закрывается
      // в тот же час, когда сохраняется итог кубка (group-store.js, saveDue).
      db.query(
        `select c.id, p.id as me, to_char(c.starts_on, 'YYYY-MM-DD') as starts_on, c.days, c.geofence,
                to_char(((now() at time zone c.timezone) - make_interval(hours => $2))::date - 1, 'YYYY-MM-DD') as closed_until,
                r.results->'rows' as rows, r.results->'dayTables' as day_tables
         from participants p
         join cup_members m on m.participant_id = p.id
         join cups c on c.id = m.cup_id
         left join cup_results r on r.cup_id = c.id
         where p.rider_id = $1 and c.starts_on is not null
         order by c.starts_on, c.id`,
        [riderId, closeHour],
      ),
      db.query(
        `select to_char(d.ends_at at time zone c.timezone, 'YYYY-MM-DD') as date
         from duels d join cups c on c.id = d.cup_id join participants p on p.id = d.winner_id
         where p.rider_id = $1 and d.status = 'finished'`,
        [riderId],
      ),
      db.query(
        `select to_char(g.day, 'YYYY-MM-DD') as date, g.questions, g.answers->(p.id::text) as answers
         from games g join cups c on c.id = g.cup_id join participants p on p.group_id = c.group_id
         where p.rider_id = $1 and g.kind = 'quiz' and g.status = 'finished' and g.answers ? (p.id::text)`,
        [riderId],
      ),
    ]);
    // Проходы трасс кубка всем составом: по ним видны короны и паровозы, как в /v1/day.
    const passes = await db.query(
      `select m.cup_id, p.id, (select r.guardian_id is not null from riders r where r.id = p.rider_id) as kid, substr(t.trail_id, $3)::int as number, to_char(d.local_date, 'YYYY-MM-DD') as date,
              extract(epoch from t.started_at)::float8 as start, extract(epoch from t.ended_at)::float8 as "end", t.seconds
       from cup_members m
       join cups c on c.id = m.cup_id
       join participants p on p.id = m.participant_id and (p.removed_at is null or p.rider_id = $2)
       join ride_days d on d.rider_id = p.rider_id and d.local_date between c.starts_on and c.starts_on + c.days - 1
       join ride_trail_passes t on t.day_id = d.id and t.trail_id like $4
       where m.cup_id = any($1::uuid[])
       order by t.started_at, p.id`,
      [cups.rows.map((cup) => cup.id), riderId, IDRE.length + 1, `${IDRE}%`],
    );
    return {
      days: days.rows,
      trails: trails.rows,
      cups: cups.rows.map((cup) => ({
        me: cup.me,
        startsOn: cup.starts_on,
        days: cup.days,
        geofence: cup.geofence,
        closedDates: Array.from({ length: cup.days }, (_, index) => addDays(cup.starts_on, index)).filter((date) => date <= cup.closed_until),
        results: cup.rows && cup.day_tables ? { rows: cup.rows, dayTables: cup.day_tables } : null,
        passes: passes.rows.filter((pass) => pass.cup_id === cup.id),
      })),
      duelWins: duels.rows.map((duel) => duel.date),
      quizzes: quizzes.rows.map((quiz) => ({
        date: quiz.date,
        total: quiz.questions.length,
        right: quiz.questions.filter((question, index) => quiz.answers[String(index)]?.choice === question.correct).length,
      })),
    };
  }

  /** Посчитать условия и записать полученные уровни. Уже записанные не меняются. */
  async function award(riderId) {
    const state = evaluate(await load(riderId), config, catalog, rules.train);
    const fresh = [...state].flatMap(([id, item]) =>
      item.dates.flatMap((date, index) => (date ? [{ id, level: index + 1, date, target: item.targets[index], place: item.place ?? null }] : [])),
    );
    const client = await db.connect();
    try {
      await client.query("begin");
      // Как при записи архива: удаление профиля дождётся конца записи, а запись после удаления ничего не сделает.
      const owner = await client.query("select 1 from riders where id = $1 and deleted_at is null for share", [riderId]);
      if (owner.rows.length > 0 && fresh.length > 0) {
        await client.query(
          `insert into rider_achievements (rider_id, achievement, level, earned_on, target, place, rules_version)
           select $1, u.id, u.level, u.date, u.target, u.place, $7
           from unnest($2::text[], $3::smallint[], $4::date[], $5::integer[], $6::text[]) as u(id, level, date, target, place)
           on conflict (rider_id, achievement, level) do nothing`,
          [
            riderId,
            fresh.map((item) => item.id),
            fresh.map((item) => item.level),
            fresh.map((item) => item.date),
            fresh.map((item) => item.target),
            fresh.map((item) => item.place),
            config.version,
          ],
        );
      }
      const stored = await client.query(
        `select achievement as id, level, to_char(earned_on, 'YYYY-MM-DD') as date, target, place
         from rider_achievements where rider_id = $1`,
        [riderId],
      );
      await client.query("commit");
      return { state, stored: stored.rows };
    } catch (error) {
      await client.query("rollback").catch(() => {});
      throw error;
    } finally {
      client.release();
    }
  }

  /** Раз в час у всех: полученное записывается, даже если человек профиль не открывал. */
  async function sweep() {
    const riders = await db.query("select id from riders where deleted_at is null order by created_at, id");
    for (const rider of riders.rows) {
      await award(rider.id).catch((error) => log(`Ачивки профиля ${rider.id} не посчитаны`, error));
    }
  }

  function itemJson(item, current, stored) {
    const mine = new Map(stored.filter((row) => row.id === item.id).map((row) => [row.level, row]));
    const levels = item.levels.map((_, index) => {
      const row = mine.get(index + 1);
      return { level: index + 1, target: row?.target ?? (current.targets[index] || null), earnedOn: row?.date ?? null };
    });
    const top = levels.filter((level) => level.earnedOn);
    // Следующий уровень — первый неполученный. Порога может не быть: кубка или викторины ещё не случилось.
    const next = levels.find((level) => !level.earnedOn) ?? null;
    const place = mine.get(1)?.place ?? current.place ?? null;
    return {
      id: item.id,
      name: item.name,
      condition: item.condition,
      unit: item.unit,
      levels,
      level: top.length,
      earnedOn: top.at(-1)?.earnedOn ?? null,
      value: current.value,
      best: item.best,
      next: next?.target ?? null,
      place: place ? resortNames.get(place) ?? place : null,
    };
  }

  app.get("/v1/profile/achievements", riderAuth, async (req, res) => {
    await archive.flush(req.rider.id);
    const { state, stored } = await award(req.rider.id);
    const groups = config.groups.map((group) => {
      const items = group.items.filter((item) => !req.rider.kid || !CROWN_MEDALS.includes(item.id)).map((item) => itemJson(item, state.get(item.id), stored));
      return { id: group.id, name: group.name, earned: items.filter((item) => item.level > 0).length, items };
    });
    const all = groups.flatMap((group) => group.items);
    // Ближайшие: где пройдена наибольшая доля пути. При равной доле — те, что можно получить одному.
    const rank = (item) => (config.firstSteps.includes(item.id) ? config.firstSteps.indexOf(item.id) : config.firstSteps.length);
    const share = (item) => Math.min(item.value / item.next, 1);
    const nearest = all
      .filter((item) => item.next)
      .sort((a, b) => share(b) - share(a) || rank(a) - rank(b))
      .slice(0, config.nearestCount)
      .map((item) => item.id);
    res.json({ earned: all.filter((item) => item.level > 0).length, total: all.length, nearest, groups });
  });

  return { award, sweep };
}

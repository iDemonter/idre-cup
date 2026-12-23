// Группы и кубки в базе (docs/spec-additions-profiles-2026-12.md, шаг 3; миграция 014).
//   groups       — постоянная группа: название, код приглашения, даты сезона;
//   participants — участие профиля в группе (id участника не меняется от кубка к кубку);
//   cups         — кубок в группе; cup_members — его состав; cup_results — сохранённый итог.
// Здесь только работа с базой. Запросы групп — src/groups.js, прежние запросы кубка — src/api.js.

import { randomInt } from "node:crypto";

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // без похожих O/0 и I/1

/**
 * Текущий кубок группы: незаконченный (идёт, будет или без дат), иначе последний прошедший.
 * Для прежних запросов это и есть «кубок». group — выражение SQL с id группы, except — кубок, который не считать.
 */
export const currentCupSql = (group, except = "null") =>
  `(select cur.id from cups cur where cur.group_id = ${group} and cur.id is distinct from ${except}::uuid
    order by (cur.starts_on is null or (now() at time zone cur.timezone)::date < cur.starts_on + cur.days) desc,
             cur.starts_on desc nulls last, cur.created_at desc, cur.id
    limit 1)`;

/**
 * Кубок без дат бывает двух видов. Настоящий — старый кубок, который стал группой: его видят и удаляют. Заготовка —
 * пустая строка, которую сервер держит в группе без кубка ради прежних сборок: человек её не видит.
 * Настоящий узнаётся по тому, что задал человек: состав, приз, пробный режим. События и дуэли признаком не служат:
 * события сервер планирует сам, и заготовка превращалась бы в кубок без ведома админа. cup — имя таблицы в запросе.
 */
export const filledUndatedSql = (cup) =>
  `(${cup}.starts_on is null and (${cup}.prize is not null or not ${cup}.geofence
    or exists (select 1 from cup_members filled where filled.cup_id = ${cup}.id)))`;
/** То же и своё название: у заготовки оно всегда как у группы. */
export const undatedCupSql = (cup) =>
  `(${filledUndatedSql(cup)} or (${cup}.starts_on is null and ${cup}.name <> (select own.name from groups own where own.id = ${cup}.group_id)))`;

// Кубок, каким его видят прежние запросы: код приглашения и даты сезона берутся у группы.
// Даты из Postgres приходят строками 2027-01-03, а не объектами Date: так не съезжает часовой пояс.
export const CUP_COLUMNS = `id, group_id, name, (select grp.invite_code from groups grp where grp.id = cups.group_id) as invite_code,
  to_char(starts_on, 'YYYY-MM-DD') as starts_on, days, prize, timezone, geofence, home_lat, home_lon, resort,
  (select to_char(grp.season_from, 'YYYY-MM-DD') from groups grp where grp.id = cups.group_id) as season_from,
  (select to_char(grp.season_to, 'YYYY-MM-DD') from groups grp where grp.id = cups.group_id) as season_to`;

// Участник группы. Аватар и то, что профиль детский (kid), лежат в профиле (riders), участник берёт их оттуда.
export const PERSON_COLUMNS = `id, name, is_admin, rider_id, group_id,
  (select case when r.avatar is null then null else r.avatar_version end from riders r where r.id = participants.rider_id) as avatar,
  (select r.guardian_id is not null from riders r where r.id = participants.rider_id) as kid`;

/**
 * @param {{ db: import("pg").Pool, rules: object, ApiError: any }} options
 */
export function createGroupStore({ db, rules, ApiError }) {
  // В котором часу следующего дня после кубка сохраняется его итог.
  const saveHour = () => rules.cup?.saveResultsHour ?? 12;
  // Считает итог кубка по правилам игры; задаёт api.js (setFinalizer): расчёт живёт там.
  let finalize = null;

  const one = async (client, sql, values) => (await client.query(sql, values)).rows[0] ?? null;

  async function inTransaction(work) {
    const client = await db.connect();
    try {
      await client.query("begin");
      const result = await work(client);
      await client.query("commit");
      return result;
    } catch (error) {
      await client.query("rollback");
      throw error;
    } finally {
      client.release();
    }
  }

  const randomCode = () => Array.from({ length: 6 }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join("");

  async function uniqueCode() {
    for (let attempt = 0; attempt < 20; attempt += 1) {
      const code = randomCode();
      const taken = await db.query("select 1 from groups where invite_code = $1", [code]);
      if (taken.rows.length === 0) return code;
    }
    throw new ApiError(500, "no_code", "Не удалось подобрать код");
  }

  const currentCupId = async (client, groupId) => (await one(client, `select ${currentCupSql("$1")} as id`, [groupId])).id;

  const loadCup = (cupId, client = db) => one(client, `select ${CUP_COLUMNS} from cups where id = $1`, [cupId]);

  /**
   * Старые колонки, которые читает только прежний код сервера (см. начало миграции 014): участники указывают
   * на текущий кубок группы, код приглашения и даты сезона группы лежат копией у него же.
   * Вызывается после каждой записи, которая меняет группу, её кубки или участников.
   */
  async function syncLegacy(client, groupId) {
    const cupId = await currentCupId(client, groupId);
    if (!cupId) return null;
    await client.query("update cups set invite_code = null where group_id = $1 and id <> $2 and invite_code is not null", [groupId, cupId]);
    await client.query(
      `update cups c set invite_code = g.invite_code, season_from = g.season_from, season_to = g.season_to
       from groups g
       where c.id = $2 and g.id = $1
         and (c.invite_code, c.season_from, c.season_to) is distinct from (g.invite_code, g.season_from, g.season_to)`,
      [groupId, cupId],
    );
    await client.query("update participants set cup_id = $2 where group_id = $1 and cup_id <> $2", [groupId, cupId]);
    return cupId;
  }

  /** Новый код приглашения группы: старый перестаёт работать. */
  async function newCode(groupId) {
    const code = await uniqueCode();
    await inTransaction(async (client) => {
      await client.query("update groups set invite_code = $2 where id = $1", [groupId, code]);
      await syncLegacy(client, groupId);
    });
    return code;
  }

  async function createGroup(client, { name, code }) {
    return one(client, "insert into groups (name, invite_code) values ($1, $2) returning id, name, invite_code", [name, code]);
  }

  /** Новая строка кубка. from: кубок той же группы, от которого берутся часовой пояс и жильё (прежняя сборка заводит новый кубок датой). */
  async function insertCup(client, { groupId, name, startsOn = null, days = rules.days, prize = null, geofence = true, resort = "idre-fjall", from = null }) {
    const cup = await one(
      client,
      `insert into cups (group_id, name, starts_on, days, prize, geofence, resort, timezone, home_lat, home_lon)
       select $1::uuid, $2::text, $3::date, $4::integer, $5::text, $6::boolean, $7::text,
              coalesce(old.timezone, 'Europe/Stockholm'), old.home_lat, old.home_lon
       from (select 1) dummy left join cups old on old.id = $8::uuid
       returning id`,
      [groupId, name, startsOn, days, prize, geofence, resort, from],
    );
    return cup.id;
  }

  /**
   * Удаляет кубок вместе с тем, что ему принадлежит (состав, итог, дуэли со ставками, события, игры — каскадом).
   * Участники остаются: participants.cup_id ссылается на кубок с on delete cascade, поэтому сначала все они —
   * и вышедшие тоже — переводятся на другой кубок группы. Если кубок был единственным, его место занимает заготовка.
   * Возвращает false, если такого кубка в группе уже нет.
   */
  async function removeCup(client, groupId, cupId) {
    const group = await one(client, "select name from groups where id = $1 for update", [groupId]);
    const cup = await one(client, "select starts_on from cups where id = $1 and group_id = $2 for update", [cupId, groupId]);
    if (!group || !cup) return false;
    const nextCup = async () => (await one(client, `select ${currentCupSql("$1", "$2")} as id`, [groupId, cupId])).id;
    if (!(await nextCup())) {
      // Кубок без дат в группе один (cups_open_idx): удаляемый уступает это место заготовке.
      if (!cup.starts_on) await client.query("update cups set starts_on = current_date where id = $1", [cupId]);
      await insertCup(client, { groupId, name: group.name, from: cupId });
    }
    await client.query("update participants set cup_id = $2 where cup_id = $1", [cupId, await nextCup()]);
    await client.query("delete from cups where id = $1", [cupId]);
    await syncLegacy(client, groupId);
    return true;
  }

  /** Состав кубка — ровно эти участники. Вышедшие из группы не трогаются: они в составе уже не считаются. */
  async function setRoster(client, cupId, ids) {
    await client.query(
      `delete from cup_members m using participants p
       where m.cup_id = $1 and p.id = m.participant_id and p.removed_at is null and not (p.id = any($2::uuid[]))`,
      [cupId, ids],
    );
    await client.query("insert into cup_members (cup_id, participant_id) select $1, unnest($2::uuid[]) on conflict do nothing", [cupId, ids]);
  }

  /** Все нынешние участники группы — в состав кубка. */
  const fillRoster = (client, cupId) =>
    client.query(
      `insert into cup_members (cup_id, participant_id)
       select c.id, p.id from cups c join participants p on p.group_id = c.group_id and p.removed_at is null
       where c.id = $1
       on conflict do nothing`,
      [cupId],
    );

  /**
   * Новый участник группы. joinCup: сразу в состав текущего кубка — так входят прежние сборки (для них войти
   * по коду и значит участвовать, даже если кубок уже прошёл). У кубка без дат состава нет: в нём вся группа.
   */
  async function addMember(client, { groupId, riderId, name, isAdmin = false, joinCup = false }) {
    // Вход ждёт, пока админ удаляет кубок или группу: иначе новый участник пропал бы вместе с удаляемым кубком.
    const group = await one(client, "select 1 from groups where id = $1 for key share", [groupId]);
    if (!group) throw new ApiError(404, "no_group", "Группы с таким кодом нет");
    const cupId = await currentCupId(client, groupId);
    const person = await one(
      client,
      `insert into participants (group_id, cup_id, rider_id, name, is_admin) values ($1, $2, $3, $4, $5) returning ${PERSON_COLUMNS}`,
      [groupId, cupId, riderId, name, isAdmin],
    );
    if (joinCup) {
      await client.query(
        `insert into cup_members (cup_id, participant_id)
         select c.id, $2 from cups c where c.id = $1 and c.starts_on is not null
         on conflict do nothing`,
        [cupId, person.id],
      );
    }
    return person;
  }

  /**
   * Участник выходит из группы или его убирают. Ребёнок бывает в группе только вместе со своим взрослым,
   * поэтому дети выходят вместе с ним. Профили и треки остаются у людей.
   */
  const removeMember = (client, participantId) =>
    client.query(
      `update participants p set removed_at = now()
       from participants gone
       where gone.id = $1 and p.group_id = gone.group_id and p.removed_at is null
         and (p.id = gone.id or p.rider_id in (select id from riders where guardian_id = gone.rider_id))`,
      [participantId],
    );

  /** Есть ли в группе кто-то, кроме этого участника и его детей. */
  const othersThan = async (client, participantId) =>
    (await client.query(
      `select 1 from participants me join participants o on o.group_id = me.group_id and o.id <> me.id and o.removed_at is null
       where me.id = $1 and not exists (select 1 from riders kid where kid.id = o.rider_id and kid.guardian_id = me.rider_id) limit 1`,
      [participantId],
    )).rows.length > 0;

  /** Участники группы по порядку входа. */
  async function members(groupId, client = db) {
    const found = await client.query(
      `select ${PERSON_COLUMNS}, extract(epoch from joined_at)::float8 as joined
       from participants where group_id = $1 and removed_at is null order by joined_at, id`,
      [groupId],
    );
    return found.rows;
  }

  /** Состав кубка: кто идёт в таблицу, пары и события. У кубка без дат (пробный режим) это вся группа. */
  async function roster(cupId) {
    const found = await db.query(
      `select ${PERSON_COLUMNS} from participants
       where group_id = (select group_id from cups where id = $1) and removed_at is null
         and ((select starts_on from cups where id = $1) is null
              or exists (select 1 from cup_members m where m.cup_id = $1 and m.participant_id = participants.id))
       order by joined_at, id`,
      [cupId],
    );
    return found.rows;
  }

  /**
   * Есть ли в группе место и свободно ли имя. Профиль, который уже в группе, проверять не нужно.
   * legacy: коды и слова отказа прежних запросов («кубок» вместо «группа»).
   */
  async function checkSeat(groupId, name, { legacy = false } = {}) {
    const [group, people] = await Promise.all([one(db, "select name from groups where id = $1", [groupId]), members(groupId)]);
    if (people.length >= rules.maxParticipants) {
      throw legacy ? new ApiError(409, "cup_full", "В кубке уже нет мест") : new ApiError(409, "group_full", "В группе уже нет мест");
    }
    const taken = people.find((person) => person.name.toLowerCase() === name.toLowerCase());
    if (taken) {
      const message = legacy ? "Такое имя в кубке уже есть" : `В группе «${group.name}» уже есть ${taken.name}: уточните имя для этой группы`;
      throw new ApiError(409, "name_taken", message, { group: { name: group.name }, name: taken.name });
    }
  }

  // --- Сохранённый итог кубка.

  async function savedResults(cupId) {
    return one(
      db,
      "select extract(epoch from saved_at)::float8 as saved_at, rules_version, results from cup_results where cup_id = $1",
      [cupId],
    );
  }

  const saving = new Map(); // кубок → идущий расчёт: два запроса не считают одно и то же

  /** Считает и записывает итог кубка, если его ещё нет. Запись одна: кто успел первым, того и итог. */
  async function saveResults(cupId) {
    if (!saving.has(cupId)) {
      const work = (async () => {
        if (await savedResults(cupId)) return;
        const results = await finalize(await loadCup(cupId));
        await db.query(
          "insert into cup_results (cup_id, rules_version, results) values ($1, $2, $3) on conflict (cup_id) do nothing",
          [cupId, rules.version, JSON.stringify(results)],
        );
      })().finally(() => saving.delete(cupId));
      saving.set(cupId, work);
    }
    await saving.get(cupId);
    return savedResults(cupId);
  }

  /**
   * Сохраняет итоги кубков, у которых настал срок: следующий день после последнего дня, saveHour по времени кубка.
   * Зовётся при запуске сервера, по таймеру и при обращении к группе. Ошибку не бросает: запрос, который
   * попутно попал на расчёт, должен ответить и без него.
   */
  async function saveDue(groupId = null) {
    if (!finalize) return;
    try {
      const due = await db.query(
        `select c.id from cups c
         where c.starts_on is not null and ($2::uuid is null or c.group_id = $2)
           and not exists (select 1 from cup_results r where r.cup_id = c.id)
           and now() >= ((c.starts_on + c.days)::timestamp + make_interval(hours => $1)) at time zone c.timezone
         order by c.starts_on`,
        [saveHour(), groupId],
      );
      for (const row of due.rows) {
        // Кубок, который не удалось посчитать, не задерживает остальные: до него дойдёт следующий заход.
        await saveResults(row.id).catch((error) => console.error(`Итог кубка ${row.id} не сохранён`, error));
      }
    } catch (error) {
      console.error("Итоги кубков не сохранены", error);
    }
  }

  /** Сохранённый итог кубка для прежних запросов; попутно сохраняет итоги, у которых настал срок. */
  async function resultsOf(cup) {
    if (!cup.starts_on) return null;
    await saveDue(cup.group_id);
    return (await savedResults(cup.id))?.results ?? null;
  }

  const hasPoints = (results) => (results?.rows ?? []).some((row) => row.points !== 0);

  // --- Прежние запросы.

  /** Прежнее создание кубка: группа и кубок в ней с тем же названием. Без даты начала — пробный режим группы. */
  async function createLegacyCup(client, { cupName, code, startsOn, prize, geofence }) {
    const group = await createGroup(client, { name: cupName, code });
    const cupId = await insertCup(client, { groupId: group.id, name: cupName, startsOn, prize, geofence });
    await syncLegacy(client, group.id);
    return loadCup(cupId, client);
  }

  /**
   * Прежняя сборка ставит дату начала (PATCH /v1/cup {startsOn}). У незаконченного кубка дата меняется на месте.
   * Прошедший кубок с очками трогать нельзя: его итог сохраняется, а дата заводит новый кубок в той же группе.
   * Возвращает id кубка, который теперь текущий.
   */
  async function legacyStart(cupId, startsOn) {
    const cup = await one(
      db,
      `select id, group_id, name, prize, geofence, resort, to_char(starts_on, 'YYYY-MM-DD') as starts_on,
              (starts_on is not null and (now() at time zone timezone)::date >= starts_on + days) as finished
       from cups where id = $1`,
      [cupId],
    );
    if (cup.starts_on === startsOn) return cupId;
    let fresh = false;
    if (cup.finished && finalize) {
      fresh = hasPoints((await saveResults(cupId))?.results);
      // Пустой прошедший кубок истории не нужен: дата просто переезжает, итог посчитается заново.
      if (!fresh) await db.query("delete from cup_results where cup_id = $1", [cupId]);
    }
    return inTransaction(async (client) => {
      let id = cupId;
      if (fresh) {
        id = await insertCup(client, { groupId: cup.group_id, name: cup.name, startsOn, prize: cup.prize, geofence: cup.geofence, resort: cup.resort, from: cupId });
      } else {
        await client.query("update cups set starts_on = $2 where id = $1", [cupId, startsOn]);
      }
      // У кубка без дат состава не было (в нём вся группа): с датой в состав идут все, кто сейчас в группе.
      if (startsOn && (fresh || !cup.starts_on)) await fillRoster(client, id);
      await syncLegacy(client, cup.group_id);
      return id;
    });
  }

  /**
   * Прежний PATCH /v1/cup. sets/values — колонки cups; group — что из присланного принадлежит группе
   * (season_from, season_to); startsOn — { value } или null. Название группы меняется следом за названием кубка,
   * если они совпадали. Возвращает id текущего кубка.
   */
  async function patchLegacyCup(me, { sets, values, group, startsOn }) {
    const groupFields = Object.keys(group);
    if (sets.length > 0 || groupFields.length > 0) {
      await inTransaction(async (client) => {
        const before = await one(client, "select name from cups where id = $1", [me.cup_id]);
        if (sets.length > 0) {
          await client.query(`update cups set ${sets.join(", ")} where id = $${values.length + 1}`, [...values, me.cup_id]);
          await client.query(
            "update groups g set name = c.name from cups c where c.id = $1 and g.id = c.group_id and g.name = $2 and g.name <> c.name",
            [me.cup_id, before.name],
          );
        }
        for (const field of groupFields) await client.query(`update groups set ${field} = $2 where id = $1`, [me.group_id, group[field]]);
        await syncLegacy(client, me.group_id);
      });
    }
    return startsOn ? legacyStart(me.cup_id, startsOn.value) : me.cup_id;
  }

  return {
    setFinalizer: (work) => {
      finalize = work;
    },
    inTransaction,
    uniqueCode,
    newCode,
    currentCupId,
    loadCup,
    syncLegacy,
    createGroup,
    insertCup,
    removeCup,
    setRoster,
    fillRoster,
    addMember,
    removeMember,
    othersThan,
    members,
    roster,
    checkSeat,
    savedResults,
    saveResults,
    saveDue,
    resultsOf,
    createLegacyCup,
    patchLegacyCup,
  };
}

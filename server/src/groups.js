// Запросы групп и кубков в них: /v1/groups… (docs/spec-additions-profiles-2026-12.md, шаг 3).
// Формат ответов описан в API.md, раздел «Группы и кубки»: по нему написаны экраны приложения,
// поэтому менять его можно только вместе с описанием.
// Работа с базой — group-store.js; расчёт очков, сезона и итога кубка — api.js.

import { PERSON_COLUMNS, filledUndatedSql, undatedCupSql } from "./group-store.js";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_CUP_DAYS = 14;
// Где сейчас считаются очки кубка: территория Idre (Idre Fjäll и Himmelfjäll).
const CUP_RESORTS = ["idre-fjall"];

const addDays = (date, days) => new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
const daysBetween = (from, to) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000);

// Кубок с его состоянием по часам кубка и сохранённой итоговой таблицей (если итог уже записан).
const CUP_VIEW = `c.id, c.group_id, c.name, to_char(c.starts_on, 'YYYY-MM-DD') as starts_on,
  to_char(c.starts_on + c.days - 1, 'YYYY-MM-DD') as ends_on, c.days, c.resort, c.prize, c.geofence,
  ((now() at time zone c.timezone)::date - c.starts_on) as day_offset,
  extract(epoch from r.saved_at)::float8 as saved_at, r.results->'rows' as result_rows`;

export function mountGroups(app, deps) {
  const { db, rules, ApiError, groups, limit, riderAuth, activeParticipant, cleanName, cleanDate, loadCup, seasonView, sendAvatar, resorts, awardMedals, clearStats } =
    deps;

  const resortName = new Map(resorts.map((resort) => [resort.id, resort.name]));
  const resortJson = (id) => ({ id, name: resortName.get(id) ?? id });

  const noGroup = () => new ApiError(404, "no_group", "Такой группы нет или вы в ней не состоите");
  const noCup = () => new ApiError(404, "no_cup", "Такого кубка в группе нет");
  const noMember = () => new ApiError(404, "no_member", "Такого участника в группе нет");
  /**
   * Перед удалением кубка или группы: ачивки за дуэли, викторины и дни кубка записываются раз в час, а после
   * удаления считать их будет не из чего. Сбой расчёта удалению не мешает.
   */
  async function keepMedals(groupId) {
    const people = await db.query("select distinct rider_id as id from participants where group_id = $1", [groupId]);
    for (const { id } of people.rows) {
      await awardMedals(id).catch((error) => console.error(`Ачивки профиля ${id} перед удалением не посчитаны`, error));
    }
  }

  /**
   * Строгое подтверждение удаления: название в теле запроса (confirm). Регистр и лишние пробелы не важны.
   * Приложение спрашивает его само; проверка здесь — чтобы чужие результаты не стёр случайный запрос.
   */
  function confirmName(req, name) {
    const plain = (value) => (typeof value === "string" ? value.trim().replace(/\s+/g, " ").toLowerCase() : null);
    if (plain(req.body?.confirm) !== plain(name)) throw new ApiError(409, "confirm_name", `Чтобы удалить, введите название: ${name}`, { name });
  }
  const badDays = () => new ApiError(400, "bad_days", `Кубок длится от 1 до ${MAX_CUP_DAYS} дней`);

  const memberJson = (row) => ({ id: row.id, name: row.name, isAdmin: row.is_admin, avatar: row.avatar ?? null, joinedAt: row.joined });

  /** Дата, которая есть в календаре: 2027-02-30 сюда не проходит. */
  function calendarDate(value) {
    const date = cleanDate(value);
    if (date && addDays(date, 0) !== date) throw new ApiError(400, "bad_date", "Такой даты нет");
    return date;
  }

  function cupJson(row, roster) {
    const state = !row.starts_on ? "undated" : row.day_offset < 0 ? "upcoming" : row.day_offset < row.days ? "running" : "finished";
    const table = row.result_rows ?? null;
    const top = table?.[0];
    // Победитель — единоличное первое место с очками.
    const winner = top && top.points > 0 && table[1]?.points !== top.points ? { id: top.id, name: top.name, points: top.points } : null;
    return {
      id: row.id,
      name: row.name,
      startsOn: row.starts_on,
      endsOn: row.ends_on,
      days: row.days,
      resort: resortJson(row.resort),
      prize: row.prize,
      geofence: row.geofence,
      state,
      day: state === "running" ? row.day_offset + 1 : null,
      // У кубка с сохранённым итогом состав — те, кто в итоговой таблице.
      members: table ? table.map((item) => item.id) : roster,
      resultsSaved: table !== null,
      savedAt: row.saved_at ?? null,
      winner,
    };
  }

  const isOpen = (cup) => cup.state === "running" || cup.state === "upcoming";

  /** Кубки по условию where, от новых к старым; настоящий кубок без дат — последним. Пустой заготовки здесь нет. */
  async function cupsWhere(where, values) {
    const found = await db.query(
      `select ${CUP_VIEW} from cups c left join cup_results r on r.cup_id = c.id
       where (c.starts_on is not null or ${undatedCupSql("c")}) and ${where}
       order by c.starts_on desc nulls last, c.created_at desc, c.id`,
      values,
    );
    const roster = await db.query(
      // В кубке без дат — вся группа, как в прежних запросах (group-store.js, roster).
      `select c.id as cup_id, p.id as participant_id from cups c join participants p on p.group_id = c.group_id
       where c.id = any($1::uuid[]) and p.removed_at is null
         and (c.starts_on is null or exists (select 1 from cup_members m where m.cup_id = c.id and m.participant_id = p.id))
       order by p.joined_at, p.id`,
      [found.rows.map((row) => row.id)],
    );
    const byCup = new Map();
    for (const row of roster.rows) {
      if (!byCup.has(row.cup_id)) byCup.set(row.cup_id, []);
      byCup.get(row.cup_id).push(row.participant_id);
    }
    return found.rows.map((row) => ({ group: row.group_id, cup: cupJson(row, byCup.get(row.id) ?? []) }));
  }

  /** Один кубок группы для ответа; попутно сохраняются итоги, у которых настал срок. */
  async function cupOf(groupId, cupId) {
    await groups.saveDue(groupId);
    const found = await cupsWhere("c.group_id = $1 and c.id = $2", [groupId, cupId]);
    if (found.length === 0) throw noCup();
    return found[0].cup;
  }

  /** Группа целиком, как её видит её участник. */
  async function groupJson(groupId, riderId) {
    await groups.saveDue(groupId);
    const [group, people, cups, legacyCup] = await Promise.all([
      db.query("select id, name, invite_code, extract(epoch from created_at)::float8 as created_at from groups where id = $1", [groupId]),
      groups.members(groupId),
      cupsWhere("c.group_id = $1", [groupId]),
      groups.currentCupId(db, groupId).then(loadCup),
    ]);
    const me = people.find((person) => person.rider_id === riderId);
    if (group.rows.length === 0 || !me) throw noGroup();
    return {
      id: groupId,
      name: group.rows[0].name,
      code: group.rows[0].invite_code,
      createdAt: group.rows[0].created_at,
      maxMembers: rules.maxParticipants,
      me: memberJson(me),
      members: people.map(memberJson),
      cup: cups.find((item) => isOpen(item.cup))?.cup ?? null,
      // Отдельным полем: прежняя сборка приложения о кубке без дат не знает.
      undatedCup: cups.find((item) => item.cup.state === "undated")?.cup ?? null,
      pastCups: cups.filter((item) => item.cup.state === "finished").map((item) => item.cup),
      cupResorts: CUP_RESORTS.map(resortJson),
      // Часы, территория и свои даты сезона группы приходят через её текущий кубок.
      season: await seasonView(legacyCup, me.id),
    };
  }

  /** Мои группы и какая из них выбрана на этом телефоне. active — участник активной группы (req.me) или null. */
  async function overview(riderId, active) {
    const mine = await db.query(
      `select ${PERSON_COLUMNS}, extract(epoch from joined_at)::float8 as joined
       from participants where rider_id = $1 and removed_at is null order by joined_at, id`,
      [riderId],
    );
    const ids = mine.rows.map((row) => row.group_id);
    const [found, cups] = await Promise.all([
      db.query(
        `select g.id, g.name, (select count(*)::integer from participants p where p.group_id = g.id and p.removed_at is null) as size
         from groups g where g.id = any($1::uuid[])`,
        [ids],
      ),
      cupsWhere("c.group_id = any($1::uuid[])", [ids]),
    ]);
    const byId = new Map(found.rows.map((group) => [group.id, group]));
    return {
      groups: mine.rows.map((row) => ({
        id: row.group_id,
        name: byId.get(row.group_id).name,
        members: byId.get(row.group_id).size,
        me: memberJson(row),
        active: row.id === active?.id,
        cup: cups.find((item) => item.group === row.group_id && isOpen(item.cup))?.cup ?? null,
      })),
      activeGroup: active?.group_id ?? null,
    };
  }

  const setActive = (client, keyId, participantId) =>
    client.query("update rider_keys set active_participant_id = $2 where id = $1", [keyId, participantId]);

  // --- Кто спрашивает: участник группы из адреса. Чужая группа отвечает так же, как несуществующая.
  async function member(req, _res, next) {
    const id = UUID.test(req.params.group) ? req.params.group : null;
    const people = id ? await groups.members(id) : [];
    const me = people.find((person) => person.rider_id === req.rider.id);
    if (!me) throw noGroup();
    req.group = { id, people, me };
    next();
  }

  function adminOnly(req) {
    if (!req.group.me.is_admin) throw new ApiError(403, "admin_only", "Это может только админ группы");
  }

  function findMember(req) {
    const person = req.group.people.find((item) => item.id === req.params.member);
    if (!person) throw noMember();
    return person;
  }

  // --- Создать группу: профиль становится её админом, группа — активной на этом телефоне.
  app.post("/v1/groups", riderAuth, async (req, res) => {
    limit(req);
    const name = cleanName(req.body?.name);
    const code = await groups.uniqueCode();
    const groupId = await groups.inTransaction(async (client) => {
      const group = await groups.createGroup(client, { name, code });
      // Кубок без дат: с ним группа сразу работает и в прежних сборках приложения (пробный режим).
      await groups.insertCup(client, { groupId: group.id, name });
      const me = await groups.addMember(client, { groupId: group.id, riderId: req.rider.id, name: req.rider.name, isAdmin: true });
      await setActive(client, req.key.id, me.id);
      await groups.syncLegacy(client, group.id);
      return group.id;
    });
    res.status(201).json({ group: await groupJson(groupId, req.rider.id) });
  });

  // --- Войти в группу по коду приглашения. Имя по умолчанию — имя профиля; если оно в группе занято (name_taken),
  // телефон просит уточнить имя для этой группы и повторяет запрос с name.
  app.post("/v1/groups/join", riderAuth, async (req, res) => {
    limit(req);
    const code = typeof req.body?.code === "string" ? req.body.code.trim().toUpperCase() : "";
    const group = (await db.query("select id from groups where invite_code = $1", [code])).rows[0];
    if (!group) throw new ApiError(404, "no_group", "Группы с таким кодом нет");
    const already = (await groups.members(group.id)).find((person) => person.rider_id === req.rider.id);
    if (already) {
      // Уже в этой группе: просто выбираем её на этом телефоне.
      await setActive(db, req.key.id, already.id);
      res.json({ group: await groupJson(group.id, req.rider.id) });
      return;
    }
    const name = req.body?.name === undefined || req.body?.name === null ? req.rider.name : cleanName(req.body.name);
    await groups.checkSeat(group.id, name);
    try {
      await groups.inTransaction(async (client) => {
        const added = await groups.addMember(client, { groupId: group.id, riderId: req.rider.id, name });
        await setActive(client, req.key.id, added.id);
      });
    } catch (error) {
      // Два телефона одного профиля вошли одновременно: второй получает понятный отказ и может повторить.
      if (error?.code === "23505") throw new ApiError(409, "try_again", "Вход уже идёт с другого телефона, повторите");
      throw error;
    }
    res.status(201).json({ group: await groupJson(group.id, req.rider.id) });
  });

  // --- Мои группы.
  app.get("/v1/groups", riderAuth, async (req, res) => {
    res.json(await overview(req.rider.id, req.me));
  });

  // --- Выбрать активную группу на этом телефоне: прежние запросы кубка (/v1/me, /v1/day, …) дальше идут в неё.
  app.put("/v1/groups/active", riderAuth, async (req, res) => {
    const id = typeof req.body?.group === "string" && UUID.test(req.body.group) ? req.body.group : null;
    const me = id ? (await groups.members(id)).find((person) => person.rider_id === req.rider.id) : null;
    if (!me) throw noGroup();
    await setActive(db, req.key.id, me.id);
    res.json(await overview(req.rider.id, me));
  });

  // --- Группа целиком.
  app.get("/v1/groups/:group", riderAuth, member, async (req, res) => {
    res.json({ group: await groupJson(req.group.id, req.rider.id) });
  });

  // --- Название группы и её даты сезона.
  app.patch("/v1/groups/:group", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const body = req.body ?? {};
    const fields = {};
    if ("name" in body) fields.name = cleanName(body.name);
    if ("seasonFrom" in body) fields.season_from = calendarDate(body.seasonFrom);
    if ("seasonTo" in body) fields.season_to = calendarDate(body.seasonTo);
    if (Object.keys(fields).length === 0) throw new ApiError(400, "bad_request", "Нечего менять");
    await groups.inTransaction(async (client) => {
      const before = (await client.query("select name from groups where id = $1 for update", [req.group.id])).rows[0];
      for (const [column, value] of Object.entries(fields)) {
        await client.query(`update groups set ${column} = $2 where id = $1`, [req.group.id, value]);
      }
      // Заготовку прежние сборки показывают под названием группы: оно меняется следом. У настоящего кубка название своё.
      if (fields.name) {
        await client.query(`update cups set name = $2 where group_id = $1 and starts_on is null and name = $3 and not ${filledUndatedSql("cups")}`, [
          req.group.id,
          fields.name,
          before.name,
        ]);
      }
      await groups.syncLegacy(client, req.group.id);
    });
    clearStats(); // даты сезона решают, какие дни в зачёте
    res.json({ group: await groupJson(req.group.id, req.rider.id) });
  });

  // --- Удалить группу со всеми кубками. Профили, треки, дни и спуски остаются у людей (docs/spec-additions-removal-2026-12.md).
  app.delete("/v1/groups/:group", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const { id, me } = req.group;
    await keepMedals(id);
    await groups.inTransaction(async (client) => {
      const group = (await client.query("select name from groups where id = $1 for update", [id])).rows[0];
      if (!group) throw noGroup();
      const others = await client.query("select 1 from participants where group_id = $1 and removed_at is null and id <> $2 limit 1", [id, me.id]);
      if (others.rows.length > 0) confirmName(req, group.name);
      await client.query("delete from groups where id = $1", [id]);
    });
    clearStats();
    // Активной становится другая группа профиля, если она есть.
    const next = await activeParticipant(db, req.rider.id, req.me?.id === me.id ? null : (req.me?.id ?? null));
    res.json({ ok: true, ...(await overview(req.rider.id, next)) });
  });

  // --- Новый код приглашения (старый перестаёт работать).
  app.post("/v1/groups/:group/code", riderAuth, member, async (req, res) => {
    adminOnly(req);
    await groups.newCode(req.group.id);
    res.json({ group: await groupJson(req.group.id, req.rider.id) });
  });

  // --- Выйти из группы. Профиль, треки, дни и спуски остаются у человека.
  app.post("/v1/groups/:group/leave", riderAuth, member, async (req, res) => {
    const { id, me } = req.group;
    await groups.inTransaction(async (client) => {
      await client.query("select 1 from groups where id = $1 for update", [id]);
      const others = await client.query("select 1 from participants where group_id = $1 and removed_at is null and id <> $2 limit 1", [id, me.id]);
      if (others.rows.length === 0) {
        // Последний участник: группа удаляется вместе с кубками. По её коду больше не войти.
        await client.query("delete from groups where id = $1", [id]);
        return;
      }
      if (me.is_admin) throw new ApiError(409, "admin_first", "Сначала передайте права админа");
      await client.query("update participants set removed_at = now() where id = $1", [me.id]);
    });
    clearStats();
    // Активной становится другая группа профиля, если она есть.
    const next = await activeParticipant(db, req.rider.id, req.me?.id === me.id ? null : (req.me?.id ?? null));
    res.json({ ok: true, ...(await overview(req.rider.id, next)) });
  });

  // --- Имя в этой группе: себя может каждый, других только админ. Имя профиля не меняется.
  app.patch("/v1/groups/:group/members/:member", riderAuth, member, async (req, res) => {
    const person = findMember(req);
    if (person.id !== req.group.me.id) adminOnly(req);
    const name = cleanName(req.body?.name);
    const taken = req.group.people.find((other) => other.id !== person.id && other.name.toLowerCase() === name.toLowerCase());
    if (taken) {
      const group = (await db.query("select name from groups where id = $1", [req.group.id])).rows[0];
      throw new ApiError(409, "name_taken", `В группе «${group.name}» уже есть ${taken.name}: уточните имя для этой группы`, {
        group: { name: group.name },
        name: taken.name,
      });
    }
    await db.query("update participants set name = $1 where id = $2", [name, person.id]);
    res.json({ member: memberJson({ ...person, name }) });
  });

  // --- Убрать участника из группы. Его профиль и треки остаются у него.
  app.delete("/v1/groups/:group/members/:member", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const person = findMember(req);
    if (person.id === req.group.me.id) throw new ApiError(409, "self_remove", "Себя так не убрать: выйдите из группы");
    await db.query("update participants set removed_at = now() where id = $1", [person.id]);
    clearStats();
    res.json({ ok: true });
  });

  // --- Передать права админа.
  app.post("/v1/groups/:group/members/:member/admin", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const person = findMember(req);
    await groups.inTransaction(async (client) => {
      await client.query("update participants set is_admin = false where group_id = $1", [req.group.id]);
      await client.query("update participants set is_admin = true where id = $1", [person.id]);
    });
    res.json({ ok: true });
  });

  // --- Аватар участника любой своей группы. Адрес с ?v=версия можно кешировать навсегда.
  app.get("/v1/groups/:group/members/:member/avatar", riderAuth, member, async (req, res) => {
    const person = findMember(req);
    const found = await db.query("select avatar from riders where id = $1 and avatar is not null", [person.rider_id]);
    if (found.rows.length === 0) throw new ApiError(404, "no_avatar", "Аватара нет");
    sendAvatar(res, found.rows[0].avatar);
  });

  // --- Кубки группы.

  /** Дата начала и длина кубка из тела запроса. base — прежние значения (при правке). */
  function cupDates(body, base = null) {
    const startsOn = "startsOn" in body ? calendarDate(body.startsOn) : (base?.startsOn ?? null);
    if (!startsOn) throw new ApiError(400, "bad_date", "Нужна дата начала в виде 2027-01-03");
    let days = null;
    if (body.days !== undefined && body.days !== null) {
      if (!Number.isInteger(body.days)) throw badDays();
      days = body.days;
    }
    const endsOn = calendarDate(body.endsOn);
    if (endsOn) {
      const span = daysBetween(startsOn, endsOn) + 1;
      if (span < 1) throw new ApiError(400, "bad_date", "Кубок не может закончиться раньше, чем начался");
      if (days !== null && days !== span) throw new ApiError(400, "bad_days", "Длина кубка и дата окончания не сходятся");
      days = span;
    }
    days ??= base?.days ?? rules.days;
    if (days < 1 || days > MAX_CUP_DAYS) throw badDays();
    return { startsOn, days };
  }

  /** Остальные поля кубка, какие пришли. */
  function cupFields(body) {
    const fields = {};
    if ("name" in body) fields.name = cleanName(body.name);
    if ("resort" in body && body.resort !== null) {
      if (typeof body.resort !== "string") throw new ApiError(400, "bad_request", "resort — идентификатор курорта");
      if (!CUP_RESORTS.includes(body.resort)) throw new ApiError(400, "resort_unsupported", "На этом курорте кубок пока не считается");
      fields.resort = body.resort;
    }
    if ("prize" in body) fields.prize = typeof body.prize === "string" ? body.prize.trim().slice(0, 120) || null : null;
    if ("geofence" in body) fields.geofence = body.geofence !== false;
    return fields;
  }

  /** Состав из тела запроса: id нынешних участников группы, без повторов. */
  function cupRoster(value, people) {
    if (!Array.isArray(value)) throw new ApiError(400, "bad_request", "members — список id участников группы");
    const known = new Set(people.map((person) => person.id));
    const ids = [...new Set(value)];
    if (ids.some((id) => typeof id !== "string" || !known.has(id))) throw new ApiError(400, "bad_member", "В составе есть участник не из этой группы");
    return ids;
  }

  /** Остальные кубки группы под замком группы: чтобы два запроса не завели два кубка разом. */
  async function lockCups(client, groupId) {
    await client.query("select 1 from groups where id = $1 for update", [groupId]);
    const found = await client.query(
      `select id, name, to_char(starts_on, 'YYYY-MM-DD') as starts_on, days,
              to_char((now() at time zone timezone)::date, 'YYYY-MM-DD') as today
       from cups where group_id = $1 order by created_at, id`,
      [groupId],
    );
    return found.rows;
  }

  /** Даты кубков одной группы не пересекаются. */
  function checkOverlap(cups, { startsOn, days }, exceptId = null) {
    const clash = cups.find(
      (cup) => cup.id !== exceptId && cup.starts_on && startsOn < addDays(cup.starts_on, cup.days) && cup.starts_on < addDays(startsOn, days),
    );
    if (clash) {
      throw new ApiError(409, "cup_overlap", `Даты пересекаются с кубком «${clash.name}»`, { cup: { id: clash.id, name: clash.name } });
    }
  }

  // --- Создать кубок.
  app.post("/v1/groups/:group/cups", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const body = req.body ?? {};
    const fields = cupFields(body);
    if (!fields.name) throw new ApiError(400, "bad_request", "Нужно поле name");
    const dates = cupDates(body);
    const roster = body.members === undefined || body.members === null ? req.group.people.map((person) => person.id) : cupRoster(body.members, req.group.people);
    const groupId = req.group.id;

    const cupId = await groups.inTransaction(async (client) => {
      const cups = await lockCups(client, groupId);
      const today = cups[0].today;
      const unfinished = addDays(dates.startsOn, dates.days) > today; // идёт или будет
      if (unfinished) {
        const open = cups.find((cup) => cup.starts_on && addDays(cup.starts_on, cup.days) > today);
        if (open) {
          throw new ApiError(409, "cup_exists", `В группе уже есть кубок «${open.name}»: новый можно создать, когда он закончится`, {
            cup: { id: open.id, name: open.name },
          });
        }
      }
      checkOverlap(cups, dates);
      // Кубок без дат — место, которое группа держала для прежних сборок: идущий или будущий кубок его занимает.
      // Кубок в прошлом заводится рядом: для прежних сборок в группе ничего не меняется.
      const placeholder = cups.find((cup) => !cup.starts_on);
      let id;
      if (unfinished && placeholder) {
        id = placeholder.id;
        await client.query(
          `update cups set name = $2, starts_on = $3, days = $4, prize = $5, geofence = $6, resort = $7 where id = $1`,
          [id, fields.name, dates.startsOn, dates.days, fields.prize ?? null, fields.geofence ?? true, fields.resort ?? CUP_RESORTS[0]],
        );
      } else {
        id = await groups.insertCup(client, {
          groupId,
          name: fields.name,
          startsOn: dates.startsOn,
          days: dates.days,
          prize: fields.prize ?? null,
          geofence: fields.geofence ?? true,
          resort: fields.resort ?? CUP_RESORTS[0],
          from: cups[0].id, // часовой пояс и жильё — как у прежних кубков группы
        });
      }
      // Ровно отмеченные: у старого кубка без дат, чьё место занято, мог остаться прежний состав.
      await groups.setRoster(client, id, roster);
      await groups.syncLegacy(client, groupId);
      return id;
    });
    clearStats();
    res.status(201).json({ cup: await cupOf(groupId, cupId) });
  });

  /** Кубок из адреса: кубок этой группы, в том числе без дат. Пустая заготовка — не кубок. */
  async function findCup(req) {
    const id = UUID.test(req.params.cup) ? req.params.cup : null;
    const found = id
      ? await db.query(
          `select id, name, to_char(starts_on, 'YYYY-MM-DD') as starts_on, days,
                  ((now() at time zone timezone)::date - starts_on) as day_offset
           from cups where id = $1 and group_id = $2 and (starts_on is not null or ${undatedCupSql("cups")})`,
          [id, req.group.id],
        )
      : { rows: [] };
    if (found.rows.length === 0) throw noCup();
    return found.rows[0];
  }

  const finished = () => new ApiError(409, "cup_finished", "Кубок закончился: его уже не изменить");

  // --- Изменить кубок, пока он не закончился. Кубку без дат даты можно дать здесь же, вместе с составом (members).
  app.patch("/v1/groups/:group/cups/:cup", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const cup = await findCup(req);
    if (cup.day_offset >= cup.days) throw finished();
    const body = req.body ?? {};
    const fields = cupFields(body);
    const moved = ["startsOn", "endsOn", "days"].some((field) => field in body);
    const dates = moved ? cupDates(body, { startsOn: cup.starts_on, days: cup.days }) : null;
    if (Object.keys(fields).length === 0 && !dates) throw new ApiError(400, "bad_request", "Нечего менять");
    const getsDates = dates !== null && !cup.starts_on;
    const listed = body.members !== undefined && body.members !== null;
    if (listed && !getsDates) throw new ApiError(400, "bad_request", "Состав меняется отдельным запросом");
    const lineup = listed ? cupRoster(body.members, req.group.people) : req.group.people.map((person) => person.id);

    await groups.inTransaction(async (client) => {
      const cups = await lockCups(client, req.group.id);
      if (dates) {
        checkOverlap(cups, dates, cup.id);
        fields.starts_on = dates.startsOn;
        fields.days = dates.days;
      }
      const columns = Object.keys(fields);
      await client.query(`update cups set ${columns.map((column, index) => `${column} = $${index + 2}`).join(", ")} where id = $1`, [
        cup.id,
        ...columns.map((column) => fields[column]),
      ]);
      if (getsDates) await groups.setRoster(client, cup.id, lineup);
      // Кубок, который правил админ, — настоящий: пусть и останется виден, даже если приз сняли, а название стало как у группы.
      else if (!cup.starts_on) await groups.fillRoster(client, cup.id);
      await groups.syncLegacy(client, req.group.id);
    });
    clearStats(); // могла смениться территория или дата начала
    res.json({ cup: await cupOf(req.group.id, cup.id) });
  });

  // --- Состав кубка целиком. Добавлять можно и после начала; убрать — только пока кубок не начался.
  app.put("/v1/groups/:group/cups/:cup/members", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const cup = await findCup(req);
    if (!cup.starts_on) throw new ApiError(409, "cup_undated", "В кубке без дат вся группа: сначала задайте даты");
    if (cup.day_offset >= cup.days) throw finished();
    const roster = cupRoster(req.body?.members, req.group.people);
    await groups.inTransaction(async (client) => {
      await client.query("select 1 from cups where id = $1 for update", [cup.id]);
      // Сверяется только с нынешними участниками группы: вышедшие в составе уже не считаются.
      const dropped = await client.query(
        `select m.participant_id from cup_members m join participants p on p.id = m.participant_id
         where m.cup_id = $1 and p.removed_at is null and not (m.participant_id = any($2::uuid[]))`,
        [cup.id, roster],
      );
      if (dropped.rows.length > 0) {
        if (cup.day_offset >= 0) throw new ApiError(409, "cup_started", "Кубок начался: из состава уже не убрать");
        await client.query("delete from cup_members where cup_id = $1 and participant_id = any($2::uuid[])", [
          cup.id,
          dropped.rows.map((row) => row.participant_id),
        ]);
      }
      await client.query("insert into cup_members (cup_id, participant_id) select $1, unnest($2::uuid[]) on conflict do nothing", [cup.id, roster]);
    });
    clearStats();
    res.json({ cup: await cupOf(req.group.id, cup.id) });
  });

  // --- Удалить кубок: любой, в том числе идущий (docs/spec-additions-removal-2026-12.md). Группа, участники и треки остаются.
  app.delete("/v1/groups/:group/cups/:cup", riderAuth, member, async (req, res) => {
    adminOnly(req);
    const { id } = await findCup(req);
    const [found] = await cupsWhere("c.group_id = $1 and c.id = $2", [req.group.id, id]);
    if (!found) throw noCup();
    const { cup } = found;
    // Чужие результаты могут быть у всего, кроме будущего кубка.
    if (cup.state !== "upcoming" && cup.members.some((person) => person !== req.group.me.id)) confirmName(req, cup.name);
    await keepMedals(req.group.id);
    const removed = await groups.inTransaction((client) => groups.removeCup(client, req.group.id, id));
    if (!removed) throw noCup();
    clearStats();
    res.json({ ok: true, group: await groupJson(req.group.id, req.rider.id) });
  });

  // --- Кубок и его сохранённый итог. Чужих личных времён в ответе нет: только моё время на трассах с королём.
  app.get("/v1/groups/:group/cups/:cup", riderAuth, member, async (req, res) => {
    const cup = await findCup(req);
    const json = await cupOf(req.group.id, cup.id);
    const saved = await groups.savedResults(cup.id);
    if (!saved) {
      res.json({ cup: json, results: null });
      return;
    }
    const { personal, crowns, ...results } = saved.results;
    const mine = personal?.[req.group.me.id] ?? {};
    res.json({
      cup: json,
      results: {
        savedAt: saved.saved_at,
        rulesVersion: saved.rules_version,
        ...results,
        crowns: crowns.map((crown) => ({ ...crown, mine: mine[crown.number] ?? null })),
      },
    });
  });
}

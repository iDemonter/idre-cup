// API игры: кубок, участники, треки, итоги дня, общий зачёт.
// Телефон подписывает запросы ключом устройства: Authorization: Bearer <ключ>.
// В базе лежит только хеш ключа (rider_keys). Ключ ведёт к профилю (riders), профиль — к участию в кубке
// (participants). Запросы самого профиля: src/profiles.js.

import { createHash, randomBytes, randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import express from "express";
import { analyze, meters } from "./analyzer.js";
import { scoreDay, sortDay } from "./scoring.js";
import { antiprizes, betScores, findTrains, trainScores } from "./social.js";
import { loadTrails, matchRun, toMeters, trailLabel } from "./trails.js";
import { TV_PAGE } from "./tv.js";
import { loadResorts, resortOf, seasonDay, seasonTable } from "./season.js";
import { mountKids } from "./kids.js";
import { mountProfiles } from "./profiles.js";
import { mountMySeasons } from "./my-seasons.js";
import { mountAchievements } from "./achievements.js";
import { CUP_COLUMNS, PERSON_COLUMNS, createGroupStore, currentCupSql } from "./group-store.js";
import { mountGroups } from "./groups.js";
import { mountBluff } from "./bluff-api.js";
import { mountMissions } from "./missions-api.js";
import { loadPlan } from "./plan.js";
import { MAX_DAYS, loadResortDays, resortDays } from "./resort-day.js";
import { closingTime, dayState, htmlLines, mergeSkistar, parseEdsasdalen, parseFlottsbro, parseIdre, parseSkiStockholm, parseSkistar, summarizeForecast } from "./conditions.js";

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // без похожих O/0 и I/1
// Часовой пояс курортов каталога: по нему считается «сегодня» у профиля без кубка (у кубка свой timezone, по умолчанию тот же).
const DEFAULT_TIMEZONE = "Europe/Stockholm";
const MAX_BATCH = 5000;

class ApiError extends Error {
  /** details: добавочные поля ответа рядом с error и message (например, название группы при name_taken). */
  constructor(status, code, message, details) {
    super(message ?? code);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

const hashToken = (token) => createHash("sha256").update(token).digest("hex");
const newToken = () => randomBytes(32).toString("base64url");

function cleanName(value, field = "name") {
  if (typeof value !== "string") throw new ApiError(400, "bad_request", `Нужно поле ${field}`);
  const name = value.trim().replace(/\s+/g, " ");
  if (name.length < 1 || name.length > 24) throw new ApiError(400, "bad_name", "Имя: от 1 до 24 символов");
  return name;
}

function cleanDate(value) {
  if (value === null || value === undefined || value === "") return null;
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(Date.parse(value))) {
    throw new ApiError(400, "bad_date", "Дата в виде 2027-01-03");
  }
  return value;
}

function cupJson(row) {
  return {
    id: row.id,
    name: row.name,
    code: row.invite_code,
    startsOn: row.starts_on,
    days: row.days,
    prize: row.prize,
    timezone: row.timezone,
    geofence: row.geofence,
    home: row.home_lat === null || row.home_lon === null ? null : { lat: row.home_lat, lon: row.home_lon },
    seasonFrom: row.season_from ?? null,
    seasonTo: row.season_to ?? null,
  };
}

// avatar: номер версии картинки или null, если аватара нет. Сама картинка: GET /v1/participants/:id/avatar.
// kid: детский профиль — без скорости и корон (docs/spec-additions-kids-2026-12.md).
const personJson = (row) => ({ id: row.id, name: row.name, isAdmin: row.is_admin, avatar: row.avatar ?? null, kid: row.kid });
// Колонки участника и кубка (PERSON_COLUMNS, CUP_COLUMNS) — в group-store.js: участник принадлежит группе,
// «кубок» прежних запросов — текущий кубок его группы.
// Точки трека принадлежат профилю. Условие «точки участника $1» в запросах к track_points.
const TRACK_OF = "rider_id = (select rider_id from participants where id = $1)";

/**
 * @param {import("express").Express} app
 * @param {{ db: import("pg").Pool, rules: object, attemptLimit?: number }} options
 */
export function mountApi(app, { db, rules, attemptLimit = 30, autoEvents = true, fetcher = globalThis.fetch, appleAudience }) {
  const trackRules = {
    holdSeconds: rules.day.speedHoldSeconds,
    reversal: rules.track.reversalMeters,
    minVertical: rules.track.minVerticalMeters,
    gap: rules.track.gapSeconds,
    movingSpeed: rules.track.movingSpeed,
  };
  const resort = { lat: rules.resort.lat, lon: rules.resort.lon };
  const trails = loadTrails(resort);
  // Территория кубка: круг вокруг вершины Idre Fjäll и дополнительные зоны (Idre Himmelfjäll).
  const areas = [
    { lat: rules.resort.lat, lon: rules.resort.lon, radiusKm: rules.resort.radiusKm },
    ...(rules.resort.extraAreas ?? []),
  ];
  const resorts = loadResorts(rules);
  // Группы, кубки в них, состав и сохранённые итоги (миграция 014).
  const groups = createGroupStore({ db, rules, ApiError });
  app.locals.groups = groups;
  const onTerritory = (point) => areas.some((area) => meters(area, point) <= area.radiusKm * 1000);

  // --- Защита от перебора кодов: не больше attemptLimit (30) попыток создать или войти за 10 минут с одного адреса.
  // bucket — отдельный счётчик: вход через Apple (два-три запроса на человека) не съедает попытки входа по коду
  // у остальных за тем же Wi-Fi.
  const attempts = new Map();
  function limit(req, bucket = "") {
    const forwarded = req.headers["cf-connecting-ip"] ?? req.headers["x-forwarded-for"];
    const address = bucket + ((Array.isArray(forwarded) ? forwarded[0] : forwarded)?.split(",")[0].trim() ?? req.socket.remoteAddress ?? "?");
    const now = Date.now();
    const recent = (attempts.get(address) ?? []).filter((time) => now - time < 600_000);
    if (recent.length >= attemptLimit) throw new ApiError(429, "too_many_requests", "Слишком много попыток, подождите 10 минут");
    recent.push(now);
    attempts.set(address, recent);
    if (attempts.size > 5000) attempts.clear();
  }

  // --- Кто спрашивает: ключ устройства → профиль → участие в активном кубке.
  // req.rider — профиль, req.key — ключ этого телефона, req.me — участник активного кубка или null.
  const bearer = (req) => {
    const header = req.headers.authorization ?? "";
    return header.startsWith("Bearer ") ? header.slice(7).trim() : "";
  };

  async function identify(req) {
    const token = bearer(req);
    if (!token) throw new ApiError(401, "no_token", "Нужен токен устройства");
    const found = await db.query(
      `select k.id as key_id, k.label, k.active_participant_id,
              (k.last_used_at is null or k.last_used_at < now() - interval '10 minutes') as stale,
              r.id, r.name, case when r.avatar is null then null else r.avatar_version end as avatar,
              extract(epoch from r.created_at)::float8 as created_at, r.guardian_id is not null as kid
       from rider_keys k join riders r on r.id = k.rider_id
       where k.key_hash = $1 and k.revoked_at is null and r.deleted_at is null`,
      [hashToken(token)],
    );
    if (found.rows.length === 0) throw new ApiError(401, "bad_token", "Участник не найден или удалён");
    const { key_id: keyId, label, active_participant_id: activeId, stale, ...rider } = found.rows[0];
    req.rider = rider;
    req.key = { id: keyId, label, token };
    req.me = await activeParticipant(db, rider.id, activeId);
    // Когда ключом пользовались последний раз: видно в списке устройств. Пишем не чаще раза в 10 минут.
    if (stale) await db.query("update rider_keys set last_used_at = now() where id = $1", [keyId]);
  }

  /**
   * Участие в группе, выбранной на этом телефоне; если оно удалено или не выбрано — последнее участие профиля.
   * cup_id — текущий кубок этой группы: в него идут прежние запросы кубка.
   */
  async function activeParticipant(client, riderId, preferredId) {
    const found = await client.query(
      `select ${currentCupSql("participants.group_id")} as cup_id, ${PERSON_COLUMNS} from participants
       where rider_id = $1 and removed_at is null
       order by (id = $2::uuid) desc nulls last, joined_at desc, id limit 1`,
      [riderId, preferredId ?? null],
    );
    return found.rows[0] ?? null;
  }

  // Запросы профиля: кубок не нужен.
  async function riderAuth(req, _res, next) {
    await identify(req);
    next();
  }

  // Детским профилем распоряжается взрослый: вход, имя, аватар и группы с телефона ребёнка не меняются.
  const kidDenied = (message = "Это делает взрослый, который создал профиль") => new ApiError(403, "kid_profile", message);
  function grownOnly(req, _res, next) {
    if (req.rider.kid) throw kidDenied();
    next();
  }

  // Запросы кубка: нужен участник активного кубка.
  async function auth(req, _res, next) {
    await identify(req);
    if (!req.me) throw new ApiError(409, "no_active_cup", "Сначала создайте кубок или войдите в него по коду");
    next();
  }

  // --- Профиль, ключи и участие: общие шаги для прежних запросов (/v1/cups, /v1/join) и запросов профиля.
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

  async function createRider(client, name) {
    const rider = await client.query(
      `insert into riders (name) values ($1)
       returning id, name, null::integer as avatar, extract(epoch from created_at)::float8 as created_at, false as kid`,
      [name],
    );
    return rider.rows[0];
  }

  /** Новый ключ устройства. Возвращает сам ключ: в базе остаётся только хеш. */
  async function issueKey(client, riderId, { participantId = null, label = null } = {}) {
    const token = newToken();
    await client.query(
      "insert into rider_keys (rider_id, key_hash, label, active_participant_id, last_used_at) values ($1, $2, $3, $4, now())",
      [riderId, hashToken(token), label, participantId],
    );
    return token;
  }

  /**
   * Ключ, выданный прежним запросом, пишется и в старую колонку участника. Новый код её не читает: она нужна,
   * чтобы прежний код сервера (если на него придётся вернуться) узнал этот телефон и до скрипта отката.
   */
  async function mirrorKey(client, riderId, participantId, token) {
    await client.query("update participants set device_token_hash = null where rider_id = $1 and device_token_hash is not null", [riderId]);
    await client.query("update participants set device_token_hash = $2 where id = $1", [participantId, hashToken(token)]);
  }

  // Прежнее создание кубка: группа и кубок в ней с тем же названием.
  const createCup = (client, fields) => groups.createLegacyCup(client, fields);

  /** Поля нового кубка из тела запроса и свободный код приглашения. Вызывается до транзакции: код подбирается своим соединением. */
  async function cupFields(body) {
    return {
      code: await uniqueCode(),
      cupName: cleanName(body?.cupName, "cupName"),
      startsOn: cleanDate(body?.startsOn),
      prize: typeof body?.prize === "string" ? body.prize.trim().slice(0, 120) || null : null,
      geofence: body?.geofence !== false,
    };
  }

  const groupOfCup = async (client, cupId) => (await client.query("select group_id from cups where id = $1", [cupId])).rows[0].group_id;

  // Прежний вход: человек становится участником группы и сразу попадает в состав её текущего кубка.
  async function addParticipant(client, { cupId, riderId, name, isAdmin = false }) {
    return groups.addMember(client, { groupId: await groupOfCup(client, cupId), riderId, name, isAdmin, joinCup: true });
  }

  /** Есть ли в группе этого кубка место и свободно ли имя. Профиль, который уже в группе, проверять не нужно. */
  async function checkSeat(cupId, name) {
    await groups.checkSeat(await groupOfCup(db, cupId), name, { legacy: true });
  }

  /** Код приглашения принадлежит группе; прежним запросам отдаётся её текущий кубок. */
  async function findCupByCode(value) {
    const code = typeof value === "string" ? value.trim().toUpperCase() : "";
    const cup = await db.query(
      `select ${CUP_COLUMNS} from cups where id = (select ${currentCupSql("found.id")} from groups found where found.invite_code = $1)`,
      [code],
    );
    if (cup.rows.length === 0) throw new ApiError(404, "no_cup", "Кубка с таким кодом нет");
    return cup.rows[0];
  }

  function adminOnly(req) {
    if (!req.me.is_admin) throw new ApiError(403, "admin_only", "Это может только админ кубка");
  }

  const loadCup = (cupId) => groups.loadCup(cupId);
  // Состав кубка: кто идёт в таблицу, пары, события, дуэли и игры. У кубка без дат это вся группа.
  const loadPeople = (cupId) => groups.roster(cupId);
  // Все участники группы: список людей, «кто где», зачёт сезона.
  const loadMembers = (groupId) => groups.members(groupId);
  const uniqueCode = () => groups.uniqueCode();

  /** Дуэли, ставки и игры — только для состава кубка. У прежних кубков в составе все, кто вошёл по коду. */
  async function inCupOnly(req) {
    const people = await loadPeople(req.me.cup_id);
    if (!people.some((person) => person.id === req.me.id)) throw new ApiError(403, "not_in_cup", "Вы не в составе этого кубка");
    return people;
  }

  // --- Кубок: создать. Прежний запрос нынешнего приложения: каждый раз новый профиль, ключ в заголовке не читается.
  // С уже имеющимся ключом кубок создаёт POST /v1/profile/cups.
  app.post("/v1/cups", async (req, res) => {
    limit(req);
    const name = cleanName(req.body?.name);
    const fields = await cupFields(req.body);
    const entry = await inTransaction(async (client) => {
      const rider = await createRider(client, name);
      const cup = await createCup(client, fields);
      const me = await addParticipant(client, { cupId: cup.id, riderId: rider.id, name, isAdmin: true });
      const token = await issueKey(client, rider.id, { participantId: me.id });
      await mirrorKey(client, rider.id, me.id, token);
      return { cup: cupJson(cup), me: personJson(me), token };
    });
    res.status(201).json(entry);
  });

  // --- Кубок: войти по коду. Прежний запрос: новый профиль. С имеющимся ключом — POST /v1/profile/cups/join.
  app.post("/v1/join", async (req, res) => {
    limit(req);
    const name = cleanName(req.body?.name);
    const cup = await findCupByCode(req.body?.code);
    await checkSeat(cup.id, name);
    const entry = await inTransaction(async (client) => {
      const rider = await createRider(client, name);
      const me = await addParticipant(client, { cupId: cup.id, riderId: rider.id, name });
      const token = await issueKey(client, rider.id, { participantId: me.id });
      await mirrorKey(client, rider.id, me.id, token);
      return { cup: cupJson(cup), me: personJson(me), token };
    });
    res.status(201).json(entry);
  });

  // --- Код возврата: участник (или админ за него) получает одноразовый код на сутки. Код принадлежит профилю.
  const newRestoreCode = () => Array.from({ length: 8 }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join("");
  // byOwner: код выдал себе сам владелец. Код, выданный админом кубка, годится только для прежнего /v1/restore,
  // который отключает телефоны владельца, — тихо добавить свой телефон к чужому профилю админ не может.
  async function issueRestoreCode(riderId, byOwner) {
    const code = newRestoreCode();
    await db.query(
      "update riders set restore_code_hash = $1, restore_expires = now() + interval '24 hours', restore_by_owner = $3 where id = $2",
      [hashToken(code), riderId, byOwner],
    );
    return code;
  }

  app.post("/v1/participants/:id/restore", auth, async (req, res) => {
    const person = await findPerson(req);
    if (person.kid) {
      // Код ребёнка выдаёт только его взрослый: ни сам ребёнок, ни админ.
      const mine = await db.query("select 1 from riders where id = $1 and guardian_id = $2", [person.rider_id, req.rider.id]);
      if (mine.rows.length === 0) throw kidDenied();
      res.json({ code: await issueRestoreCode(person.rider_id, true), name: person.name, hours: 24 });
      return;
    }
    if (person.id !== req.me.id) adminOnly(req);
    res.json({ code: await issueRestoreCode(person.rider_id, person.id === req.me.id), name: person.name, hours: 24 });
  });

  /**
   * Вход по коду возврата: профиль получает новый ключ, код гаснет.
   * replace: прежние ключи профиля отключаются (так работает нынешнее приложение: «старый телефон отключается»).
   * needCup: профилю без кубка код не подходит (прежний запрос отдаёт кубок, без него ответить нечем).
   * ownerOnly: подходит только код, который владелец выдал себе сам.
   */
  async function enterByRestoreCode(value, { replace, needCup, ownerOnly = false, label = null }) {
    const code = typeof value === "string" ? value.trim().toUpperCase() : "";
    return inTransaction(async (client) => {
      const found = await client.query(
        `select id, name, case when avatar is null then null else avatar_version end as avatar,
                extract(epoch from created_at)::float8 as created_at, guardian_id is not null as kid
         from riders
         where restore_code_hash = $1 and restore_expires > now() and deleted_at is null and (restore_by_owner or not $2)
         for update`,
        [code.length === 8 ? hashToken(code) : "", ownerOnly],
      );
      const rider = found.rows[0];
      const me = rider ? await activeParticipant(client, rider.id, null) : null;
      if (!rider || (needCup && !me)) {
        // На первом экране сюда вводят и код группы: он из 6 знаков, а вступают по нему уже со своим профилем.
        const message = code.length === 8
          ? "Код возврата не подошёл или истёк"
          : "Здесь нужен код из 8 знаков. Если это код группы, сначала войдите через Apple, а его введите потом: «Главная» → «Войти по коду».";
        throw new ApiError(404, "no_restore", message);
      }
      await client.query("update riders set restore_code_hash = null, restore_expires = null, restore_by_owner = false where id = $1", [
        rider.id,
      ]);
      if (replace) await client.query("update rider_keys set revoked_at = now() where rider_id = $1 and revoked_at is null", [rider.id]);
      const token = await issueKey(client, rider.id, { participantId: me?.id ?? null, label });
      if (replace && me) await mirrorKey(client, rider.id, me.id, token);
      return { rider, me, token };
    });
  }

  // --- Вход по коду возврата (прежний запрос): новый телефон получает ключ, старый перестаёт работать.
  app.post("/v1/restore", async (req, res) => {
    limit(req);
    const { me, token } = await enterByRestoreCode(req.body?.code, { replace: true, needCup: true });
    const cup = await loadCup(me.cup_id);
    res.json({ cup: cupJson(cup), me: personJson(me), token });
  });

  // --- Я, мой кубок и участники.
  // Ключ действует, но кубка у профиля нет: прежний ответ 401 bad_token. По нему нынешнее приложение
  // понимает, что участника убрали из кубка. Новое приложение спрашивает GET /v1/profile.
  app.get("/v1/me", riderAuth, async (req, res) => {
    if (!req.me) throw new ApiError(401, "bad_token", "Участник не найден или удалён");
    const [cup, people, plan] = await Promise.all([loadCup(req.me.cup_id), loadMembers(req.me.group_id), loadPlan(db, req.rider.id)]);
    // plan — только свой: он принадлежит профилю, другие участники его не видят ни здесь, ни где-либо ещё.
    res.json({ cup: cupJson(cup), me: personJson(req.me), participants: people.map(personJson), plan });
  });

  // --- Настройки кубка. Жильё может поставить любой участник, остальное меняет админ.
  app.patch("/v1/cup", auth, async (req, res) => {
    const body = req.body ?? {};
    const sets = [];
    const values = [];
    const set = (column, value) => {
      values.push(value);
      sets.push(`${column} = $${values.length}`);
    };

    if ("home" in body) {
      if (body.home === null) {
        set("home_lat", null);
        set("home_lon", null);
      } else {
        const { lat, lon } = body.home ?? {};
        if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
          throw new ApiError(400, "bad_home", "Жильё: нужны lat и lon");
        }
        set("home_lat", lat);
        set("home_lon", lon);
      }
    }
    const adminFields = ["name", "startsOn", "prize", "geofence", "seasonFrom", "seasonTo"].filter((field) => field in body);
    if (adminFields.length > 0) adminOnly(req);
    if ("name" in body) set("name", cleanName(body.name));
    const startsOn = "startsOn" in body ? { value: cleanDate(body.startsOn) } : null;
    if ("prize" in body) set("prize", typeof body.prize === "string" ? body.prize.trim().slice(0, 120) || null : null);
    if ("geofence" in body) set("geofence", body.geofence !== false);
    // Даты сезона принадлежат группе, остальное — её текущему кубку.
    const group = {};
    if ("seasonFrom" in body) group.season_from = cleanDate(body.seasonFrom);
    if ("seasonTo" in body) group.season_to = cleanDate(body.seasonTo);
    if (sets.length === 0 && !startsOn && Object.keys(group).length === 0) throw new ApiError(400, "bad_request", "Нечего менять");

    // Дата начала у прошедшего кубка с очками заводит новый кубок в группе: ответ — уже про него.
    const cupId = await groups.patchLegacyCup(req.me, { sets, values, group, startsOn });
    statsCache.clear(); // могла смениться территория или дата начала
    res.json({ cup: cupJson(await loadCup(cupId)) });
  });

  // --- Новый код приглашения (старый перестаёт работать).
  app.post("/v1/cup/code", auth, async (req, res) => {
    adminOnly(req);
    await groups.newCode(req.me.group_id);
    res.json({ cup: cupJson(await loadCup(req.me.cup_id)) });
  });

  async function findPerson(req) {
    const person = await db.query(
      `select ${PERSON_COLUMNS} from participants where id = $1 and group_id = $2 and removed_at is null`,
      [req.params.id, req.me.group_id],
    );
    if (person.rows.length === 0) throw new ApiError(404, "no_participant", "Такого участника в кубке нет");
    return person.rows[0];
  }

  const isUuid = (value) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
  app.param("id", (_req, _res, next, value) => {
    next(isUuid(value) ? undefined : new ApiError(404, "no_participant", "Такого участника в кубке нет"));
  });

  // --- Переименовать: себя может каждый, других только админ.
  app.patch("/v1/participants/:id", auth, grownOnly, async (req, res) => {
    const person = await findPerson(req);
    if (person.id !== req.me.id) adminOnly(req);
    const name = cleanName(req.body?.name);
    const people = await loadMembers(req.me.group_id);
    if (people.some((other) => other.id !== person.id && other.name.toLowerCase() === name.toLowerCase())) {
      throw new ApiError(409, "name_taken", "Такое имя в кубке уже есть");
    }
    const updated = await db.query(`update participants set name = $1 where id = $2 returning ${PERSON_COLUMNS}`, [name, person.id]);
    // Нынешнее приложение другого имени не знает: если человек переименовал себя сам и имя профиля было тем же, оно меняется следом.
    if (person.id === req.me.id) {
      await db.query("update riders set name = $1 where id = $2 and name = $3", [name, person.rider_id, person.name]);
    }
    res.json({ participant: personJson(updated.rows[0]) });
  });

  // --- Удалить участника из кубка. Профиль и его треки остаются у человека, в зачёт кубка он больше не попадает.
  app.delete("/v1/participants/:id", auth, async (req, res) => {
    adminOnly(req);
    const person = await findPerson(req);
    if (person.id === req.me.id) throw new ApiError(409, "self_remove", "Сначала передайте права админа");
    await groups.removeMember(db, person.id);
    res.json({ ok: true });
  });

  // --- Передать права админа.
  app.post("/v1/participants/:id/admin", auth, async (req, res) => {
    adminOnly(req);
    const person = await findPerson(req);
    if (person.kid) throw kidDenied("Детский профиль не может быть админом");
    await inTransaction(async (client) => {
      await client.query("update participants set is_admin = false where group_id = $1", [req.me.group_id]);
      await client.query("update participants set is_admin = true where id = $1", [person.id]);
    });
    res.json({ ok: true });
  });

  // --- Аватар: телефон присылает готовую маленькую картинку (JPEG или PNG, до 300 КБ).
  const imageType = (bytes) => {
    if (bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8) return "image/jpeg";
    if (bytes.length > 8 && bytes.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47]))) return "image/png";
    return null;
  };

  // Прежняя копия картинки в participants (до миграции 011) не должна пережить замену или удаление аватара.
  const dropOldAvatar = (riderId) => db.query("update participants set avatar = null where rider_id = $1 and avatar is not null", [riderId]);

  // Аватар принадлежит профилю: он один во всех кубках. /v1/me/avatar — прежний адрес, /v1/profile/avatar — новый.
  const avatarBody = express.raw({ type: ["image/jpeg", "image/png"], limit: "300kb" });
  async function saveAvatar(riderId, image) {
    if (!Buffer.isBuffer(image) || !imageType(image)) throw new ApiError(400, "bad_image", "Нужна картинка JPEG или PNG");
    const updated = await db.query(
      "update riders set avatar = $1, avatar_version = avatar_version + 1 where id = $2 returning avatar_version",
      [image, riderId],
    );
    await dropOldAvatar(riderId);
    return updated.rows[0].avatar_version;
  }
  async function dropAvatar(riderId) {
    await db.query("update riders set avatar = null, avatar_version = avatar_version + 1 where id = $1", [riderId]);
    await dropOldAvatar(riderId);
  }

  app.put(["/v1/me/avatar", "/v1/profile/avatar"], riderAuth, grownOnly, avatarBody, async (req, res) => {
    res.json({ avatar: await saveAvatar(req.rider.id, req.body) });
  });

  app.delete(["/v1/me/avatar", "/v1/profile/avatar"], riderAuth, grownOnly, async (req, res) => {
    await dropAvatar(req.rider.id);
    res.json({ avatar: null });
  });

  function sendAvatar(res, bytes) {
    res.set("Content-Type", imageType(bytes) ?? "application/octet-stream");
    res.set("Cache-Control", "private, max-age=31536000, immutable");
    res.send(bytes);
  }

  // Картинку видят только участники той же группы. Адрес с ?v=версия можно кешировать навсегда.
  app.get("/v1/participants/:id/avatar", auth, async (req, res) => {
    const found = await db.query(
      `select r.avatar from participants p join riders r on r.id = p.rider_id
       where p.id = $1 and p.group_id = $2 and p.removed_at is null and r.avatar is not null`,
      [req.params.id, req.me.group_id],
    );
    if (found.rows.length === 0) throw new ApiError(404, "no_avatar", "Аватара нет");
    sendAvatar(res, found.rows[0].avatar);
  });

  // Свой аватар: виден и без кубка.
  app.get("/v1/profile/avatar", riderAuth, async (req, res) => {
    const found = await db.query("select avatar from riders where id = $1 and avatar is not null", [req.rider.id]);
    if (found.rows.length === 0) throw new ApiError(404, "no_avatar", "Аватара нет");
    sendAvatar(res, found.rows[0].avatar);
  });

  // --- Треки: телефон присылает точки пачками. Повторная отправка тех же точек безвредна.
  // Точки принадлежат профилю: кубок для приёма не нужен, а день виден во всех кубках человека.
  const lastPoint = async (riderId) =>
    (await db.query("select extract(epoch from max(ts))::float8 as last from track_points where rider_id = $1", [riderId])).rows[0].last;

  app.post("/v1/tracks", riderAuth, async (req, res) => {
    const points = req.body?.points;
    if (!Array.isArray(points) || points.length === 0) throw new ApiError(400, "bad_request", "Нужен массив points");
    if (points.length > MAX_BATCH) throw new ApiError(413, "too_many_points", `Не больше ${MAX_BATCH} точек за раз`);

    const now = Date.now() / 1000;
    const columns = { t: [], lat: [], lon: [], alt: [], speed: [], acc: [] };
    for (const point of points) {
      if (!Array.isArray(point) || point.length < 6 || !point.slice(0, 6).every(Number.isFinite)) {
        throw new ApiError(400, "bad_point", "Точка: [время, широта, долгота, высота, скорость, точность]");
      }
      const [t, lat, lon, alt, speed, acc] = point;
      if (Math.abs(lat) > 90 || Math.abs(lon) > 180) throw new ApiError(400, "bad_point", "Широта или долгота вне диапазона");
      if (t > now + 86_400 || t < now - 60 * 86_400) continue; // часы телефона сбиты или точка слишком старая
      columns.t.push(t);
      columns.lat.push(lat);
      columns.lon.push(lon);
      columns.alt.push(alt);
      columns.speed.push(speed);
      columns.acc.push(acc);
    }

    let saved = 0;
    if (columns.t.length > 0) {
      const inserted = await db.query(
        // Строка профиля запирается на чтение: удаление профиля (оно берёт её на запись) дождётся вставки,
        // а вставка после удаления не найдёт владельца и ничего не запишет.
        `with owner as (select id from riders where id = $1 and deleted_at is null for share)
         insert into track_points (rider_id, participant_id, ts, lat, lon, altitude_m, speed_mps, h_accuracy_m)
         select owner.id, $8, to_timestamp(u.t), u.lat, u.lon, u.alt, u.speed, u.acc
         from owner, unnest($2::double precision[], $3::double precision[], $4::double precision[], $5::real[], $6::real[], $7::real[])
           as u(t, lat, lon, alt, speed, acc)
         on conflict do nothing`,
        // participant_id — справка, через какой кубок пришла точка (нужна только для отката миграции 011).
        [req.rider.id, columns.t, columns.lat, columns.lon, columns.alt, columns.speed, columns.acc, req.me?.id ?? null],
      );
      saved = inserted.rowCount;
      if (saved > 0) noteEdit(req.rider.id, columns.t);
      // И при повторе пачки: в прошлый раз сервер мог упасть, когда точки уже записались, а пометка ещё нет.
      await reopenSettled(req.rider.id, columns.t);
      // Новые точки: архив катания пересчитает задетые дни после ответа телефону (archive-store.js).
      if (saved > 0) rideArchive.note(req.rider.id, columns.t);
    }
    res.json({ received: points.length, saved, last: await lastPoint(req.rider.id) });
  });

  // Последняя точка перед первой из known, которой в базе нет; все на месте — просто последняя.
  // Миллисекунда запаса: прежние сборки приложения слали время до микросекунд, а помнят его до миллисекунд.
  const lastBeforeGap = async (riderId, known) =>
    (
      await db.query(
        `select extract(epoch from max(ts))::float8 as last from track_points
         where rider_id = $1 and ts < coalesce(
           (select to_timestamp(min(k.t)) from unnest($2::double precision[]) as k(t)
            where not exists (
              select 1 from track_points p
              where p.rider_id = $1 and p.ts between to_timestamp(k.t - 0.001) and to_timestamp(k.t + 0.001))),
           'infinity')`,
        [riderId, known],
      )
    ).rows[0].last;

  // --- До какого времени сервер уже знает мой трек (после переустановки телефон шлёт только новое).
  // known — времена точек, которые сервер этому телефону уже подтвердил: по ним видно, что базу вернули из копии.
  // Одного last для этого мало: точки, пришедшие после возврата или с другого телефона, закрывают пропажу.
  app.get("/v1/tracks/last", riderAuth, async (req, res) => {
    const known = String(req.query.known ?? "")
      .split(",")
      .map(Number)
      .filter((t) => t > 0 && t < 1e11)
      .slice(0, 500);
    res.json({ last: known.length > 0 ? await lastBeforeGap(req.rider.id, known) : await lastPoint(req.rider.id) });
  });

  const statsCache = new Map();
  // Идущие расчёты: зачёт считает все дни кубка разом, и каждый просит одни и те же дни людей. Один трек грузится
  // и разбирается один раз: без этого таблица на 16 человек считалась бы дольше, чем её ждёт телефон.
  const counting = new Map();
  function shared(key, work) {
    if (!counting.has(key)) counting.set(key, work().finally(() => counting.delete(key)));
    return counting.get(key);
  }

  // Когда к какому часу трека профиля пришли новые точки: порядковый номер последней пачки. Пока у отрезка номер
  // прежний, посчитанное верно, и базу можно не спрашивать: иначе зачёт на 16 человек — это сотни запросов на экран.
  const edits = new Map(); // профиль → (час с 1970 → номер)
  let editNumber = 0;
  function noteEdit(riderId, times) {
    editNumber += 1;
    if (!edits.has(riderId)) edits.set(riderId, new Map());
    const hours = edits.get(riderId);
    for (const t of times) hours.set(Math.floor(t / 3600), editNumber);
  }
  function lastEdit(riderId, from, to) {
    const hours = edits.get(riderId);
    let last = 0;
    if (hours) for (let hour = Math.floor(from / 3600); hour <= Math.floor(to / 3600); hour += 1) last = Math.max(last, hours.get(hour) ?? 0);
    return last;
  }
  // Точки могли поменять и мимо сервера (руками в базе): раз в минуту посчитанное всё же сверяется с базой.
  const TRUST_MS = 60_000;

  const riderIds = new Map(); // участник → профиль: не меняется
  async function riderOf(participantId) {
    if (!riderIds.has(participantId)) {
      const found = await db.query("select rider_id from participants where id = $1", [participantId]);
      riderIds.set(participantId, found.rows[0].rider_id);
    }
    return riderIds.get(participantId);
  }

  /**
   * Посчитанное по точкам участника за отрезок [from, to] (секунды с 1970). Пересчитывается, только когда изменились
   * сами точки отрезка. kind различает расчёты, count получает точки и возвращает итог.
   */
  async function trackStats(kind, participantId, from, to, cup, count) {
    const riderId = await riderOf(participantId);
    const key = `${kind}|${participantId}|${from}|${to}|${cup.geofence}`;
    // Номер берётся до чтения точек: пачка, пришедшая во время расчёта, сделает его устаревшим.
    const edit = lastEdit(riderId, from, to);
    const cached = statsCache.get(key);
    if (cached && cached.edit === edit && performance.now() - cached.checkedAt < TRUST_MS) return cached.stats;
    return shared(`${key}|${edit}`, async () => {
      const range = "rider_id = $1 and ts >= to_timestamp($2) and ts <= to_timestamp($3)";
      const checkedAt = performance.now();
      const mark = (
        await db.query(`select count(*)::int as count, extract(epoch from max(ts))::float8 as last from track_points where ${range}`, [riderId, from, to])
      ).rows[0];
      if (cached && cached.count === mark.count && cached.last === mark.last) {
        Object.assign(cached, { edit, checkedAt });
        return cached.stats;
      }
      const loaded = mark.count > 0 ? (await db.query(`select ${POINT_COLUMNS} from track_points where ${range} order by ts`, [riderId, from, to])).rows : [];
      const stats = count(loaded);
      statsCache.set(key, { count: mark.count, last: mark.last, edit, checkedAt, stats });
      if (statsCache.size > 2000) statsCache.delete(statsCache.keys().next().value);
      return stats;
    });
  }

  const daySpans = new Map(); // «пояс|дата» → [начало, конец) дня в секундах
  async function daySpan(date, timezone) {
    const key = `${timezone}|${date}`;
    if (!daySpans.has(key)) {
      const found = await db.query(
        `select extract(epoch from ($1::date::timestamp at time zone $2))::float8 as start,
                extract(epoch from (($1::date + 1)::timestamp at time zone $2))::float8 as finish`,
        [date, timezone],
      );
      if (daySpans.size > 1000) daySpans.clear();
      daySpans.set(key, found.rows[0]);
    }
    return daySpans.get(key);
  }
  // Последняя миллисекунда дня: точки пишутся с точностью до долей секунды, следующий день начинается с новой.
  const oneDay = async (kind, participantId, date, cup, count) => {
    const { start, finish } = await daySpan(date, cup.timezone);
    return trackStats(kind, participantId, start, finish - 0.001, cup, count);
  };

  // --- Итоги по набору точек: скорость, перепад, спуски и пройденные трассы.
  function summarize(rows, cup) {
    // Вне территории курорта точки в зачёт не идут (кроме кубков с выключенной территорией).
    const points = cup.geofence ? rows.filter((point) => onTerritory(point)) : rows;
    const full = analyze(points, trackRules);
    // Какие трассы пройдены на каждом спуске и за сколько: для корон, автогонок и дуэлей.
    const trailRuns = [];
    for (const segment of full.segments) {
      if (segment.kind !== "run") continue;
      const run = points
        .filter((point) => point.t >= segment.start - 20 && point.t <= segment.end + 5)
        .map((point) => {
          const [x, y] = toMeters(resort, point.lat, point.lon);
          return { t: point.t, x, y };
        });
      trailRuns.push(...matchRun(run, trails));
    }
    const runSegments = full.segments.filter((segment) => segment.kind === "run");
    return {
      topSpeed: full.topSpeed,
      vertical: Math.round(full.vertical),
      runs: full.runs,
      distance: Math.round(full.runDistance),
      trailRuns,
      // Для антипризов вечера: начало первого подъёма, первого спуска и конец последнего спуска.
      spans: {
        firstLift: full.segments.find((segment) => segment.kind === "lift")?.start ?? null,
        firstRun: runSegments[0]?.start ?? null,
        lastRun: runSegments.at(-1)?.end ?? null,
      },
    };
  }

  const POINT_COLUMNS =
    "extract(epoch from ts)::float8 as t, lat, lon, coalesce(altitude_m, 0)::float8 as alt, coalesce(speed_mps, -1)::float8 as speed";

  // --- Итоги участника за отрезок времени (секунды с 1970): по ним считаются дуэли.
  const rangeStats = (participantId, from, to, cup) => trackStats("range", participantId, from, to, cup, (rows) => summarize(rows, cup));

  /** Точки участника за день, одна на окно sampleSeconds, по времени. Вне территории кубка — только если она не включена. */
  async function dayPoints(participantId, date, cup, sampleSeconds) {
    const found = await db.query(
      `select distinct on (floor(extract(epoch from ts) / $4)) ${POINT_COLUMNS}
       from track_points
       where ${TRACK_OF} and ts >= ($2::date::timestamp at time zone $3) and ts < (($2::date + 1)::timestamp at time zone $3)
       order by floor(extract(epoch from ts) / $4), ts`,
      [participantId, date, cup.timezone, sampleSeconds],
    );
    return cup.geofence ? found.rows.filter((point) => onTerritory(point)) : found.rows;
  }

  // --- Итоги дня участника по его треку. Пересчитываются, только когда пришли новые точки.
  const dayStats = (participantId, date, cup) => oneDay("day", participantId, date, cup, (rows) => summarize(rows, cup));

  async function today(cup) {
    const now = await db.query("select to_char((now() at time zone $1)::date, 'YYYY-MM-DD') as date", [cup.timezone]);
    return now.rows[0].date;
  }

  const addDays = (date, days) => new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
  const daysBetween = (from, to) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000);

  /** Номер дня кубка (с 1) и множитель очков. Вне дат кубка: день без номера, множитель 1. */
  function dayInfo(cup, date) {
    if (!cup.starts_on) return { dayNumber: null, multiplier: 1 };
    const number = daysBetween(cup.starts_on, date) + 1;
    if (number < 1 || number > cup.days) return { dayNumber: null, multiplier: 1 };
    return { dayNumber: number, multiplier: number === cup.days ? rules.lastDayMultiplier : 1 };
  }

  /** Дни, когда у участников есть точки: строки { participant_id, date } по датам. Прыжками по индексу, а не перебором всех точек. */
  async function trackDates(participantIds, timezone, from, until) {
    const found = await db.query(
      `with recursive steps as (
         select p.id, p.rider_id,
                (select min(t.ts) from track_points t where t.rider_id = p.rider_id and t.ts >= ($3::date::timestamp at time zone $2)) as ts
         from participants p where p.id = any($1::uuid[])
         union all
         select s.id, s.rider_id,
                (select min(t.ts) from track_points t
                 where t.rider_id = s.rider_id and t.ts >= (((s.ts at time zone $2)::date + 1)::timestamp at time zone $2))
         from steps s where s.ts is not null and (s.ts at time zone $2)::date < $4::date
       )
       select id as participant_id, to_char((ts at time zone $2)::date, 'YYYY-MM-DD') as date
       from steps where ts is not null and (ts at time zone $2)::date <= $4::date order by 2`,
      [participantIds, timezone, from, until],
    );
    return found.rows;
  }

  /** Дни, которые идут в зачёт на дату until включительно. */
  async function countedDates(cup, people, until) {
    if (cup.starts_on) {
      const count = Math.min(cup.days, daysBetween(cup.starts_on, until) + 1);
      return Array.from({ length: Math.max(count, 0) }, (_, index) => addDays(cup.starts_on, index));
    }
    const found = await trackDates(people.map((person) => person.id), cup.timezone, "1970-01-02", until);
    return [...new Set(found.map((row) => row.date))].slice(-14);
  }

  /**
   * Лучшие времена на трассах за зачётные дни до даты until включительно.
   * holders: трасса → { id, seconds, at } (король), personal: участник → (трасса → секунды).
   * Ребёнок корон не держит; его трассы в personal нужны «Разведке».
   */
  async function bestTimes(cup, people, until) {
    const holders = new Map();
    const personal = new Map(people.map((person) => [person.id, new Map()]));
    for (const date of await countedDates(cup, people, until)) {
      for (const person of people) {
        for (const run of (await dayStats(person.id, date, cup)).trailRuns) {
          const mine = personal.get(person.id);
          if (!mine.has(run.number) || run.seconds < mine.get(run.number)) mine.set(run.number, run.seconds);
          if (person.kid) continue;
          const best = holders.get(run.number);
          // При равном времени король тот, кто проехал раньше.
          if (!best || run.seconds < best.seconds || (run.seconds === best.seconds && run.end < best.at)) {
            holders.set(run.number, { id: person.id, seconds: run.seconds, at: run.end });
          }
        }
      }
    }
    return { holders, personal };
  }

  // --- Дуэли один на один. Вызов → ответ → отрезок времени → итог по трекам обоих.
  const duelRules = rules.duel;
  const DUEL_KINDS = ["race", "speed", "endurance"];
  const DUEL_COLUMNS = `id, cup_id, challenger_id, opponent_id, kind, trail, minutes, stake, status,
    extract(epoch from created_at)::float8 as created_at, extract(epoch from starts_at)::float8 as starts_at,
    extract(epoch from ends_at)::float8 as ends_at, winner_id, challenger_value, opponent_value`;
  const trailNames = new Map(trails.map((trail) => [trail.number, trail.name]));

  async function serverNow() {
    const now = await db.query("select extract(epoch from now())::float8 as now");
    return now.rows[0].now;
  }

  /** Что сравнивается: гонка = секунды на трассе (меньше лучше), скорость = м/с, выносливость = метры перепада. */
  function duelValue(duel, stats) {
    if (duel.kind === "race") {
      const times = stats.trailRuns.filter((run) => run.number === duel.trail).map((run) => run.seconds);
      return times.length > 0 ? Math.min(...times) : null;
    }
    if (stats.runs === 0) return null;
    return duel.kind === "speed" ? Math.round(stats.topSpeed * 36) / 36 : stats.vertical;
  }

  async function duelValues(duel, cup) {
    const [challenger, opponent] = await Promise.all(
      [duel.challenger_id, duel.opponent_id].map((id) => rangeStats(id, duel.starts_at, duel.ends_at, cup)),
    );
    return [duelValue(duel, challenger), duelValue(duel, opponent)];
  }

  /** Победитель или null при ничьей. Кто не показал результата, проигрывает тому, кто показал. */
  function duelWinner(duel, challenger, opponent) {
    if (challenger === null && opponent === null) return null;
    if (challenger === null) return duel.opponent_id;
    if (opponent === null) return duel.challenger_id;
    if (challenger === opponent) return null;
    const challengerWins = duel.kind === "race" ? challenger < opponent : challenger > opponent;
    return challengerWins ? duel.challenger_id : duel.opponent_id;
  }

  /**
   * Точки пришли после того, как итог дуэли или события уже подведён: телефон был без связи дольше, чем сервер ждёт.
   * Итог помечается устаревшим (settled_at пусто) и пересчитывается при ближайшем обращении, поэтому день, отправленный
   * вечером, даёт те же очки, что отправленный сразу. Сохранённый итог прошедшего кубка не меняется.
   * Не меняется и итог с тем, кто вышел из группы: при удалении профиля его трек стёрт, считать заново не по чему.
   * Событиям нужны и точки до начала: от них зависят «своя лучшая скорость» и «новая трасса».
   */
  async function reopenSettled(riderId, times) {
    let first = Infinity;
    let last = -Infinity;
    for (const t of times) {
      if (t < first) first = t;
      if (t > last) last = t;
    }
    const unsaved = (cupId) => `not exists (select 1 from cup_results r where r.cup_id = ${cupId})`;
    await db.query(
      `update duels d set settled_at = null from participants p
       where p.rider_id = $1 and p.id in (d.challenger_id, d.opponent_id) and d.status = 'finished'
         and d.starts_at <= to_timestamp($3) and d.ends_at >= to_timestamp($2) and ${unsaved("d.cup_id")}
         and not exists (select 1 from participants o where o.id in (d.challenger_id, d.opponent_id) and o.removed_at is not null)`,
      [riderId, first, last],
    );
    await db.query(
      `update events e set settled_at = null from participants p join cups c on c.group_id = p.group_id
       where p.rider_id = $1 and p.removed_at is null and e.cup_id = c.id and e.status = 'finished'
         and e.ends_at >= to_timestamp($2) and ${unsaved("c.id")}
         and not exists (select 1 from participants o where o.id = e.leader_id and o.removed_at is not null)`,
      [riderId, first],
    );
  }

  /** Двигает дуэли кубка: вызовы без ответа гаснут, закончившиеся получают итог. */
  async function refreshDuels(cup) {
    await db.query(
      "update duels set status = 'expired' where cup_id = $1 and status = 'pending' and created_at < now() - make_interval(mins => $2)",
      [cup.id, duelRules.answerMinutes],
    );
    const due = await db.query(
      `select ${DUEL_COLUMNS}, xmin::text as version from duels
       where cup_id = $1 and ((status = 'active' and ends_at < now() - make_interval(secs => $2)) or (status = 'finished' and settled_at is null))`,
      [cup.id, duelRules.settleDelaySeconds],
    );
    if (due.rows.length === 0) return;
    const now = await serverNow();
    for (const duel of due.rows) {
      // Телефон мог быть без связи: ждём, пока от обоих придут точки позже конца дуэли, но не дольше waitForTracksMinutes.
      const lasts = await db.query(
        `select p.id as participant_id, extract(epoch from max(t.ts))::float8 as last
         from participants p join track_points t on t.rider_id = p.rider_id
         where p.id = any($1::uuid[]) and t.ts >= to_timestamp($2) group by p.id`,
        [[duel.challenger_id, duel.opponent_id], duel.ends_at],
      );
      const seen = new Map(lasts.rows.map((row) => [row.participant_id, row.last]));
      const complete = [duel.challenger_id, duel.opponent_id].every((id) => (seen.get(id) ?? 0) >= duel.ends_at);
      if (duel.status === "active" && !complete && now < duel.ends_at + duelRules.waitForTracksMinutes * 60) continue;
      const [challenger, opponent] = await duelValues(duel, cup);
      // version: пока считали, могли прийти ещё точки — тогда строка изменилась, и итог подведёт следующий запрос.
      await db.query(
        `update duels set status = 'finished', winner_id = $2, challenger_value = $3, opponent_value = $4, settled_at = now()
         where id = $1 and xmin::text = $5`,
        [duel.id, duelWinner(duel, challenger, opponent), challenger, opponent, duel.version],
      );
    }
  }

  /** Сколько дуэлей (идущих и законченных) у участника сегодня и сколько из них с этим соперником. */
  async function duelCounts(cup, personId, otherId) {
    const found = await db.query(
      `select count(*)::int as total,
              count(*) filter (where challenger_id = $3 or opponent_id = $3)::int as pair
       from duels
       where cup_id = $1 and status in ('active', 'finished') and (challenger_id = $2 or opponent_id = $2)
         and (starts_at at time zone $4)::date = (now() at time zone $4)::date`,
      [cup.id, personId, otherId, cup.timezone],
    );
    return found.rows[0];
  }

  async function checkDuelLimits(cup, me, other, otherName) {
    const mine = await duelCounts(cup, me, other);
    if (mine.total >= duelRules.perDayLimit) {
      throw new ApiError(409, "duel_limit", `На сегодня дуэли закончились: не больше ${duelRules.perDayLimit} в день`);
    }
    if (mine.pair >= duelRules.perPairPerDay) throw new ApiError(409, "duel_pair", `С ${otherName} сегодня уже была дуэль`);
    const theirs = await duelCounts(cup, other, me);
    if (theirs.total >= duelRules.perDayLimit) throw new ApiError(409, "duel_limit", `У ${otherName} на сегодня дуэли закончились`);
  }

  /** До какого момента принимаются ставки: от вызова и ещё несколько минут после начала дуэли. */
  function betClosesAt(duel) {
    if (duel.status === "pending") return duel.created_at + (duelRules.answerMinutes + duelRules.bet.minutesAfterStart) * 60;
    return duel.starts_at === null ? null : duel.starts_at + duelRules.bet.minutesAfterStart * 60;
  }
  const betsOpen = (duel, now) => (duel.status === "pending" || duel.status === "active") && now <= betClosesAt(duel);

  /** Ставки на дуэли: id дуэли → список. */
  async function loadBets(duelIds) {
    const result = new Map();
    if (duelIds.length === 0) return result;
    const found = await db.query(
      "select duel_id, participant_id, pick_id, stake from duel_bets where duel_id = any($1::uuid[]) order by created_at",
      [duelIds],
    );
    for (const row of found.rows) {
      if (!result.has(row.duel_id)) result.set(row.duel_id, []);
      result.get(row.duel_id).push(row);
    }
    return result;
  }

  /** Ставки в ответе: сколько на кого, моя ставка, а после итога — кто сколько выиграл. */
  function betsJson(duel, bets, names, now, meId) {
    const settled = duel.status === "finished";
    return {
      open: betsOpen(duel, now),
      closesAt: duel.status === "pending" || duel.status === "active" ? betClosesAt(duel) : null,
      stake: duelRules.bet.stake,
      challenger: bets.filter((bet) => bet.pick_id === duel.challenger_id).length,
      opponent: bets.filter((bet) => bet.pick_id === duel.opponent_id).length,
      mine: bets.find((bet) => bet.participant_id === meId)?.pick_id ?? null,
      list: bets.map((bet) => ({
        id: bet.participant_id,
        name: names.get(bet.participant_id) ?? "?",
        pick: bet.pick_id,
        // До итога очков нет; ничья ставку возвращает.
        points: settled ? (duel.winner_id ? (bet.pick_id === duel.winner_id ? bet.stake : -bet.stake) : 0) : null,
      })),
    };
  }

  function duelJson(duel, names, now, live, bets = [], meId = null) {
    const value = (side) => (live ? live[side] : duel[`${side}_value`]);
    const person = (side) => ({ id: duel[`${side}_id`], name: names.get(duel[`${side}_id`]) ?? "?", value: value(side) ?? null });
    return {
      id: duel.id,
      kind: duel.kind,
      trail: duel.trail === null ? null : { number: duel.trail, name: trailNames.get(duel.trail) ?? "" },
      minutes: duel.minutes,
      stake: duel.stake,
      // counting: время вышло, сервер ждёт остаток треков и считает итог.
      status: duel.status === "active" && now > duel.ends_at ? "counting" : duel.status,
      createdAt: duel.created_at,
      answerBy: duel.status === "pending" ? duel.created_at + duelRules.answerMinutes * 60 : null,
      startsAt: duel.starts_at,
      endsAt: duel.ends_at,
      challenger: person("challenger"),
      opponent: person("opponent"),
      winner: duel.winner_id,
      bets: betsJson(duel, bets, names, now, meId),
    };
  }

  async function duelNames(cupId) {
    // С удалёнными участниками: их имена остаются в истории дуэлей.
    const found = await db.query("select id, name from participants where group_id = (select group_id from cups where id = $1)", [cupId]);
    return new Map(found.rows.map((row) => [row.id, row.name]));
  }

  async function oneDuel(cup, id, meId = null) {
    const [found, names, now, bets] = await Promise.all([
      db.query(`select ${DUEL_COLUMNS} from duels where id = $1 and cup_id = $2`, [id, cup.id]),
      duelNames(cup.id),
      serverNow(),
      loadBets([id]),
    ]);
    return duelJson(found.rows[0], names, now, null, bets.get(id) ?? [], meId);
  }

  // --- Дуэли кубка: свежие сверху, у идущих сразу текущие результаты.
  app.get("/v1/duels", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    await refreshDuels(cup);
    const [found, names, now, mine] = await Promise.all([
      db.query(`select ${DUEL_COLUMNS} from duels where cup_id = $1 order by created_at desc limit 40`, [cup.id]),
      duelNames(cup.id),
      serverNow(),
      duelCounts(cup, req.me.id, req.me.id),
    ]);
    const allBets = await loadBets(found.rows.map((duel) => duel.id));
    const duels = [];
    for (const duel of found.rows) {
      let live = null;
      if (duel.status === "active") {
        const [challenger, opponent] = await duelValues(duel, cup);
        live = { challenger, opponent };
      }
      duels.push(duelJson(duel, names, now, live, allBets.get(duel.id) ?? [], req.me.id));
    }
    res.json({
      now,
      stake: duelRules.stake,
      answerMinutes: duelRules.answerMinutes,
      minutes: duelRules.minutes,
      betStake: duelRules.bet.stake,
      betMinutesAfterStart: duelRules.bet.minutesAfterStart,
      left: Math.max(0, duelRules.perDayLimit - mine.total),
      duels,
    });
  });

  // --- Вызвать на дуэль.
  app.post("/v1/duels", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const body = req.body ?? {};
    const kind = body.kind;
    if (!DUEL_KINDS.includes(kind)) throw new ApiError(400, "bad_duel", "Вид дуэли: race, speed или endurance");
    if (!duelRules.minutes[kind].includes(body.minutes)) {
      throw new ApiError(400, "bad_duel", `Время дуэли: ${duelRules.minutes[kind].join(" или ")} минут`);
    }
    let trail = null;
    if (kind === "race") {
      if (!trailNames.has(body.trail)) throw new ApiError(400, "bad_duel", "Для гонки нужна зачётная трасса");
      trail = body.trail;
    }
    if (typeof body.opponent !== "string" || !isUuid(body.opponent) || body.opponent === req.me.id) {
      throw new ApiError(400, "bad_duel", "Нужен соперник из кубка");
    }
    // И тот, кто вызывает, и соперник — из состава кубка.
    const other = (await inCupOnly(req)).find((person) => person.id === body.opponent);
    if (!other) throw new ApiError(404, "no_participant", "Такого участника в кубке нет");
    if (kind !== "endurance") {
      if (req.me.kid) throw kidDenied("Дуэли на скорость и время для детского профиля закрыты. Есть «Выносливость»");
      if (other.kid) throw kidDenied(`С участником ${other.name} дуэли на скорость и время закрыты: это детский профиль. Есть «Выносливость»`);
    }

    await refreshDuels(cup);
    const busy = await db.query(
      `select challenger_id, opponent_id from duels
       where cup_id = $1 and status in ('pending', 'active')
         and (challenger_id = any($2::uuid[]) or opponent_id = any($2::uuid[]))`,
      [cup.id, [req.me.id, other.id]],
    );
    if (busy.rows.some((row) => row.challenger_id === req.me.id || row.opponent_id === req.me.id)) {
      throw new ApiError(409, "duel_busy", "Сначала закончите свою дуэль или дождитесь ответа на вызов");
    }
    if (busy.rows.length > 0) throw new ApiError(409, "duel_busy", `${other.name} сейчас в другой дуэли`);
    await checkDuelLimits(cup, req.me.id, other.id, other.name);

    const created = await db.query(
      `insert into duels (cup_id, challenger_id, opponent_id, kind, trail, minutes, stake)
       values ($1, $2, $3, $4, $5, $6, $7) returning id`,
      [cup.id, req.me.id, other.id, kind, trail, body.minutes, duelRules.stake],
    );
    res.status(201).json({ duel: await oneDuel(cup, created.rows[0].id, req.me.id) });
  });

  // --- Ставка зрителя: очко на одного из двоих. Принимается от вызова и ещё несколько минут после начала дуэли.
  // Стоит выше общего маршрута «/:action»: иначе «bet» попал бы в него.
  app.post("/v1/duels/:duel/bet", auth, async (req, res) => {
    const id = req.params.duel;
    if (!isUuid(id)) throw new ApiError(404, "no_duel", "Такой дуэли нет");
    const cup = await loadCup(req.me.cup_id);
    await refreshDuels(cup);
    const found = await db.query(`select ${DUEL_COLUMNS} from duels where id = $1 and cup_id = $2`, [id, cup.id]);
    const duel = found.rows[0];
    if (!duel) throw new ApiError(404, "no_duel", "Такой дуэли нет");
    await inCupOnly(req);
    if (duel.challenger_id === req.me.id || duel.opponent_id === req.me.id) {
      throw new ApiError(403, "bet_own", "На свою дуэль ставить нельзя");
    }
    const pick = req.body?.pick;
    if (pick !== duel.challenger_id && pick !== duel.opponent_id) throw new ApiError(400, "bad_bet", "Ставить можно на одного из двоих");
    if (!betsOpen(duel, await serverNow())) throw new ApiError(409, "bet_closed", "Ставки на эту дуэль уже не принимаются");
    await db.query(
      `insert into duel_bets (duel_id, participant_id, pick_id, stake) values ($1, $2, $3, $4)
       on conflict (duel_id, participant_id) do update set pick_id = excluded.pick_id, created_at = now()`,
      [id, req.me.id, pick, duelRules.bet.stake],
    );
    res.json({ duel: await oneDuel(cup, id, req.me.id) });
  });

  // --- Ответ на вызов: принять (время пошло), отказаться или отозвать свой вызов. Отказ ничего не стоит.
  app.post("/v1/duels/:duel/:action", auth, async (req, res) => {
    const { duel: id, action } = req.params;
    if (!isUuid(id) || !["accept", "decline", "cancel"].includes(action)) throw new ApiError(404, "no_duel", "Такой дуэли нет");
    const cup = await loadCup(req.me.cup_id);
    await refreshDuels(cup);
    const found = await db.query(`select ${DUEL_COLUMNS} from duels where id = $1 and cup_id = $2`, [id, cup.id]);
    const duel = found.rows[0];
    if (!duel) throw new ApiError(404, "no_duel", "Такой дуэли нет");
    if (duel.status !== "pending") throw new ApiError(409, "duel_closed", "На этот вызов уже ответили или он истёк");

    if (action === "cancel") {
      if (duel.challenger_id !== req.me.id) throw new ApiError(403, "not_yours", "Отозвать вызов может только тот, кто его бросил");
      await db.query("update duels set status = 'cancelled' where id = $1 and status = 'pending'", [id]);
    } else {
      if (duel.opponent_id !== req.me.id) throw new ApiError(403, "not_yours", "Ответить может только тот, кого вызвали");
      if (action === "decline") {
        await db.query("update duels set status = 'declined' where id = $1 and status = 'pending'", [id]);
      } else {
        const names = await duelNames(cup.id);
        await checkDuelLimits(cup, req.me.id, duel.challenger_id, names.get(duel.challenger_id) ?? "соперником");
        await db.query(
          `update duels set status = 'active', starts_at = now(), ends_at = now() + make_interval(mins => minutes)
           where id = $1 and status = 'pending'`,
          [id],
        );
      }
    }
    res.json({ duel: await oneDuel(cup, id, req.me.id) });
  });

  /** Очки дуэлей за день: победитель забирает ставку у проигравшего. День дуэли = день её начала. */
  async function duelPoints(cup, people, date) {
    const found = await db.query(
      `select challenger_id, opponent_id, winner_id, stake from duels
       where cup_id = $1 and status = 'finished' and winner_id is not null
         and (starts_at at time zone $2)::date = $3::date`,
      [cup.id, cup.timezone, date],
    );
    const inCup = new Set(people.map((person) => person.id));
    const result = new Map();
    const add = (id, points, won) => {
      const row = result.get(id) ?? { points: 0, wins: 0, losses: 0 };
      row.points += points;
      if (won) row.wins += 1;
      else row.losses += 1;
      result.set(id, row);
    };
    for (const duel of found.rows) {
      if (!inCup.has(duel.challenger_id) || !inCup.has(duel.opponent_id)) continue;
      const loser = duel.winner_id === duel.challenger_id ? duel.opponent_id : duel.challenger_id;
      add(duel.winner_id, duel.stake, true);
      add(loser, -duel.stake, false);
    }
    return result;
  }

  /** Очки ставок зрителей за день: считаются по законченным дуэлям с победителем. День ставки = день начала дуэли. */
  async function betPoints(cup, people, date) {
    const found = await db.query(
      `select b.participant_id, b.pick_id, b.stake, d.winner_id, d.challenger_id, d.opponent_id
       from duel_bets b join duels d on d.id = b.duel_id
       where d.cup_id = $1 and d.status = 'finished' and (d.starts_at at time zone $2)::date = $3::date`,
      [cup.id, cup.timezone, date],
    );
    const inCup = new Set(people.map((person) => person.id));
    return betScores(
      found.rows
        .filter((row) => inCup.has(row.participant_id) && inCup.has(row.challenger_id) && inCup.has(row.opponent_id))
        .map((row) => ({ participantId: row.participant_id, pickId: row.pick_id, winnerId: row.winner_id, stake: row.stake })),
    );
  }

  // --- События дня: короткие задания для всего кубка. Сервер сам выбирает время и вид.
  const eventRules = rules.events;
  const EVENT_KINDS = Object.keys(eventRules.kinds);
  const SPEED_EVENTS = ["best", "hunt"];
  const EVENT_COLUMNS = `id, cup_id, to_char(day, 'YYYY-MM-DD') as day, slot, kind, status,
    extract(epoch from starts_at)::float8 as starts_at, extract(epoch from ends_at)::float8 as ends_at, leader_id, results`;
  const clockMinutes = (text) => {
    const [hours, minutes] = text.split(":").map(Number);
    return hours * 60 + minutes;
  };
  const roundSpeed = (speed) => Math.round(speed * 36) / 36;

  /** Идёт ли день в зачёт: у кубка с датами только его дни, без дат любой день. */
  const isCupDay = (cup, date) => !cup.starts_on || dayInfo(cup, date).dayNumber !== null;

  /** Начало дня кубка, секунды с 1970. */
  async function dayStart(cup, date) {
    const found = await db.query("select extract(epoch from ($1::date::timestamp at time zone $2))::float8 as t", [date, cup.timezone]);
    return found.rows[0].t;
  }

  /** Расписание событий на день: 2–3 случайных момента в светлое окно, не ближе часа друг к другу. */
  async function planEvents(cup, date) {
    const planned = await db.query("select 1 from events where cup_id = $1 and day = $2 and slot is not null limit 1", [cup.id, date]);
    if (planned.rows.length > 0) return;
    const from = clockMinutes(eventRules.windowFrom);
    const longest = Math.max(...EVENT_KINDS.map((kind) => eventRules.kinds[kind].minutes));
    const to = clockMinutes(eventRules.windowTo) - longest;
    const count = eventRules.perDayMin + randomInt(eventRules.perDayMax - eventRules.perDayMin + 1);
    const spaced = (times) => times.every((time, index) => index === 0 || time - times[index - 1] >= eventRules.minGapMinutes);
    let times = [];
    for (let attempt = 0; attempt < 200 && (times.length === 0 || !spaced(times)); attempt += 1) {
      times = Array.from({ length: count }, () => from + randomInt(to - from + 1)).sort((a, b) => a - b);
    }
    if (!spaced(times)) times = Array.from({ length: count }, (_, index) => Math.round(from + ((to - from) * (index + 0.5)) / count));
    for (const [index, minutes] of times.entries()) {
      await db.query(
        `insert into events (cup_id, day, slot, starts_at)
         values ($1, $2::date, $3, ($2::date::timestamp + make_interval(mins => $4)) at time zone $5)
         on conflict do nothing`,
        [cup.id, date, index + 1, minutes, cup.timezone],
      );
    }
  }

  /** Что было у участников до начала события: лучшая скорость дня и уже пройденные трассы. */
  async function eventBaseline(cup, people, event) {
    const start = await dayStart(cup, event.day);
    const earlierDays = await bestTimes(cup, people, addDays(event.day, -1));
    const speed = new Map();
    const visited = new Map();
    for (const person of people) {
      const earlier = await rangeStats(person.id, start, event.starts_at - 0.001, cup);
      speed.set(person.id, earlier.runs > 0 ? earlier.topSpeed : 0);
      const seen = new Set(earlierDays.personal.get(person.id)?.keys() ?? []);
      for (const run of earlier.trailRuns) seen.add(run.number);
      visited.set(person.id, seen);
    }
    return { speed, visited };
  }

  /**
   * Ход события по каждому участнику. value: что показал за время события, goal: что надо превзойти, done: задание выполнено.
   * double: метры перепада, которые пошли в объём дважды. best и hunt: скорость, м/с. explore: номер новой трассы.
   */
  async function eventEntries(cup, everyone, event) {
    // «Быстрее себя» и «Охота на лидера» — про скорость: детей в них нет.
    const people = SPEED_EVENTS.includes(event.kind) ? everyone.filter((person) => !person.kid) : everyone;
    const windows = await Promise.all(people.map((person) => rangeStats(person.id, event.starts_at, event.ends_at, cup)));
    const speedOf = (stats) => (stats.runs > 0 ? roundSpeed(stats.topSpeed) : null);
    if (event.kind === "double") {
      return people.map((person, index) => ({
        id: person.id,
        name: person.name,
        value: windows[index].runs > 0 ? windows[index].vertical : null,
        goal: null,
        done: false,
      }));
    }
    if (event.kind === "hunt") {
      const leaderIndex = people.findIndex((person) => person.id === event.leader_id);
      const leaderSpeed = leaderIndex >= 0 ? speedOf(windows[leaderIndex]) : null;
      return people.map((person, index) => {
        const value = speedOf(windows[index]);
        const leader = person.id === event.leader_id;
        return {
          id: person.id,
          name: person.name,
          value,
          goal: leader ? null : leaderSpeed,
          // Лидер без результата проигрывает всем, кто проехал.
          done: !leader && value !== null && (leaderSpeed === null || value > leaderSpeed),
          leader,
        };
      });
    }
    const before = await eventBaseline(cup, people, event);
    if (event.kind === "best") {
      return people.map((person, index) => {
        const value = speedOf(windows[index]);
        const goal = before.speed.get(person.id) > 0 ? roundSpeed(before.speed.get(person.id)) : null;
        return { id: person.id, name: person.name, value, goal, done: goal !== null && value !== null && value > goal };
      });
    }
    return people.map((person, index) => {
      const fresh = windows[index].trailRuns.find((run) => !before.visited.get(person.id).has(run.number));
      return { id: person.id, name: person.name, value: fresh ? fresh.number : null, goal: null, done: Boolean(fresh) };
    });
  }

  /** Кому и сколько очков. Охота: если лидера никто не обогнал, очки получает он сам. */
  function eventAwards(event, entries) {
    const points = eventRules.kinds[event.kind].points ?? 0;
    if (points === 0) return [];
    const winners = entries.filter((entry) => entry.done);
    if (event.kind === "hunt" && winners.length === 0) {
      const leader = entries.find((entry) => entry.leader && entry.value !== null);
      return leader ? [{ id: leader.id, points }] : [];
    }
    return winners.map((entry) => ({ id: entry.id, points }));
  }

  /**
   * Общий зачёт до даты until включительно.
   * Джокер: один раз за кубок прошедший день без спусков засчитывается как худший из дней, когда человек катался.
   * Майки: лидер зачёта, больше всех корон сейчас, больше всех перепада за кубок (только у единоличного лидера).
   */
  async function standingRows(cup, people, until) {
    const dates = await countedDates(cup, people, until);
    const days = await Promise.all(dates.map((date) => scoredDay(cup, people, date)));
    const rows = people
      .map((person) => {
        const mine = days.map((day) => day.rows.find((row) => row.id === person.id));
        const perDay = mine.map((row) => row?.points ?? 0);
        const ridden = mine.map((row) => (row?.runs ?? 0) > 0);
        let joker = null;
        if (rules.jokersPerWeek > 0) {
          const missed = dates.findIndex((date, index) => date < until && !ridden[index]);
          const worst = Math.min(...perDay.filter((_, index) => ridden[index]));
          if (missed >= 0 && Number.isFinite(worst)) {
            joker = missed;
            perDay[missed] = worst;
          }
        }
        const vertical = mine.reduce((sum, row) => sum + (row?.vertical ?? 0), 0);
        return { id: person.id, name: person.name, kid: person.kid, points: perDay.reduce((sum, value) => sum + value, 0), days: perDay, joker, vertical };
      })
      .sort((a, b) => b.points - a.points || a.name.localeCompare(b.name, "ru"));
    let place = 0;
    rows.forEach((row, index) => {
      if (index === 0 || row.points < rows[index - 1].points) place = index + 1;
      row.place = place;
    });

    const { holders } = await bestTimes(cup, people, until);
    const crownCount = new Map();
    for (const holder of holders.values()) crownCount.set(holder.id, (crownCount.get(holder.id) ?? 0) + 1);
    const soleTop = (value) => {
      const ranked = rows.map((row) => ({ id: row.id, value: value(row) })).sort((a, b) => b.value - a.value);
      if (ranked.length === 0 || ranked[0].value <= 0 || (ranked[1] && ranked[1].value === ranked[0].value)) return null;
      return ranked[0].id;
    };
    const jerseys = {
      leader: soleTop((row) => row.points),
      crowns: soleTop((row) => crownCount.get(row.id) ?? 0),
      volume: soleTop((row) => row.vertical),
    };
    for (const row of rows) row.crowns = crownCount.get(row.id) ?? 0;
    return { dates, rows, jerseys };
  }

  /** Событие начинается: выбирается вид (тот, что возможен и сегодня ещё не был) и идёт время. */
  async function startEvent(cup, people, event, wanted = null) {
    const standing = await standingRows(cup, people, event.day);
    // Охотятся на лучшего из взрослых, даже если зачёт ведёт ребёнок.
    const top = standing.rows.find((row) => !row.kid);
    const leader = top && top.points > 0 ? top.id : null;
    const ridden = await Promise.all(people.filter((person) => !person.kid).map((person) => dayStats(person.id, event.day, cup)));
    const anyRuns = ridden.some((stats) => stats.runs > 0);
    // Охоте нужен лидер, «Быстрее себя» — хотя бы один спуск за сегодня.
    const possible = EVENT_KINDS.filter((kind) => (kind !== "hunt" || leader) && (kind !== "best" || anyRuns));
    let kind = wanted;
    if (wanted) {
      if (!possible.includes(wanted)) throw new ApiError(409, "event_impossible", "Сейчас это событие не запустить: нет лидера или никто ещё не катался");
    } else {
      const used = await db.query("select kind from events where cup_id = $1 and day = $2 and kind is not null", [cup.id, event.day]);
      const usedKinds = new Set(used.rows.map((row) => row.kind));
      const fresh = possible.filter((item) => !usedKinds.has(item));
      const pool = fresh.length > 0 ? fresh : possible;
      kind = pool[randomInt(pool.length)];
    }
    await db.query(
      `update events set kind = $2, status = 'active', starts_at = now(), ends_at = now() + make_interval(mins => $3), leader_id = $4
       where id = $1`,
      [event.id, kind, eventRules.kinds[kind].minutes, kind === "hunt" ? leader : null],
    );
  }

  /** Двигает события кубка: расписание на сегодня, начало (только когда люди катаются), итоги. */
  async function refreshEvents(cup, people) {
    const date = await today(cup);
    if (autoEvents && isCupDay(cup, date)) await planEvents(cup, date);
    const ids = people.map((person) => person.id);

    const due = await db.query(
      `select ${EVENT_COLUMNS}, xmin::text as version from events
       where cup_id = $1 and ((status = 'active' and ends_at < now() - make_interval(secs => $2)) or (status = 'finished' and settled_at is null))`,
      [cup.id, eventRules.settleDelaySeconds],
    );
    const ready = await db.query(
      `select ${EVENT_COLUMNS} from events where cup_id = $1 and status = 'scheduled' and starts_at <= now() order by starts_at`,
      [cup.id],
    );
    if (due.rows.length === 0 && ready.rows.length === 0) return;
    const now = await serverNow();

    for (const event of due.rows) {
      // Кто катался во время события, тот должен успеть прислать трек до его конца; ждём не дольше waitForTracksMinutes.
      const lasts = await db.query(
        `select p.id as participant_id, extract(epoch from max(t.ts))::float8 as last, bool_or(t.ts <= to_timestamp($3)) as inside
         from participants p join track_points t on t.rider_id = p.rider_id
         where p.id = any($1::uuid[]) and t.ts >= to_timestamp($2) group by p.id`,
        [ids, event.starts_at, event.ends_at],
      );
      const complete = lasts.rows.every((row) => !row.inside || row.last >= event.ends_at);
      if (event.status === "active" && !complete && now < event.ends_at + eventRules.waitForTracksMinutes * 60) continue;
      const entries = await eventEntries(cup, people, event);
      await db.query("update events set status = 'finished', results = $2, settled_at = now() where id = $1 and xmin::text = $3", [
        event.id,
        JSON.stringify({ awards: eventAwards(event, entries), entries }),
        event.version,
      ]);
    }

    if (ready.rows.length === 0) return;
    const running = await db.query("select 1 from events where cup_id = $1 and status = 'active' limit 1", [cup.id]);
    let busy = running.rows.length > 0;
    const riders = await db.query(
      `select count(distinct p.id)::int as count
       from participants p join track_points t on t.rider_id = p.rider_id
       where p.id = any($1::uuid[]) and t.ts > now() - make_interval(mins => $2)`,
      [ids, eventRules.riderFreshMinutes],
    );
    const enoughRiders = riders.rows[0].count >= Math.min(eventRules.minRiders, people.length);
    for (const event of ready.rows) {
      const closes = (await dayStart(cup, event.day)) + clockMinutes(eventRules.windowTo) * 60;
      if (now > closes) {
        // Светлое окно кончилось: событие не состоялось.
        await db.query("update events set status = 'skipped' where id = $1", [event.id]);
      } else if (busy || !enoughRiders) {
        // Честно только когда люди на склоне: без катающихся (или пока идёт другое событие) откладываем.
        await db.query("update events set starts_at = now() + make_interval(mins => $2) where id = $1", [event.id, eventRules.postponeMinutes]);
      } else {
        await startEvent(cup, people, event);
        busy = true;
      }
    }
  }

  async function eventJson(cup, people, event, now) {
    const finished = event.status === "finished";
    const entries = finished ? (event.results?.entries ?? []) : await eventEntries(cup, people, event);
    const names = new Map(people.map((person) => [person.id, person.name]));
    return {
      id: event.id,
      kind: event.kind,
      // counting: время вышло, сервер ждёт остаток треков и считает итог.
      status: event.status === "active" && now > event.ends_at ? "counting" : event.status,
      startsAt: event.starts_at,
      endsAt: event.ends_at,
      minutes: eventRules.kinds[event.kind].minutes,
      points: eventRules.kinds[event.kind].points ?? null,
      leader: event.leader_id,
      entries,
      awards: finished ? (event.results?.awards ?? []).map((award) => ({ ...award, name: names.get(award.id) ?? "?" })) : [],
    };
  }

  // --- События сегодня: идущее и законченные. Расписание будущих не раскрывается, только их число.
  app.get("/v1/events", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const people = await loadPeople(cup.id);
    await refreshEvents(cup, people);
    const date = await today(cup);
    const [found, upcoming, now] = await Promise.all([
      db.query(
        `select ${EVENT_COLUMNS} from events where cup_id = $1 and day = $2 and status in ('active', 'finished') order by starts_at desc`,
        [cup.id, date],
      ),
      db.query("select count(*)::int as count from events where cup_id = $1 and day = $2 and status = 'scheduled'", [cup.id, date]),
      serverNow(),
    ]);
    const events = [];
    for (const event of found.rows) events.push(await eventJson(cup, people, event, now));
    res.json({ now, upcoming: upcoming.rows[0].count, events });
  });

  // --- Запустить событие прямо сейчас: для проверки и для настроения. Только админ.
  app.post("/v1/events", auth, async (req, res) => {
    adminOnly(req);
    const cup = await loadCup(req.me.cup_id);
    const people = await loadPeople(cup.id);
    await refreshEvents(cup, people);
    const kind = req.body?.kind ?? null;
    if (kind !== null && !EVENT_KINDS.includes(kind)) throw new ApiError(400, "bad_event", `Вид события: ${EVENT_KINDS.join(", ")}`);
    const running = await db.query("select 1 from events where cup_id = $1 and status = 'active' limit 1", [cup.id]);
    if (running.rows.length > 0) throw new ApiError(409, "event_busy", "Одно событие уже идёт");
    const created = await db.query(
      `insert into events (cup_id, day, starts_at) values ($1, $2::date, now()) returning ${EVENT_COLUMNS}`,
      [cup.id, await today(cup)],
    );
    try {
      await startEvent(cup, people, created.rows[0], kind);
    } catch (error) {
      await db.query("delete from events where id = $1", [created.rows[0].id]);
      throw error;
    }
    const started = await db.query(`select ${EVENT_COLUMNS} from events where id = $1`, [created.rows[0].id]);
    res.status(201).json({ event: await eventJson(cup, people, started.rows[0], await serverNow()) });
  });

  /** Очки событий за день и прибавка к объёму от «двойного счёта». */
  async function eventEffects(cup, people, date) {
    const found = await db.query(
      `select kind, status, results, extract(epoch from starts_at)::float8 as starts_at, extract(epoch from ends_at)::float8 as ends_at
       from events where cup_id = $1 and day = $2 and status in ('active', 'finished')`,
      [cup.id, date],
    );
    const points = new Map();
    const bonus = new Map();
    for (const event of found.rows) {
      if (event.status === "finished") {
        for (const award of event.results?.awards ?? []) points.set(award.id, (points.get(award.id) ?? 0) + award.points);
      }
      if (event.kind !== "double") continue;
      // Двойной счёт: всё, что проехал за время события, идёт в объём дня ещё раз.
      for (const person of people) {
        const extra = await rangeStats(person.id, event.starts_at, event.ends_at, cup);
        const sum = bonus.get(person.id) ?? { vertical: 0, runs: 0, distance: 0 };
        bonus.set(person.id, { vertical: sum.vertical + extra.vertical, runs: sum.runs + extra.runs, distance: sum.distance + extra.distance });
      }
    }
    return { points, bonus };
  }

  // --- Вечерние игры. «Реакция»: несколько раундов «жди зелёного — жми», время меряет каждый телефон сам.
  const reaction = rules.evening.reaction;
  const GAME_COLUMNS = `id, cup_id, to_char(day, 'YYYY-MM-DD') as day, kind, status,
    extract(epoch from created_at)::float8 as created_at, extract(epoch from closes_at)::float8 as closes_at, delays, entries, results,
    questions, answers`;
  const quizRules = rules.evening.quiz;
  const quizPool = JSON.parse(readFileSync(new URL("../config/quiz.json", import.meta.url), "utf8")).questions;
  const shuffle = (items) => {
    const copy = [...items];
    for (let index = copy.length - 1; index > 0; index -= 1) {
      const other = randomInt(index + 1);
      [copy[index], copy[other]] = [copy[other], copy[index]];
    }
    return copy;
  };
  /** Вопрос с перемешанными вариантами: первый в options правильный. */
  const makeQuestion = (text, options) => {
    const unique = [...new Set(options.map(String))].slice(0, 4);
    const order = shuffle(unique.map((option, index) => ({ option, index })));
    return { text, options: order.map((item) => item.option), correct: order.findIndex((item) => item.index === 0) };
  };

  /** Вопросы про сегодняшний день: кто быстрее, сколько спусков, чьи короны. Только если данных хватает. */
  async function dayQuestions(cup, people, date) {
    const day = await scoredDay(cup, people, date);
    const riders = day.rows.filter((row) => row.runs > 0);
    const names = people.map((person) => person.name);
    // О скорости и коронах — только взрослые: детей нет и среди вариантов ответа.
    const grownNames = people.filter((person) => !person.kid).map((person) => person.name);
    const others = (right, from = names) => shuffle(from.filter((name) => name !== right)).slice(0, 3);
    const questions = [];
    if (riders.length >= 2 && names.length >= 2) {
      const grownRiders = riders.filter((row) => !row.kid);
      if (grownRiders.length >= 2) {
        const fastest = grownRiders.reduce((a, b) => (b.topSpeed > a.topSpeed ? b : a));
        questions.push(makeQuestion("Кто сегодня был быстрее всех?", [fastest.name, ...others(fastest.name, grownNames)]));
        const kmh = Math.round(fastest.topSpeed * 3.6);
        questions.push(makeQuestion(`Какую максимальную скорость сегодня показал ${fastest.name}?`, [kmh, kmh - 9, kmh + 8, kmh + 17].map((value) => `${value} км/ч`)));
      }
      const most = riders.reduce((a, b) => (b.runs > a.runs ? b : a));
      if (riders.filter((row) => row.runs === most.runs).length === 1) {
        questions.push(makeQuestion("Кто сделал больше всех спусков сегодня?", [most.name, ...others(most.name)]));
      }
      const climber = riders[randomInt(riders.length)];
      const vertical = Math.max(10, Math.round(climber.vertical / 10) * 10);
      questions.push(makeQuestion(`Сколько метров перепада сегодня у ${climber.name}?`, [vertical, Math.round(vertical * 0.6 / 10) * 10, Math.round(vertical * 1.4 / 10) * 10, Math.round(vertical * 1.9 / 10) * 10].map((value) => `${value} м`)));
    }
    const before = await bestTimes(cup, people, addDays(date, -1));
    const after = await bestTimes(cup, people, date);
    const personName = new Map(people.map((person) => [person.id, person.name]));
    for (const trail of shuffle(trails)) {
      const now = after.holders.get(trail.number);
      if (!now || now.id === before.holders.get(trail.number)?.id || grownNames.length < 2) continue;
      const holder = personName.get(now.id);
      questions.push(makeQuestion(`Кто сегодня забрал корону трассы ${trailLabel(trail.number)} ${trail.name}?`, [holder, ...others(holder, grownNames)]));
      break;
    }
    return shuffle(questions.filter((question) => question.options.length >= 2)).slice(0, quizRules.dayQuestions);
  }

  /** Что сейчас идёт в викторине: вступление, вопрос (index) или показ ответа. Всё по часам сервера. */
  function quizPhase(game, now) {
    const count = game.questions.length;
    const round = quizRules.questionSeconds + quizRules.revealSeconds;
    const elapsed = now - game.created_at - quizRules.introSeconds;
    if (elapsed < 0) return { phase: "intro", index: -1, left: -elapsed };
    const index = Math.floor(elapsed / round);
    if (index >= count) return { phase: "finished", index: count, left: 0 };
    const within = elapsed - index * round;
    if (within < quizRules.questionSeconds) return { phase: "question", index, left: quizRules.questionSeconds - within, within };
    return { phase: "reveal", index, left: round - within };
  }

  /** Очки викторины по ответам: сумма за все вопросы. */
  function quizTotals(game, names) {
    return Object.entries(game.answers ?? {}).map(([id, given]) => ({
      id,
      name: names.get(id) ?? "?",
      score: Object.values(given).reduce((sum, answer) => sum + (answer.points ?? 0), 0),
    }));
  }

  /** Состояние викторины для телефонов и телевизора. me = null для телевизора. */
  function quizState(game, names, now, me) {
    const step = quizPhase(game, now);
    const question = game.questions[step.index];
    const state = { phase: step.phase, index: step.index, count: game.questions.length, left: Math.max(0, Math.round(step.left)) };
    if (question && (step.phase === "question" || step.phase === "reveal")) {
      state.question = { text: question.text, options: question.options };
      const given = Object.entries(game.answers ?? {}).map(([id, answers]) => ({ id, answer: answers[String(step.index)] })).filter((item) => item.answer);
      state.answered = given.length;
      if (step.phase === "reveal") {
        state.correct = question.correct;
        state.counts = question.options.map((_, index) => given.filter((item) => item.answer.choice === index).length);
      }
      if (me) state.mine = game.answers?.[me]?.[String(step.index)] ?? null;
    }
    state.scores = quizTotals(game, names).sort((a, b) => b.score - a.score);
    return state;
  }

  /** Места и очки 6/4/2/1. «Реакция»: меньше среднее лучше; викторина: больше очков лучше. Кто не сыграл, без места. */
  function gameResults(game, names) {
    const isQuiz = game.kind === "quiz";
    const rows = isQuiz
      ? quizTotals(game, names).map((row) => ({ ...row, times: [] }))
      : Object.entries(game.entries ?? {}).map(([id, entry]) => ({ id, name: names.get(id) ?? "?", score: entry.score, times: entry.times }));
    const better = (a, b) => (isQuiz ? b.score - a.score : a.score - b.score);
    rows.sort(better);
    let place = 0;
    rows.forEach((row, index) => {
      if (index === 0 || better(rows[index - 1], row) !== 0) place = index + 1;
      row.place = place;
      row.points = rules.evening.gamePoints[place - 1] ?? 0;
    });
    return rows;
  }

  async function refreshGames(cup, people) {
    await bluff.refresh(cup.id); // «Блеф» живёт отдельно: bluff-api.js
    await missions.refresh(cup.id); // «Тайные задания» — тоже: missions-api.js
    const open = await db.query(`select ${GAME_COLUMNS} from games where cup_id = $1 and status = 'open' and kind not in ('bluff', 'missions')`, [cup.id]);
    const names = new Map(people.map((person) => [person.id, person.name]));
    for (const game of open.rows) {
      const played = Object.keys(game.entries ?? {}).filter((id) => names.has(id)).length;
      const now = await serverNow();
      const due = game.kind === "quiz" ? quizPhase(game, now).phase === "finished" : now >= game.closes_at;
      // Викторина идёт до последнего вопроса, «Реакция» — пока не сыграют все или не выйдет время.
      if (!due && (game.kind === "quiz" || played < people.length)) continue;
      await db.query("update games set status = 'finished', results = $2 where id = $1 and status = 'open'", [
        game.id,
        JSON.stringify(gameResults(game, names)),
      ]);
    }
  }

  function gameJson(game, names, me, now = Date.now() / 1000) {
    if (game.kind === "quiz") {
      return {
        id: game.id,
        kind: game.kind,
        status: game.status,
        day: game.day,
        closesAt: game.closes_at,
        delays: [],
        falseStartMs: 0,
        played: [],
        mine: null,
        results: game.status === "finished" ? game.results : gameResults(game, names),
        quiz: quizState(game, names, now, me),
      };
    }
    return {
      id: game.id,
      kind: game.kind,
      status: game.status,
      day: game.day,
      closesAt: game.closes_at,
      delays: game.delays,
      falseStartMs: reaction.falseStartMs,
      played: Object.keys(game.entries ?? {}).map((id) => names.get(id) ?? "?"),
      mine: game.entries?.[me] ?? null,
      results: game.status === "finished" ? game.results : gameResults(game, names),
    };
  }

  // --- Игры: идущая (если есть) и последние законченные. «Блеф» и «Тайные задания» отдельными полями: прежние сборки приняли бы их за «Реакцию».
  app.get("/v1/games", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const people = await loadPeople(cup.id);
    await refreshGames(cup, people);
    const names = new Map(people.map((person) => [person.id, person.name]));
    const found = await db.query(`select ${GAME_COLUMNS} from games where cup_id = $1 and kind not in ('bluff', 'missions') order by created_at desc limit 10`, [cup.id]);
    const now = await serverNow();
    res.json({ now, tv: `/tv/${cup.invite_code}`, games: found.rows.map((game) => gameJson(game, names, req.me.id, now)), bluff: await bluff.summary(cup, req.me.id), missions: await missions.summary(cup, req.me.id) });
  });

  // --- Начать игру (админ): «Реакцию» или викторину ({kind: "quiz"}). Очки идут в сегодняшний день.
  app.post("/v1/games", auth, async (req, res) => {
    adminOnly(req);
    const cup = await loadCup(req.me.cup_id);
    const people = await loadPeople(cup.id);
    await refreshGames(cup, people);
    const running = await db.query("select 1 from games where cup_id = $1 and status = 'open'", [cup.id]);
    if (running.rows.length > 0) throw new ApiError(409, "game_busy", "Одна игра уже идёт");
    if (req.body?.kind === "quiz") {
      const date = await today(cup);
      const general = shuffle(quizPool).slice(0, quizRules.generalQuestions).map((item) => makeQuestion(item.text, item.options));
      const questions = shuffle([...general, ...(await dayQuestions(cup, people, date))]);
      const seconds = quizRules.introSeconds + questions.length * (quizRules.questionSeconds + quizRules.revealSeconds);
      const created = await db.query(
        `insert into games (cup_id, day, kind, closes_at, delays, questions)
         values ($1, $2::date, 'quiz', now() + make_interval(secs => $3), '[]', $4) returning ${GAME_COLUMNS}`,
        [cup.id, date, seconds, JSON.stringify(questions)],
      );
      const names = new Map(people.map((person) => [person.id, person.name]));
      res.status(201).json({ game: gameJson(created.rows[0], names, req.me.id, await serverNow()) });
      return;
    }
    const delays = Array.from({ length: reaction.rounds }, () => reaction.minDelayMs + randomInt(reaction.maxDelayMs - reaction.minDelayMs + 1));
    const created = await db.query(
      `insert into games (cup_id, day, kind, closes_at, delays)
       values ($1, $2::date, 'reaction', now() + make_interval(mins => $3), $4) returning ${GAME_COLUMNS}`,
      [cup.id, await today(cup), reaction.openMinutes, JSON.stringify(delays)],
    );
    const names = new Map(people.map((person) => [person.id, person.name]));
    res.status(201).json({ game: gameJson(created.rows[0], names, req.me.id) });
  });

  // --- Мой результат: время каждого раунда в мс, null за фальстарт. Играть можно один раз.
  app.post("/v1/games/:game/result", auth, async (req, res) => {
    const id = req.params.game;
    if (!isUuid(id)) throw new ApiError(404, "no_game", "Такой игры нет");
    const cup = await loadCup(req.me.cup_id);
    const times = req.body?.times;
    if (!Array.isArray(times) || times.length !== reaction.rounds || !times.every((time) => time === null || (Number.isFinite(time) && time >= 50 && time <= 5000))) {
      throw new ApiError(400, "bad_result", `Нужно ${reaction.rounds} времени в мс (null за фальстарт)`);
    }
    await inCupOnly(req);
    const score = Math.round(times.reduce((sum, time) => sum + (time ?? reaction.falseStartMs), 0) / times.length);
    const updated = await db.query(
      `update games set entries = entries || jsonb_build_object($3::text, $4::jsonb)
       where id = $1 and cup_id = $2 and status = 'open' and closes_at > now() and not (entries ? $3::text)
       returning id`,
      [id, cup.id, req.me.id, JSON.stringify({ times, score })],
    );
    if (updated.rows.length === 0) throw new ApiError(409, "game_closed", "Игра закончилась или вы уже сыграли");
    const people = await loadPeople(cup.id);
    await refreshGames(cup, people);
    const names = new Map(people.map((person) => [person.id, person.name]));
    const game = await db.query(`select ${GAME_COLUMNS} from games where id = $1`, [id]);
    res.json({ game: gameJson(game.rows[0], names, req.me.id) });
  });

  // --- Ответ на вопрос викторины: {question, choice}. Быстрый правильный ответ стоит до 1000 очков.
  app.post("/v1/games/:game/answer", auth, async (req, res) => {
    const id = req.params.game;
    if (!isUuid(id)) throw new ApiError(404, "no_game", "Такой игры нет");
    const cup = await loadCup(req.me.cup_id);
    const found = await db.query(`select ${GAME_COLUMNS} from games where id = $1 and cup_id = $2 and kind = 'quiz'`, [id, cup.id]);
    const game = found.rows[0];
    if (!game) throw new ApiError(404, "no_game", "Такой игры нет");
    await inCupOnly(req);
    const { question, choice } = req.body ?? {};
    const step = quizPhase(game, await serverNow());
    if (step.phase !== "question" || step.index !== question) throw new ApiError(409, "quiz_closed", "Время на этот вопрос вышло");
    if (!Number.isInteger(choice) || choice < 0 || choice >= game.questions[question].options.length) throw new ApiError(400, "bad_answer", "Нет такого варианта");
    const ms = Math.round(step.within * 1000);
    const right = choice === game.questions[question].correct;
    const points = right ? Math.round(500 + 500 * (1 - step.within / quizRules.questionSeconds)) : 0;
    const updated = await db.query(
      `update games set answers = jsonb_set(answers, array[$2::text], coalesce(answers -> $2::text, '{}') || jsonb_build_object($3::text, $4::jsonb))
       where id = $1 and status = 'open' and not coalesce(answers -> $2::text ? $3::text, false) returning id`,
      [id, req.me.id, String(question), JSON.stringify({ choice, ms, points })],
    );
    if (updated.rows.length === 0) throw new ApiError(409, "quiz_answered", "Ответ на этот вопрос уже принят");
    res.json({ ok: true });
  });

  // --- Экран для телевизора: страница по коду кубка, без входа. Показывает ту игру, которую собрали последней.
  app.get("/tv/:code", (req, res) => {
    res.type("html").send(TV_PAGE);
  });

  app.get("/tv/:code/state", async (req, res) => {
    const cup = await findCupByCode(req.params.code).catch(() => null);
    if (!cup) throw new ApiError(404, "no_cup", "Нет кубка с таким кодом");
    const people = await loadPeople(cup.id);
    await refreshGames(cup, people);
    const names = new Map(people.map((person) => [person.id, person.name]));
    const games = await db.query(`select ${GAME_COLUMNS} from games where cup_id = $1 and kind = 'quiz' order by created_at desc limit 1`, [cup.id]);
    const now = await serverNow();
    const game = games.rows[0];
    const secret = await missions.forTv(cup, game?.created_at ?? 0);
    const lies = await bluff.forTv(cup, Math.max(game?.created_at ?? 0, secret?.at ?? 0));
    res.json({
      cup: cup.name,
      people: people.map((person) => person.name),
      quiz: game ? { status: game.status, ...quizState(game, names, now, null), results: game.status === "finished" ? game.results : null } : null,
      bluff: lies,
      missions: lies ? null : secret?.game ?? null,
    });
  });

  // --- «Тайные задания»: /v1/missions… Подключаются раньше «Блефа»: адреса гостей /play/<код игры>… у них общие.
  const missions = mountMissions(app, {
    db,
    rules,
    ApiError,
    auth,
    inCupOnly,
    inTransaction,
    loadCup,
    loadPeople,
    today,
    isCupDay,
    refreshGames,
    limit,
    cleanName,
    isUuid,
    bearer,
  });
  app.locals.missions = missions;

  // --- «Блеф»: /v1/bluff… для приложения, /play/<код игры>… для гостей.
  const bluff = mountBluff(app, {
    db,
    rules,
    ApiError,
    auth,
    inCupOnly,
    inTransaction,
    loadCup,
    loadPeople,
    today,
    dayStats,
    dayPoints,
    refreshGames,
    resorts,
    limit,
    cleanName,
    isUuid,
    bearer,
  });
  app.locals.bluff = bluff;

  /** Очки вечерних игр за день. */
  async function gamePoints(cup, date) {
    const found = await db.query("select results from games where cup_id = $1 and day = $2 and status = 'finished'", [cup.id, date]);
    const points = new Map();
    for (const game of found.rows) {
      for (const row of game.results ?? []) points.set(row.id, (points.get(row.id) ?? 0) + row.points);
    }
    return points;
  }

  // Вечером повтор и итоги дня открывают все разом, а ответ у всех один: одновременные запросы ждут один расчёт.
  const forEveryone = (name, build) => async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const date = cleanDate(req.query.date) ?? (await today(cup));
    res.json(await shared(`${name}|${cup.id}|${date}`, () => build(cup, date)));
  };

  // --- Повтор дня: треки всех участников, по точке раз в 5 секунд (для анимации на 3D-модели).
  app.get("/v1/replay", auth, forEveryone("replay", async (cup, date) => {
    const people = await loadPeople(cup.id);
    const range = `ts >= ($2::date::timestamp at time zone $3) and ts < (($2::date + 1)::timestamp at time zone $3)`;
    const tracks = [];
    for (const person of people) {
      // Первая точка каждого 5-секундного окна.
      const found = await db.query(
        `select distinct on (floor(extract(epoch from ts) / 5)) extract(epoch from ts)::float8 as t, lat, lon
         from track_points where ${TRACK_OF} and ${range}
         order by floor(extract(epoch from ts) / 5), ts`,
        [person.id, date, cup.timezone],
      );
      const points = (cup.geofence ? found.rows.filter((point) => onTerritory(point)) : found.rows).map(
        (point) => [Math.round(point.t), Math.round(point.lat * 1e6) / 1e6, Math.round(point.lon * 1e6) / 1e6],
      );
      if (points.length > 0) tracks.push({ id: person.id, name: person.name, points });
    }
    return { date, tracks };
  }));

  // --- Итоги дня для вечерней церемонии.
  app.get("/v1/ceremony", auth, forEveryone("ceremony", async (cup, date) => {
    const people = await loadPeople(cup.id);
    await refreshDuels(cup);
    await refreshEvents(cup, people);
    await refreshGames(cup, people);
    const day = await scoredDay(cup, people, date);
    const names = new Map(people.map((person) => [person.id, person.name]));
    const riders = day.rows.filter((row) => row.runs > 0);
    const best = (value, among = riders) => {
      if (among.length === 0) return null;
      const top = among.reduce((winner, row) => (value(row) > value(winner) ? row : winner));
      return { id: top.id, name: top.name, value: value(top) };
    };

    // Короны, сменившие хозяина за этот день.
    const before = await bestTimes(cup, people, addDays(date, -1));
    const after = await bestTimes(cup, people, date);
    const crowns = [];
    for (const trail of trails) {
      const now = after.holders.get(trail.number);
      const was = before.holders.get(trail.number);
      if (!now || now.id === was?.id) continue;
      crowns.push({ number: trail.number, name: trail.name, holder: names.get(now.id) ?? "?", seconds: now.seconds, from: was ? names.get(was.id) ?? "?" : null });
    }

    const duels = await db.query(
      `select ${DUEL_COLUMNS} from duels where cup_id = $1 and status = 'finished' and (starts_at at time zone $2)::date = $3::date order by starts_at`,
      [cup.id, cup.timezone, date],
    );
    const events = await db.query(
      `select ${EVENT_COLUMNS} from events where cup_id = $1 and day = $2 and status = 'finished' order by starts_at`,
      [cup.id, date],
    );
    const games = await db.query(`select results from games where cup_id = $1 and day = $2 and status = 'finished' order by created_at`, [cup.id, date]);
    const standing = await standingRows(cup, people, date);

    // Антипризы: шуточные награды по трекам дня, очков не дают. Точки берём раз в 5 секунд, как для повтора дня.
    const range = `ts >= ($2::date::timestamp at time zone $3) and ts < (($2::date + 1)::timestamp at time zone $3)`;
    const antiRiders = [];
    for (const row of riders) {
      const stats = await dayStats(row.id, date, cup);
      const found = await db.query(
        `select distinct on (floor(extract(epoch from ts) / 5)) extract(epoch from ts)::float8 as t, lat, lon,
                coalesce(speed_mps, -1)::float8 as speed
         from track_points where ${TRACK_OF} and ${range}
         order by floor(extract(epoch from ts) / 5), ts`,
        [row.id, date, cup.timezone],
      );
      antiRiders.push({
        id: row.id,
        name: row.name,
        kid: row.kid,
        firstLift: stats.spans.firstLift,
        firstRun: stats.spans.firstRun,
        lastRun: stats.spans.lastRun,
        topSpeed: row.topSpeed,
        trails: new Set(stats.trailRuns.map((run) => run.number)).size,
        points: cup.geofence ? found.rows.filter((point) => onTerritory(point)) : found.rows,
      });
    }

    return {
      date,
      dayNumber: day.dayNumber,
      antiprizes: antiprizes(antiRiders, rules.evening.antiprizes, trackRules.movingSpeed),
      trains: day.trains,
      rows: day.rows.map((row) => ({ id: row.id, name: row.name, points: row.points, runs: row.runs })),
      fastest: best((row) => row.topSpeed, riders.filter((row) => !row.kid)),
      vertical: best((row) => row.vertical),
      runs: best((row) => row.runs),
      crowns,
      duels: duels.rows.map((duel) => ({
        kind: duel.kind,
        trail: duel.trail,
        challenger: names.get(duel.challenger_id) ?? "?",
        opponent: names.get(duel.opponent_id) ?? "?",
        winner: duel.winner_id ? names.get(duel.winner_id) ?? "?" : null,
        stake: duel.stake,
      })),
      events: events.rows.map((event) => ({ kind: event.kind, awards: (event.results?.awards ?? []).map((award) => ({ name: names.get(award.id) ?? "?", points: award.points })) })),
      games: games.rows.map((game) => (game.results ?? []).map((row) => ({ name: row.name, place: row.place, points: row.points, score: row.score }))),
      pairs: day.pairs,
      standings: standing.rows.slice(0, 3).map((row) => ({ name: row.name, points: row.points, place: row.place })),
      jerseys: Object.fromEntries(Object.entries(standing.jerseys).map(([key, id]) => [key, id ? names.get(id) ?? "?" : null])),
    };
  }));

  /**
   * Пары парного дня: случайные, но одни и те же весь день (порядок задаёт хеш кубка и даты).
   * При нечётном числе последний идёт один.
   */
  function dayPairs(cup, people, date) {
    const order = [...people].sort((a, b) => {
      const key = (person) => createHash("sha256").update(`${cup.id}|${date}|${person.id}`).digest("hex");
      return key(a).localeCompare(key(b));
    });
    const pairs = [];
    for (let index = 0; index < order.length; index += 2) pairs.push(order.slice(index, index + 2).map((person) => person.id));
    return pairs;
  }

  async function scoredDay(cup, people, date) {
    const { dayNumber, multiplier } = dayInfo(cup, date);
    const stats = await Promise.all(people.map((person) => dayStats(person.id, date, cup)));
    const rows = people.map((person, index) => {
      const { trailRuns: _runs, spans: _spans, ...numbers } = stats[index];
      // Скорость ребёнка другим не видна и в местах не участвует.
      return { id: person.id, name: person.name, kid: person.kid, ...numbers, ...(person.kid ? { topSpeed: 0 } : {}) };
    });

    // Короны: кто держит лучшее время на трассе к концу этого дня.
    const { holders } = await bestTimes(cup, people, date);
    const crowns = new Map();
    for (const holder of holders.values()) crowns.set(holder.id, (crowns.get(holder.id) ?? 0) + 1);

    // Автогонки: двое стартовали на одной трассе почти одновременно, побеждает меньшее время. Дети в них не участвуют.
    const wins = new Map();
    const startsOf = (list) => list.flatMap((person) => stats[people.indexOf(person)].trailRuns.map((run) => ({ ...run, id: person.id })));
    const races = startsOf(people.filter((person) => !person.kid));
    for (let a = 0; a < races.length; a += 1) {
      for (let b = a + 1; b < races.length; b += 1) {
        const one = races[a];
        const two = races[b];
        if (one.id === two.id || one.number !== two.number) continue;
        if (Math.abs(one.start - two.start) > rules.crowns.autoRaceStartWindowSeconds || one.seconds === two.seconds) continue;
        const winner = one.seconds < two.seconds ? one.id : two.id;
        wins.set(winner, (wins.get(winner) ?? 0) + 1);
      }
    }

    // Паровозы: трое и больше стартовали на одной трассе почти одновременно — очки каждому в составе.
    // Один и тот же спуск может быть и автогонкой, и паровозом.
    const trains = findTrains(startsOf(people), rules.train);
    const trainTotals = trainScores(trains, rules.train);

    // Дуэли: ставка переходит от проигравшего к победителю и на последнем дне не удваивается.
    const duels = await duelPoints(cup, people, date);
    // Ставки зрителей на дуэли дня: угадал победителя — плюс очко, не угадал — минус.
    const bets = await betPoints(cup, people, date);

    // События: очки за задания и «двойной счёт» в объёме. Места считаются с прибавкой, цифры в строке остаются настоящими.
    const effects = await eventEffects(cup, people, date);
    const evening = await gamePoints(cup, date);
    const boosted = rows.map((row) => {
      const extra = effects.bonus.get(row.id);
      return extra ? { ...row, vertical: row.vertical + extra.vertical, runs: row.runs + extra.runs, distance: row.distance + extra.distance } : row;
    });
    const raw = new Map(rows.map((row) => [row.id, row]));

    const scored = scoreDay(boosted, rules, multiplier).map((row) => {
      const { vertical, runs, distance } = raw.get(row.id);
      const eventPoints = (effects.points.get(row.id) ?? 0) * multiplier;
      const gamesPoints = (evening.get(row.id) ?? 0) * multiplier;
      row = {
        ...row,
        vertical,
        runs,
        distance,
        bonusVertical: effects.bonus.get(row.id)?.vertical ?? 0,
        eventPoints,
        gamePoints: gamesPoints,
        points: row.points + eventPoints + gamesPoints,
      };
      const crownCount = crowns.get(row.id) ?? 0;
      const raceWins = wins.get(row.id) ?? 0;
      const crownPoints = crownCount * rules.crowns.pointsPerCrownAtDayEnd * multiplier;
      const racePoints = raceWins * rules.crowns.autoRaceWinPoints * multiplier;
      const duel = duels.get(row.id) ?? { points: 0, wins: 0, losses: 0 };
      // Паровозы и ставки в последний день не удваиваются, как и ставки дуэлей.
      const train = trainTotals.get(row.id) ?? { points: 0, count: 0 };
      const bet = bets.get(row.id) ?? { points: 0, won: 0, lost: 0 };
      return {
        ...row,
        crowns: crownCount,
        crownPoints,
        raceWins,
        racePoints,
        trains: train.count,
        trainPoints: train.points,
        duelWins: duel.wins,
        duelLosses: duel.losses,
        duelPoints: duel.points,
        betsWon: bet.won,
        betsLost: bet.lost,
        betPoints: bet.points,
        points: row.points + crownPoints + racePoints + train.points + duel.points + bet.points,
      };
    });
    // Парный день: очки пары = сумма очков дня обоих (одиночка считается за двоих).
    // Лучшие пары получают бонус каждому участнику.
    let pairs = null;
    if (dayNumber !== null && rules.pairs?.days.includes(dayNumber) && people.length >= 2) {
      const byId = new Map(scored.map((row) => [row.id, row]));
      pairs = dayPairs(cup, people, date).map((ids) => {
        const sum = ids.reduce((total, id) => total + (byId.get(id)?.points ?? 0), 0);
        return { ids, names: ids.map((id) => byId.get(id)?.name ?? "?"), score: ids.length === 1 ? sum * rules.pairs.soloFactor : sum };
      });
      pairs.sort((a, b) => b.score - a.score);
      let place = 0;
      pairs.forEach((pair, index) => {
        if (index === 0 || pair.score < pairs[index - 1].score) place = index + 1;
        pair.place = place;
        pair.bonus = pair.score > 0 ? (rules.pairs.points[place - 1] ?? 0) * multiplier : 0;
      });
      for (const pair of pairs) {
        for (const id of pair.ids) {
          const row = byId.get(id);
          if (!row) continue;
          row.partner = pair.ids.length === 2 ? (pair.names[pair.ids[0] === id ? 1 : 0] ?? null) : null;
          row.pairPoints = pair.bonus;
          row.points += pair.bonus;
        }
      }
    }

    sortDay(scored);
    const personNames = new Map(people.map((person) => [person.id, person.name]));
    const trainList = trains.map((train) => ({
      number: train.number,
      name: trailNames.get(train.number) ?? "",
      start: train.start,
      riders: train.ids.map((id) => personNames.get(id) ?? "?"),
      points: train.points,
    }));
    return { date, dayNumber, multiplier, pairs, trains: trainList, rows: scored };
  }

  // --- Рейтинг дня.
  app.get("/v1/day", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const date = cleanDate(req.query.date) ?? (await today(cup));
    const people = await loadPeople(cup.id);
    await refreshDuels(cup);
    await refreshEvents(cup, people);
    // День прошедшего кубка с сохранённым итогом отдаётся как сохранён и больше не пересчитывается.
    const saved = (await groups.resultsOf(cup))?.dayTables.find((table) => table.date === date);
    const day = saved ?? (await scoredDay(cup, people, date));
    // Мои пройденные трассы за день: «Мой день» подписывает ими спуски.
    const mine = await dayStats(req.me.id, date, cup);
    const names = new Map(trails.map((trail) => [trail.number, trail.name]));
    // Кто сегодня катается вне кубка (например, в Åre): видно его день, но очков недели он не получает.
    const elsewhere = [];
    if (cup.geofence) {
      for (const person of people) {
        const season = await seasonDayStats(person.id, date, cup);
        for (const place of season.places) {
          if (place.resort.startsWith("idre-") || place.resort === "other") continue;
          elsewhere.push({ id: person.id, name: person.name, resort: resortInfo.get(place.resort)?.name ?? place.resort, vertical: place.vertical, runs: place.runs, topSpeed: person.kid ? 0 : place.topSpeed });
        }
      }
    }
    res.json({ ...day, elsewhere, myTrails: mine.trailRuns.map((run) => ({ ...run, name: names.get(run.number) ?? "" })) });
  });

  // --- Общий зачёт: сумма очков по дням кубка. Пока даты не заданы, в зачёт идут все дни с треками.
  app.get("/v1/standings", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const people = await loadPeople(cup.id);
    const now = await today(cup);
    await refreshDuels(cup);
    await refreshEvents(cup, people);
    // Итог прошедшего кубка сохранён и больше не пересчитывается. Поля строки — прежние: то, что итог хранит
    // сверх них (спуски, путь, скорость), отдаёт запрос прошедшего кубка в groups.js.
    const saved = await groups.resultsOf(cup);
    if (saved) {
      const rows = saved.rows.map(({ ridden: _ridden, runs: _runs, distance: _distance, topSpeed: _topSpeed, ...row }) => row);
      res.json({ today: now, dates: saved.dates, rows, jerseys: saved.jerseys });
      return;
    }
    const { dates, rows, jerseys } = await standingRows(cup, people, now);
    res.json({ today: now, dates, rows, jerseys });
  });

  // --- Короны: лучшее время на каждой зачётной трассе, король и мой результат.
  app.get("/v1/crowns", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    const people = await loadPeople(cup.id);
    const saved = await groups.resultsOf(cup);
    if (saved) {
      // Короны прошедшего кубка — как сохранены.
      const kings = new Map(saved.crowns.map((crown) => [crown.number, crown.holder]));
      const mine = saved.personal[req.me.id] ?? {};
      res.json({ trails: trails.map((trail) => ({ number: trail.number, name: trail.name, holder: kings.get(trail.number) ?? null, mine: mine[trail.number] ?? null })) });
      return;
    }
    const { holders, personal } = await bestTimes(cup, people, await today(cup));
    const names = new Map(people.map((person) => [person.id, person.name]));
    // Своё лучшее время ребёнку не показываем.
    const mine = (req.me.kid ? null : personal.get(req.me.id)) ?? new Map();
    res.json({
      trails: trails.map((trail) => {
        const holder = holders.get(trail.number);
        return {
          number: trail.number,
          name: trail.name,
          holder: holder ? { id: holder.id, name: names.get(holder.id), seconds: holder.seconds } : null,
          mine: mine.get(trail.number) ?? null,
        };
      }),
    });
  });

  // --- Сезон: даты, дни на склоне, таблица, короны на всех курортах.
  function seasonRange(cup, now) {
    const year = Number(now.slice(0, 4));
    const [fromMonth] = rules.season.from.split("-").map(Number);
    // Сезон, в котором сейчас: если месяц раньше начала сезона, сезон начался в прошлом году.
    const startYear = Number(now.slice(5, 7)) >= fromMonth ? year : year - 1;
    const from = cup.season_from ?? `${startYear}-${rules.season.from}`;
    const to = cup.season_to ?? `${rules.season.to < rules.season.from ? startYear + 1 : startYear}-${rules.season.to}`;
    return { from, to };
  }

  const seasonDayStats = (participantId, date, cup) =>
    oneDay("season", participantId, date, cup, (rows) => seasonDay(rows, resorts, trackRules, !cup.geofence));

  const resortInfo = new Map(resorts.map((resort) => [resort.id, resort]));
  const trailInfo = new Map(resorts.flatMap((resort) => resort.info.map((trail) => [trail.id, { ...trail, resort: resort.id }])));

  /**
   * Зачёт сезона группы: все её участники, в составе они кубка или нет. cup — текущий кубок группы:
   * от него берутся часы, территория и (через группу) свои даты сезона. meId — чьё «моё время» у корон.
   */
  async function seasonView(cup, meId) {
    const people = await loadMembers(cup.group_id);
    const now = await today(cup);
    const { from, to } = seasonRange(cup, now);
    const until = to < now ? to : now;
    const found = await trackDates(people.map((person) => person.id), cup.timezone, from, until);
    const days = new Map();
    for (const row of found) {
      const day = await seasonDayStats(row.participant_id, row.date, cup);
      if (!days.has(row.participant_id)) days.set(row.participant_id, []);
      days.get(row.participant_id).push({ date: row.date, day });
    }
    const { rows, crowns, personal } = seasonTable(people, days, rules.season);
    const names = new Map(people.map((person) => [person.id, person.name]));
    const resortName = (id) => (id === "other" ? "Другое место" : resortInfo.get(id)?.name ?? id);
    const mine = personal.get(meId) ?? new Map();
    const crownList = [...crowns.entries()].map(([trail, holder]) => {
      const info = trailInfo.get(trail);
      return {
        trail,
        label: info?.label ?? null,
        name: info?.name ?? null,
        resort: resortName(info?.resort),
        holder: { id: holder.id, name: names.get(holder.id), seconds: holder.seconds },
        mine: mine.get(trail) ?? null,
      };
    });
    crownList.sort((a, b) => a.resort.localeCompare(b.resort, "sv") || (a.name ?? "").localeCompare(b.name ?? "", "sv"));
    return {
      from,
      to,
      today: now,
      rules: rules.season,
      rows: rows.map((row) => ({
        ...row,
        resorts: row.resorts.map(resortName),
        history: row.history.slice(0, 30).map((day) => ({ ...day, resorts: day.resorts.map(resortName) })),
      })),
      crowns: crownList,
    };
  }

  app.get("/v1/season", auth, async (req, res) => {
    res.json(await seasonView(await loadCup(req.me.cup_id), req.me.id));
  });

  /**
   * Итог кубка для сохранения (group-store.js, saveResults): таблица, майки, короны и рейтинг каждого дня —
   * те же расчёты, что отдают /v1/standings, /v1/crowns и /v1/day на следующий день после кубка.
   */
  groups.setFinalizer(async (cup) => {
    const people = await loadPeople(cup.id);
    await refreshDuels(cup);
    await refreshEvents(cup, people);
    await refreshGames(cup, people);
    // День после последнего: к нему прошли все дни кубка, и джокер закрывает любой из них.
    const until = addDays(cup.starts_on, cup.days);
    const { dates, rows, jerseys } = await standingRows(cup, people, until);
    const dayTables = await Promise.all(dates.map((date) => scoredDay(cup, people, date)));
    const kids = new Set(people.filter((person) => person.kid).map((person) => person.id));
    const { holders, personal } = await bestTimes(cup, people, until);
    const names = new Map(people.map((person) => [person.id, person.name]));
    for (const row of rows) {
      const mine = dayTables.map((table) => table.rows.find((item) => item.id === row.id)).filter((item) => item && item.runs > 0);
      row.ridden = mine.length;
      row.runs = mine.reduce((sum, item) => sum + item.runs, 0);
      row.distance = mine.reduce((sum, item) => sum + item.distance, 0);
      row.topSpeed = mine.reduce((top, item) => Math.max(top, item.topSpeed), 0);
    }
    // Награда, как и майка, только у единоличного лидера.
    const award = (value) => {
      const ranked = rows.map((row) => ({ id: row.id, name: row.name, value: value(row) })).sort((a, b) => b.value - a.value);
      return ranked.length === 0 || ranked[0].value <= 0 || ranked[1]?.value === ranked[0].value ? null : ranked[0];
    };
    return {
      dates,
      rows,
      jerseys,
      awards: {
        topSpeed: award((row) => row.topSpeed),
        vertical: award((row) => row.vertical),
        runs: award((row) => row.runs),
        crowns: award((row) => row.crowns),
      },
      crowns: trails
        .filter((trail) => holders.has(trail.number))
        .map((trail) => {
          const holder = holders.get(trail.number);
          return {
            number: trail.number,
            label: trailLabel(trail.number),
            name: trail.name,
            resort: resortInfo.get(trailInfo.get(`idre:${trail.number}`)?.resort)?.name ?? rules.resort.name,
            holder: { id: holder.id, name: names.get(holder.id) ?? "?", seconds: holder.seconds },
          };
        }),
      // Лучшее время каждого на каждой трассе: по нему прежний /v1/crowns отдаёт «моё время».
      personal: Object.fromEntries([...personal].filter(([id]) => !kids.has(id)).map(([id, times]) => [id, Object.fromEntries(times)])),
      dayTables,
    };
  });

  // --- Курорты сезона: список и трассы одного курорта для карты.
  app.get("/v1/resorts", riderAuth, (_req, res) => {
    res.json({
      resorts: resorts.map((resort) => ({
        id: resort.id,
        name: resort.name,
        region: resort.region,
        center: [resort.lat, resort.lon],
        radiusKm: resort.radiusKm,
        trails: resort.info.length,
      })),
    });
  });

  app.get("/v1/resorts/:resort", riderAuth, (req, res) => {
    const resort = resortInfo.get(req.params.resort);
    if (!resort) throw new ApiError(404, "not_found", "Нет такого курорта");
    res.json({
      id: resort.id,
      name: resort.name,
      region: resort.region,
      center: [resort.lat, resort.lon],
      radiusKm: resort.radiusKm,
      trails: resort.info.map(({ id, label, name, difficulty, length, coords }) => ({ id, label, name, difficulty, length, coords })),
      lifts: resort.lifts ?? [],
    });
  });

  // --- Программа и часы курорта по дням: таблица config/resort-day.json (src/resort-day.js).
  const resortTables = loadResortDays();
  app.get("/v1/resorts/:resort/days", riderAuth, async (req, res) => {
    const resort = resortInfo.get(req.params.resort);
    if (!resort) throw new ApiError(404, "not_found", "Нет такого курорта");
    const from = cleanDate(req.query.from) ?? (await today({ timezone: DEFAULT_TIMEZONE }));
    const count = Number(req.query.days ?? 7);
    if (!Number.isInteger(count) || count < 1 || count > MAX_DAYS) throw new ApiError(400, "bad_days", `Дней: от 1 до ${MAX_DAYS}`);
    res.json(resortDays(resort, resortTables[resort.id], from, count));
  });

  // --- Условия на курорте: лифты, трассы, часы работы, погода, снег, прогноз.
  // Сайты курортов и MET Norway читаются не чаще refreshMinutes / forecastMinutes; ответ кешируется.
  const conditionsConfig = JSON.parse(readFileSync(new URL("../config/conditions.json", import.meta.url), "utf8"));
  const conditionsCache = new Map();
  const USER_AGENT = "idre-cup/0.1 (+https://github.com/iDemonter/idre-cup)";

  async function cached(key, minutes, load) {
    const hit = conditionsCache.get(key);
    if (hit && Date.now() - hit.at < minutes * 60_000) return hit.value;
    if (hit?.pending) return hit.value;
    const entry = { at: hit?.at ?? 0, value: hit?.value ?? null, pending: true };
    conditionsCache.set(key, entry);
    try {
      const value = await load();
      conditionsCache.set(key, { at: Date.now(), value });
      return value;
    } catch (error) {
      console.error(`условия ${key}: ${error.message}`);
      // Сайт не ответил: отдаём прошлое значение, следующая попытка через минуту.
      conditionsCache.set(key, { at: Date.now() - (minutes - 1) * 60_000, value: entry.value });
      return entry.value;
    }
  }

  async function getText(url) {
    const response = await fetcher(url, { headers: { "user-agent": USER_AGENT, accept: "text/html" }, signal: AbortSignal.timeout(15_000) });
    if (!response.ok) throw new Error(`${url}: ${response.status}`);
    return response.text();
  }

  async function resortStatus(resortId) {
    const source = conditionsConfig.sources.find((item) => item.resort === resortId);
    if (!source) return null;
    return cached(`status|${resortId}`, conditionsConfig.refreshMinutes, async () => {
      const parse = { idre: parseIdre, skistockholm: parseSkiStockholm, edsasdalen: parseEdsasdalen, flottsbro: parseFlottsbro }[source.kind];
      if (parse) return { ...parse(htmlLines(await getText(source.url))), source: source.url, fetchedAt: new Date().toISOString() };
      const parts = [];
      for (const url of source.urls) parts.push(parseSkistar(htmlLines(await getText(url))));
      return { ...mergeSkistar(parts), source: source.urls[0].replace(/[^/]+\/SimpleView\/$/, ""), fetchedAt: new Date().toISOString() };
    });
  }

  async function resortForecast(resort, timezone) {
    const lat = resort.lat.toFixed(3);
    const lon = resort.lon.toFixed(3);
    const json = await cached(`forecast|${lat}|${lon}`, conditionsConfig.forecastMinutes, async () => {
      const response = await fetcher(`https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=${lat}&lon=${lon}`, {
        headers: { "user-agent": USER_AGENT, accept: "application/json" },
        signal: AbortSignal.timeout(15_000),
      });
      if (!response.ok) throw new Error(`met.no: ${response.status}`);
      return response.json();
    });
    return json ? summarizeForecast(json, timezone) : null;
  }

  // Кубок не нужен: у профиля без кубка «сегодня» считается по DEFAULT_TIMEZONE.
  app.get("/v1/conditions", riderAuth, async (req, res) => {
    const cup = req.me ? await loadCup(req.me.cup_id) : { timezone: DEFAULT_TIMEZONE };
    const lat = Number(req.query.lat);
    const lon = Number(req.query.lon);
    // Курорт: явно указанный, иначе тот, где сейчас телефон (с запасом в два радиуса), иначе Idre Fjäll.
    // matched: как выбран курорт — asked (по id), near (по месту телефона) или default (Idre Fjäll по умолчанию).
    let resort = typeof req.query.resort === "string" ? resortInfo.get(req.query.resort) : null;
    let matched = resort ? "asked" : "default";
    if (!resort && Number.isFinite(lat) && Number.isFinite(lon)) {
      const wide = resorts.map((item) => ({ ...item, radiusKm: item.radiusKm * 2 }));
      resort = resortInfo.get(resortOf(wide, { lat, lon })?.id) ?? null;
      if (resort) matched = "near";
    }
    resort ??= resortInfo.get("idre-fjall");
    const [status, forecast] = await Promise.all([
      resortStatus(resort.id).catch(() => null),
      resortForecast(resort, cup.timezone).catch(() => null),
    ]);
    // Сегодня на курорте: день недели и дата по его часам.
    const local = new Date(new Date().toLocaleString("en-US", { timeZone: cup.timezone }));
    const weekday = local.getDay();
    const date = { year: local.getFullYear(), month: local.getMonth() + 1, day: local.getDate() };
    const state = status ? dayState(status, weekday, date) : null;
    const two = (value) => String(value).padStart(2, "0");
    res.json({
      resort: { id: resort.id, name: resort.name, region: resort.region },
      matched,
      status: status
        ? {
            ...status,
            closes: closingTime(status, weekday, date),
            // day: open — что-то работает, closed — сегодня закрыт, preseason — сезон не начался, null — сайт не говорит.
            day: state.day,
            opensNext: state.next ? { date: `${state.next.year}-${two(state.next.month)}-${two(state.next.day)}`, time: state.next.opens } : null,
            liftList: (status.liftList ?? []).map((lift) => ({ ...lift, today: lift.hours ? hoursToday(lift.hours, weekday) : null })),
          }
        : null,
      forecast,
    });
  });

  function hoursToday(list, weekday) {
    const found = list.find((hours) => hours.days?.includes(weekday)) ?? list.find((hours) => !hours.days);
    return found ? { opens: found.opens, closes: found.closes } : null;
  }

  // --- Где сейчас участники: последняя точка каждого за 15 минут.
  app.get("/v1/live", auth, async (req, res) => {
    const people = await loadMembers(req.me.group_id);
    const found = await db.query(
      `select distinct on (p.id) p.id as participant_id, extract(epoch from t.ts)::float8 as t, t.lat, t.lon
       from participants p join track_points t on t.rider_id = p.rider_id
       where p.id = any($1::uuid[]) and t.ts > now() - interval '15 minutes'
       order by p.id, t.ts desc`,
      [people.map((person) => person.id)],
    );
    const names = new Map(people.map((person) => [person.id, person.name]));
    res.json({
      positions: found.rows.map((row) => ({ id: row.participant_id, name: names.get(row.participant_id), t: row.t, lat: row.lat, lon: row.lon })),
    });
  });

  // --- Архив катания и «Мои сезоны»: /v1/profile/seasons…, /v1/profile/days…, /v1/profile/trails….
  const rideArchive = mountMySeasons(app, { db, rules, resorts, riderAuth, ApiError });

  // --- Ачивки профиля: /v1/profile/achievements.
  app.locals.achievements = mountAchievements(app, { db, rules, resorts, riderAuth, archive: rideArchive });

  // --- Запросы профиля: /v1/profile…, /v1/auth/apple….
  const profiles = mountProfiles(app, {
    db,
    ApiError,
    limit,
    riderAuth,
    identify,
    bearer,
    inTransaction,
    createRider,
    issueKey,
    createCup,
    cupFields,
    addParticipant,
    checkSeat,
    findCupByCode,
    activeParticipant,
    loadPeople,
    loadMembers,
    currentCupSql,
    issueRestoreCode,
    enterByRestoreCode,
    cleanName,
    cupJson,
    personJson,
    CUP_COLUMNS,
    PERSON_COLUMNS,
    fetcher,
    appleAudience,
    grownOnly,
    kidDenied,
    clearStats: () => statsCache.clear(),
    forgetGames: async (client, participantIds, goneName) => {
      await bluff.forget(client, participantIds, goneName);
      await missions.forget(client, participantIds, goneName);
    },
  });

  // --- Детские профили: /v1/profile/kids….
  mountKids(app, {
    db,
    ApiError,
    limit,
    riderAuth,
    grownOnly,
    groups,
    profiles,
    issueRestoreCode,
    cleanName,
    maxKids: rules.kids?.maxPerAdult ?? 6,
    avatarBody,
    saveAvatar,
    dropAvatar,
    sendAvatar,
    clearStats: () => statsCache.clear(),
  });

  // --- Группы и кубки в них: /v1/groups….
  mountGroups(app, {
    db,
    rules,
    ApiError,
    groups,
    limit,
    riderAuth,
    grownOnly,
    activeParticipant,
    cleanName,
    cleanDate,
    loadCup,
    seasonView,
    sendAvatar,
    resorts,
    // Записать профилю ачивки, условия которых уже выполнены.
    awardMedals: async (riderId) => {
      await rideArchive.flush(riderId);
      await app.locals.achievements.award(riderId);
    },
    clearStats: () => statsCache.clear(),
  });
}

export { ApiError };

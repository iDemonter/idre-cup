// Запросы профиля: человек живёт отдельно от кубка (docs/spec-additions-profiles-2026-12.md, шаг 1).
// Профиль без кубка и без Apple, вход через Apple, мои кубки, мои устройства, код возврата, удаление профиля.
// Общие шаги (ключи, участие, кубок) приходят из api.js: там же прежние запросы нынешнего приложения.

import { randomBytes } from "node:crypto";
import { AppleError, appleVerifier, sameText, sha256Hex } from "./apple.js";
import { loadPlan } from "./plan.js";

const NONCE_TTL_SECONDS = 600;
const GONE = "Удалён"; // что остаётся вместо имени после удаления профиля
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function mountProfiles(app, deps) {
  const {
    db,
    ApiError,
    limit,
    riderAuth,
    grownOnly,
    kidDenied,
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
    clearStats,
    forgetGames,
  } = deps;

  const verifyApple = appleVerifier({ fetcher, audience: appleAudience });

  // avatar: номер версии картинки или null. Сама картинка: GET /v1/profile/avatar.
  // kid: детский профиль, им распоряжается взрослый (kids.js).
  const profileJson = (rider) => ({
    id: rider.id,
    name: rider.name,
    avatar: rider.avatar ?? null,
    createdAt: rider.created_at,
    kid: rider.kid ?? false,
  });

  /** Как телефон назвал себя («iPhone Ивана»): необязательная подпись в списке устройств. */
  function cleanLabel(value) {
    if (typeof value !== "string") return null;
    return value.trim().replace(/\s+/g, " ").slice(0, 40) || null;
  }

  // Участие в группе вместе с её текущим кубком: для прежних запросов это и есть «кубок» человека.
  const MEMBERSHIP = `${currentCupSql("participants.group_id")} as cup_id, ${PERSON_COLUMNS}`;

  /** Кубки профиля: текущий кубок каждой его группы, я в ней и отметка, какая выбрана на этом телефоне. */
  async function riderCups(riderId, me) {
    const mine = await db.query(
      `select ${MEMBERSHIP} from participants where rider_id = $1 and removed_at is null order by joined_at, id`,
      [riderId],
    );
    if (mine.rows.length === 0) return [];
    const cups = await db.query(`select ${CUP_COLUMNS} from cups where id = any($1::uuid[])`, [mine.rows.map((row) => row.cup_id)]);
    const byId = new Map(cups.rows.map((cup) => [cup.id, cup]));
    return mine.rows.map((row) => ({ cup: cupJson(byId.get(row.cup_id)), me: personJson(row), active: row.id === me?.id }));
  }

  async function overview(rider, me) {
    const [cups, plan] = await Promise.all([riderCups(rider.id, me), loadPlan(db, rider.id)]);
    // plan — личный план владельца (жильё, занятия) или null; другим не отдаётся нигде.
    return { profile: profileJson(rider), cups, activeCup: me?.cup_id ?? null, plan };
  }

  const setActive = (client, keyId, participantId) =>
    client.query("update rider_keys set active_participant_id = $2 where id = $1", [keyId, participantId]);

  // --- Профиль без кубка и без Apple: имя → ключ. Запасной путь входа и снимки экрана в CI.
  app.post("/v1/profile", async (req, res) => {
    limit(req);
    const name = cleanName(req.body?.name);
    const label = cleanLabel(req.body?.device);
    const { rider, token } = await inTransaction(async (client) => {
      const created = await createRider(client, name);
      return { rider: created, token: await issueKey(client, created.id, { label }) };
    });
    res.status(201).json({ profile: profileJson(rider), token, cups: [], activeCup: null });
  });

  // --- Мой профиль и мои кубки.
  app.get("/v1/profile", riderAuth, async (req, res) => {
    res.json(await overview(req.rider, req.me));
  });

  /** Имя профиля. В кубках, где человек назван так же, имя меняется следом, если оно там свободно. */
  async function renameRider(rider, name) {
    await db.query("update riders set name = $1 where id = $2", [name, rider.id]);
    const mine = await db.query("select id, group_id, name from participants where rider_id = $1 and removed_at is null", [rider.id]);
    for (const row of mine.rows) {
      if (row.name !== rider.name) continue; // в этой группе имя уточняли отдельно
      const people = await loadMembers(row.group_id);
      if (people.some((other) => other.id !== row.id && other.name.toLowerCase() === name.toLowerCase())) continue;
      await db.query("update participants set name = $1 where id = $2", [name, row.id]);
    }
  }

  // --- Имя профиля.
  app.patch("/v1/profile", riderAuth, grownOnly, async (req, res) => {
    const name = cleanName(req.body?.name);
    await renameRider(req.rider, name);
    const me = await activeParticipant(db, req.rider.id, req.me?.id ?? null);
    res.json(await overview({ ...req.rider, name }, me));
  });

  // --- Мои кубки и какой из них выбран на этом телефоне.
  app.get("/v1/profile/cups", riderAuth, async (req, res) => {
    res.json({ cups: await riderCups(req.rider.id, req.me), activeCup: req.me?.cup_id ?? null });
  });

  // --- Создать кубок с уже имеющимся ключом: тот же профиль становится его админом.
  app.post("/v1/profile/cups", riderAuth, grownOnly, async (req, res) => {
    limit(req);
    const name = req.body?.name === undefined ? req.rider.name : cleanName(req.body.name);
    const fields = await cupFields(req.body);
    const entry = await inTransaction(async (client) => {
      const cup = await createCup(client, fields);
      const me = await addParticipant(client, { cupId: cup.id, riderId: req.rider.id, name, isAdmin: true });
      await setActive(client, req.key.id, me.id);
      return { cup: cupJson(cup), me: personJson(me) };
    });
    res.status(201).json(entry);
  });

  // --- Войти в кубок по коду с уже имеющимся ключом: добавляется участие того же профиля, а не новая личность.
  // Имя по умолчанию — имя профиля; если оно в кубке занято (name_taken), телефон просит уточнить и шлёт name.
  app.post("/v1/profile/cups/join", riderAuth, grownOnly, async (req, res) => {
    limit(req);
    const cup = await findCupByCode(req.body?.code);
    const already = await db.query(
      `select ${PERSON_COLUMNS} from participants where group_id = $1 and rider_id = $2 and removed_at is null`,
      [cup.group_id, req.rider.id],
    );
    if (already.rows.length > 0) {
      // Уже в этом кубке: просто выбираем его на этом телефоне.
      await setActive(db, req.key.id, already.rows[0].id);
      res.json({ cup: cupJson(cup), me: personJson(already.rows[0]) });
      return;
    }
    const name = req.body?.name === undefined ? req.rider.name : cleanName(req.body.name);
    await checkSeat(cup.id, name);
    let me;
    try {
      me = await inTransaction(async (client) => {
        const added = await addParticipant(client, { cupId: cup.id, riderId: req.rider.id, name });
        await setActive(client, req.key.id, added.id);
        return added;
      });
    } catch (error) {
      // Два телефона одного профиля вошли одновременно: второй получает понятный отказ и может повторить.
      if (error?.code === "23505") throw new ApiError(409, "try_again", "Вход уже идёт с другого телефона, повторите");
      throw error;
    }
    res.status(201).json({ cup: cupJson(cup), me: personJson(me) });
  });

  // --- Выбрать активный кубок на этом телефоне. Остальные запросы кубка (/v1/me, /v1/day, …) дальше идут в него.
  // Выбирается группа кубка: подходит id любого её кубка, а в ответе — её текущий.
  app.put("/v1/profile/active-cup", riderAuth, async (req, res) => {
    const cupId = typeof req.body?.cup === "string" && UUID.test(req.body.cup) ? req.body.cup : null;
    const found = cupId
      ? await db.query(
          `select ${MEMBERSHIP} from participants
           where group_id = (select group_id from cups where id = $1) and rider_id = $2 and removed_at is null`,
          [cupId, req.rider.id],
        )
      : { rows: [] };
    if (found.rows.length === 0) throw new ApiError(404, "no_cup", "Вы не участвуете в таком кубке");
    await setActive(db, req.key.id, found.rows[0].id);
    res.json({ cups: await riderCups(req.rider.id, found.rows[0]), activeCup: found.rows[0].cup_id });
  });

  /** Телефоны профиля, на которых вход действует. */
  async function devicesOf(riderId) {
    const keys = await db.query(
      `select id, label, extract(epoch from created_at)::float8 as created_at, extract(epoch from last_used_at)::float8 as last_used_at
       from rider_keys where rider_id = $1 and revoked_at is null order by created_at, id`,
      [riderId],
    );
    return keys.rows.map((key) => ({ id: key.id, name: key.label, createdAt: key.created_at, lastUsedAt: key.last_used_at }));
  }

  /** Отключает телефон профиля. Чужой, неизвестный или уже отключённый — отказ. */
  async function revokeDevice(riderId, deviceId) {
    const revoked = UUID.test(deviceId)
      ? await db.query(
          "update rider_keys set revoked_at = now() where id = $1 and rider_id = $2 and revoked_at is null returning key_hash",
          [deviceId, riderId],
        )
      : { rows: [] };
    if (revoked.rows.length === 0) throw new ApiError(404, "no_device", "Такого устройства у профиля нет");
    // Отключённый ключ не остаётся и в старой колонке участника (см. mirrorKey в api.js).
    await db.query("update participants set device_token_hash = null where device_token_hash = $1", [revoked.rows[0].key_hash]);
  }

  // --- Мои устройства и способы входа.
  app.get("/v1/profile/devices", riderAuth, async (req, res) => {
    const [devices, logins] = await Promise.all([
      devicesOf(req.rider.id),
      db.query(
        `select provider, extract(epoch from created_at)::float8 as created_at, extract(epoch from last_used_at)::float8 as last_used_at
         from rider_logins where rider_id = $1 order by created_at`,
        [req.rider.id],
      ),
    ]);
    res.json({
      devices: devices.map((device) => ({ ...device, current: device.id === req.key.id })),
      logins: logins.rows.map((login) => ({ provider: login.provider, createdAt: login.created_at, lastUsedAt: login.last_used_at })),
    });
  });

  // --- Отключить другое устройство (потерянный телефон). Своё устройство так не отключается: иначе можно остаться без входа.
  app.delete("/v1/profile/devices/:device", riderAuth, grownOnly, async (req, res) => {
    if (req.params.device === req.key.id) throw new ApiError(409, "current_device", "Это устройство, с которого вы вошли: его отключить нельзя");
    await revokeDevice(req.rider.id, req.params.device);
    res.json({ ok: true });
  });

  // --- Код возврата: владелец выдаёт сам себе. Одноразовый, на сутки.
  app.post("/v1/profile/restore-code", riderAuth, grownOnly, async (req, res) => {
    res.json({ code: await issueRestoreCode(req.rider.id, true), hours: 24 });
  });

  // --- Вход по коду возврата на новом телефоне: добавляется ещё одно устройство профиля, прежние продолжают работать.
  // Подходит код, который владелец выдал себе сам, и код ребёнка от его взрослого (kids.js): код от админа кубка не годится.
  app.post("/v1/profile/restore", async (req, res) => {
    limit(req);
    const { rider, me, token } = await enterByRestoreCode(req.body?.code, {
      replace: false,
      needCup: false,
      ownerOnly: true,
      label: cleanLabel(req.body?.device),
    });
    res.json({ ...(await overview(rider, me)), token });
  });

  /**
   * Имя человека в сохранённых итогах событий, игр и кубков его групп: итог хранится готовым JSON вместе с именами
   * (и в вопросах викторины про день). Очки и места остаются, имя заменяется.
   */
  async function forgetNames(client, riderId) {
    const mine = await client.query("select id, group_id, name from participants where rider_id = $1", [riderId]);
    if (mine.rows.length === 0) return;
    const ids = new Set(mine.rows.map((row) => row.id));
    const groupIds = [...new Set(mine.rows.map((row) => row.group_id))];
    const scrub = (value, names) => {
      if (typeof value === "string") {
        if (names.includes(value)) return GONE;
        return names.reduce((text, name) => text.replaceAll(` ${name}?`, ` ${GONE}?`), value);
      }
      if (Array.isArray(value)) return value.map((item) => scrub(item, names));
      if (value && typeof value === "object") {
        const copy = Object.fromEntries(Object.entries(value).map(([key, item]) => [key, scrub(item, names)]));
        if (typeof copy.id === "string" && ids.has(copy.id) && "name" in copy) copy.name = GONE;
        return copy;
      }
      return value;
    };
    const namesIn = (groupId) => mine.rows.filter((row) => row.group_id === groupId).map((row) => row.name);
    const events = await client.query(
      `select e.id, c.group_id, e.results from events e join cups c on c.id = e.cup_id
       where c.group_id = any($1::uuid[]) and e.results is not null`,
      [groupIds],
    );
    for (const event of events.rows) {
      const cleaned = scrub(event.results, namesIn(event.group_id));
      if (JSON.stringify(cleaned) !== JSON.stringify(event.results)) {
        await client.query("update events set results = $2 where id = $1", [event.id, JSON.stringify(cleaned)]);
      }
    }
    const games = await client.query(
      `select g.id, c.group_id, g.results, g.questions from games g join cups c on c.id = g.cup_id where c.group_id = any($1::uuid[])`,
      [groupIds],
    );
    for (const game of games.rows) {
      const names = namesIn(game.group_id);
      const results = scrub(game.results, names);
      const questions = scrub(game.questions, names);
      if (JSON.stringify([results, questions]) !== JSON.stringify([game.results, game.questions])) {
        await client.query("update games set results = $2, questions = $3 where id = $1", [
          game.id,
          results === null ? null : JSON.stringify(results),
          questions === null ? null : JSON.stringify(questions),
        ]);
      }
    }
    // «Блеф» и «Тайные задания»: имя, ответы и задания лежат в ходе игры.
    await forgetGames(client, [...ids], GONE);
    // Сохранённые итоги прошедших кубков: это единственное, что в них меняется после записи.
    const saved = await client.query(
      `select r.cup_id, c.group_id, r.results from cup_results r join cups c on c.id = r.cup_id where c.group_id = any($1::uuid[])`,
      [groupIds],
    );
    for (const item of saved.rows) {
      const cleaned = scrub(item.results, namesIn(item.group_id));
      if (JSON.stringify(cleaned) !== JSON.stringify(item.results)) {
        await client.query("update cup_results set results = $2 where cup_id = $1", [item.cup_id, JSON.stringify(cleaned)]);
      }
    }
  }

  /** Удаляет профиль вместе с треками: свой или детский (kids.js). Вернуть нельзя. */
  async function eraseProfile(riderId) {
    await inTransaction(async (client) => {
      // Строка профиля запирается: приём точек с другого телефона дождётся конца удаления и ничего не запишет.
      await client.query("select 1 from riders where id = $1 for update", [riderId]);
      // Данные ребёнка не остаются без взрослого, который ими распоряжается.
      const kids = await client.query("select name from riders where guardian_id = $1 and deleted_at is null order by created_at limit 1", [riderId]);
      if (kids.rows.length > 0) {
        throw new ApiError(409, "kids_first", `Сначала удалите детские профили: ${kids.rows[0].name}`);
      }
      // Как и при удалении участника: группа с другими людьми не остаётся без админа.
      const led = await client.query(
        `select g.name from participants p join groups g on g.id = p.group_id
         where p.rider_id = $1 and p.removed_at is null and p.is_admin
           and exists (select 1 from participants o where o.group_id = p.group_id and o.id <> p.id and o.removed_at is null)
         limit 1`,
        [riderId],
      );
      if (led.rows.length > 0) {
        throw new ApiError(409, "admin_first", `Сначала передайте права админа в кубке «${led.rows[0].name}»`);
      }
      await forgetNames(client, riderId);
      await client.query("delete from track_points where rider_id = $1", [riderId]);
      // Архив катания: дни, а с ними спуски и пройденные трассы.
      await client.query("delete from ride_days where rider_id = $1", [riderId]);
      await client.query("delete from rider_achievements where rider_id = $1", [riderId]);
      await client.query("delete from rider_keys where rider_id = $1", [riderId]);
      await client.query("delete from rider_logins where rider_id = $1", [riderId]);
      await client.query("delete from rider_plans where rider_id = $1", [riderId]);
      // Участия остаются строками ради истории кубков (дуэли, события), но без имени, ключа и картинки.
      await client.query(
        `update participants set removed_at = coalesce(removed_at, now()), name = '${GONE}', is_admin = false,
                device_token_hash = null, avatar = null, restore_code_hash = null, restore_expires = null
         where rider_id = $1`,
        [riderId],
      );
      // Группа, в которой никого не осталось, удаляется целиком: с кубками, их призами и местом жилья.
      // По её коду больше не войти, и группы без админа не бывает.
      await client.query(
        `delete from groups g
         where exists (select 1 from participants p where p.group_id = g.id and p.rider_id = $1)
           and not exists (select 1 from participants o where o.group_id = g.id and o.removed_at is null)`,
        [riderId],
      );
      await client.query(
        `update riders set name = '${GONE}', avatar = null, avatar_version = avatar_version + 1,
                restore_code_hash = null, restore_expires = null, guardian_id = null, guardian_consent_at = null, deleted_at = now()
         where id = $1`,
        [riderId],
      );
    });
    clearStats();
  }

  // --- Удалить свой профиль. Делает только владелец; детский удаляет взрослый (kids.js).
  app.delete("/v1/profile", riderAuth, grownOnly, async (req, res) => {
    await eraseProfile(req.rider.id);
    res.json({ ok: true });
  });

  // --- Вход через Apple, шаг 1: одноразовое значение. Сервер помнит только его хеш.
  // Телефон кладёт requestNonce в запрос к Apple (ASAuthorizationAppleIDRequest.nonce), а nonce присылает на шаге 2.
  app.post("/v1/auth/apple/nonce", async (req, res) => {
    limit(req, "apple-nonce|");
    const nonce = randomBytes(32).toString("base64url");
    const requestNonce = sha256Hex(nonce);
    await db.query("delete from login_nonces where expires_at < now()");
    await db.query("insert into login_nonces (nonce_hash, expires_at) values ($1, now() + make_interval(secs => $2))", [
      requestNonce,
      NONCE_TTL_SECONDS,
    ]);
    res.json({ nonce, requestNonce, expiresIn: NONCE_TTL_SECONDS });
  });

  // --- Вход через Apple, шаг 2: телефон присылает identityToken и nonce.
  //   Apple ID уже привязан к профилю → этому телефону выдаётся новый ключ того же профиля (result: signed_in);
  //   запрос пришёл с действующим ключом → Apple ID привязывается к этому профилю (linked);
  //   иначе → создаётся новый профиль с привязкой (created); имя вводит человек, от Apple оно не берётся.
  app.post("/v1/auth/apple", async (req, res) => {
    limit(req, "apple|");
    if (bearer(req)) await identify(req);
    const current = req.rider ?? null;
    // Детям младше 13 «Вход через Apple» закрыт: детский профиль к Apple ID не привязывается.
    if (current?.kid) throw kidDenied();

    let claims;
    try {
      claims = await verifyApple(req.body?.identityToken);
    } catch (error) {
      if (error instanceof AppleError) throw new ApiError(error.code === "apple_unavailable" ? 503 : 401, error.code, error.message);
      throw error;
    }
    // В токене лежит SHA-256 от nonce: токен, выпущенный не под наш nonce, не подходит.
    const nonce = typeof req.body?.nonce === "string" ? req.body.nonce : "";
    const nonceHash = sha256Hex(nonce);
    const badNonce = () => new ApiError(401, "bad_nonce", "Вход через Apple устарел, начните его заново");
    if (!nonce || !claims.nonce || !sameText(claims.nonce, nonceHash)) throw badNonce();

    const name = req.body?.name === undefined || req.body?.name === null ? null : cleanName(req.body.name);
    const label = cleanLabel(req.body?.device);

    let outcome;
    try {
      outcome = await inTransaction(async (client) => {
        // nonce выдан нами, не истёк и ещё не использован. Строка запирается до конца входа.
        const known = await client.query("select 1 from login_nonces where nonce_hash = $1 and expires_at > now() for update", [nonceHash]);
        if (known.rows.length === 0) throw badNonce();

        const login = (
          await client.query("select id, rider_id from rider_logins where provider = 'apple' and subject = $1 for update", [claims.subject])
        ).rows[0];
        // Отказы ниже nonce не тратят: телефон может повторить тот же вход, добавив имя или убрав ключ.
        if (login && current && login.rider_id !== current.id) {
          throw new ApiError(409, "apple_other_profile", "Этот Apple ID уже привязан к другому профилю");
        }
        if (!login && current) {
          const other = await client.query("select 1 from rider_logins where rider_id = $1 and provider = 'apple'", [current.id]);
          if (other.rows.length > 0) throw new ApiError(409, "apple_already_linked", "К профилю уже привязан другой Apple ID");
        }
        if (!login && !current && !name) throw new ApiError(409, "name_required", "Профиля с этим Apple ID ещё нет: нужно имя");

        await client.query("delete from login_nonces where nonce_hash = $1", [nonceHash]);

        if (login) {
          await client.query("update rider_logins set last_used_at = now() where id = $1", [login.id]);
          if (current) return { result: "linked", rider: current, token: req.key.token };
          const rider = (
            await client.query(
              `select id, name, case when avatar is null then null else avatar_version end as avatar,
                      extract(epoch from created_at)::float8 as created_at, guardian_id is not null as kid
               from riders where id = $1 and deleted_at is null`,
              [login.rider_id],
            )
          ).rows[0];
          if (!rider) throw new ApiError(401, "bad_apple_token", "Профиль с этим Apple ID удалён");
          return { result: "signed_in", rider, token: await issueKey(client, rider.id, { label }) };
        }
        if (current) {
          await client.query("insert into rider_logins (rider_id, provider, subject, last_used_at) values ($1, 'apple', $2, now())", [
            current.id,
            claims.subject,
          ]);
          return { result: "linked", rider: current, token: req.key.token };
        }
        const rider = await createRider(client, name);
        await client.query("insert into rider_logins (rider_id, provider, subject, last_used_at) values ($1, 'apple', $2, now())", [
          rider.id,
          claims.subject,
        ]);
        return { result: "created", rider, token: await issueKey(client, rider.id, { label }) };
      });
    } catch (error) {
      // Два входа с одним Apple ID одновременно: второй повторит и попадёт в уже созданный профиль.
      if (error?.code === "23505") throw new ApiError(409, "try_again", "Вход уже идёт с другого телефона, повторите");
      throw error;
    }

    const me = outcome.result === "linked" ? req.me : await activeParticipant(db, outcome.rider.id, null);
    res.status(outcome.result === "created" ? 201 : 200).json({
      result: outcome.result,
      ...(await overview(outcome.rider, me)),
      token: outcome.token,
    });
  });

  return { profileJson, renameRider, devicesOf, revokeDevice, eraseProfile };
}

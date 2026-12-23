// Детские профили: /v1/profile/kids… (docs/spec-additions-kids-2026-12.md; ответы — API.md, «Детские профили»).
// Детский профиль — обычный профиль, у которого есть взрослый (riders.guardian_id). Взрослый его создаёт, выдаёт коды
// для входа, отключает телефоны, меняет имя и аватар, водит по своим группам и удаляет. С телефона ребёнка это закрыто
// (grownOnly в api.js). Чего ребёнок не получает за скорость, решают расчёты: признак kid приходит с участником.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CODE_HOURS = 24;

export function mountKids(app, deps) {
  const { db, ApiError, limit, riderAuth, grownOnly, groups, profiles, issueRestoreCode, cleanName, maxKids, avatarBody, saveAvatar, dropAvatar, sendAvatar, clearStats } =
    deps;

  const KID_COLUMNS = `id, name, case when avatar is null then null else avatar_version end as avatar,
    extract(epoch from created_at)::float8 as created_at, extract(epoch from guardian_consent_at)::float8 as consent_at,
    case when restore_code_hash is not null and restore_expires > now() then extract(epoch from restore_expires)::float8 end as code_expires, true as kid`;

  /** Детский профиль для взрослого: телефоны, группы и до какого времени ждёт выданный код (сам код второй раз не показать). */
  async function kidJson(kid) {
    const [devices, mine] = await Promise.all([
      profiles.devicesOf(kid.id),
      db.query(
        `select g.id, g.name, p.id as member, p.name as as_name from participants p join groups g on g.id = p.group_id
         where p.rider_id = $1 and p.removed_at is null order by p.joined_at, p.id`,
        [kid.id],
      ),
    ]);
    return {
      ...profiles.profileJson(kid),
      consentAt: kid.consent_at,
      codeExpiresAt: kid.code_expires,
      devices,
      groups: mine.rows.map((row) => ({ id: row.id, name: row.name, member: row.member, as: row.as_name })),
    };
  }

  const kidsOf = async (riderId, client = db) =>
    (await client.query(`select ${KID_COLUMNS} from riders where guardian_id = $1 and deleted_at is null order by created_at, id`, [riderId])).rows;

  // Чужой ребёнок отвечает так же, как несуществующий.
  async function findKid(req, _res, next) {
    req.kid = UUID.test(req.params.kid) ? ((await kidsOf(req.rider.id)).find((kid) => kid.id === req.params.kid.toLowerCase()) ?? null) : null;
    if (!req.kid) throw new ApiError(404, "no_kid", "Такого детского профиля у вас нет");
    next();
  }
  const guardian = [riderAuth, grownOnly, findKid];
  const answer = async (req, res) => {
    const kid = (await kidsOf(req.rider.id)).find((item) => item.id === req.kid.id);
    res.json({ kid: await kidJson(kid) });
  };

  /**
   * Ребёнок входит в группу взрослого. В состав текущего кубка — если в нём есть взрослый и кубок ещё не закончился:
   * прошедший кубок никого нового не получает.
   */
  async function enterGroup(client, { groupId, adultMember, kidId, name }) {
    const cupId = await groups.currentCupId(client, groupId);
    const joined = await client.query(
      `select 1 from cup_members m join cups c on c.id = m.cup_id
       where m.cup_id = $1 and m.participant_id = $2 and (now() at time zone c.timezone)::date < c.starts_on + c.days`,
      [cupId, adultMember],
    );
    return groups.addMember(client, { groupId, riderId: kidId, name, joinCup: joined.rows.length > 0 });
  }

  // --- Мои дети.
  app.get("/v1/profile/kids", riderAuth, grownOnly, async (req, res) => {
    res.json({ kids: await Promise.all((await kidsOf(req.rider.id)).map(kidJson)), max: maxKids });
  });

  // --- Создать детский профиль: имя и согласие взрослого. Ребёнок сразу в группе, которая выбрана на этом телефоне;
  // в ответе код для телефона ребёнка.
  app.post("/v1/profile/kids", riderAuth, grownOnly, async (req, res) => {
    limit(req, "kids|");
    const name = cleanName(req.body?.name);
    if (req.body?.consent !== true) throw new ApiError(400, "consent_required", "Нужно согласие родителя или опекуна");
    if (req.me) await groups.checkSeat(req.me.group_id, name);
    const kidId = await groups.inTransaction(async (client) => {
      // Строка взрослого запирается: два запроса разом не превысят предел, а удаление профиля дождётся конца.
      const adult = await client.query("select 1 from riders where id = $1 and deleted_at is null for update", [req.rider.id]);
      if (adult.rows.length === 0) throw new ApiError(401, "bad_token", "Участник не найден или удалён");
      if ((await kidsOf(req.rider.id, client)).length >= maxKids) throw new ApiError(409, "too_many_kids", `Детских профилей не больше ${maxKids}`);
      const made = await client.query("insert into riders (name, guardian_id, guardian_consent_at) values ($1, $2, now()) returning id", [name, req.rider.id]);
      if (req.me) await enterGroup(client, { groupId: req.me.group_id, adultMember: req.me.id, kidId: made.rows[0].id, name });
      return made.rows[0].id;
    });
    clearStats();
    const code = await issueRestoreCode(kidId, true);
    const kid = (await kidsOf(req.rider.id)).find((item) => item.id === kidId);
    res.status(201).json({ kid: await kidJson(kid), code, hours: CODE_HOURS });
  });

  // --- Новый код для телефона ребёнка: прежний гаснет, подключённые телефоны работают дальше.
  // Вводится там же, где код возврата: POST /v1/profile/restore.
  app.post("/v1/profile/kids/:kid/code", guardian, async (req, res) => {
    limit(req, "kids|");
    res.json({ code: await issueRestoreCode(req.kid.id, true), hours: CODE_HOURS });
  });

  // --- Имя ребёнка. В группах, где он назван так же, меняется следом.
  app.patch("/v1/profile/kids/:kid", guardian, async (req, res) => {
    await profiles.renameRider(req.kid, cleanName(req.body?.name));
    await answer(req, res);
  });

  // --- Аватар ребёнка.
  app.put("/v1/profile/kids/:kid/avatar", guardian, avatarBody, async (req, res) => {
    res.json({ avatar: await saveAvatar(req.kid.id, req.body) });
  });
  app.delete("/v1/profile/kids/:kid/avatar", guardian, async (req, res) => {
    await dropAvatar(req.kid.id);
    res.json({ avatar: null });
  });
  app.get("/v1/profile/kids/:kid/avatar", guardian, async (req, res) => {
    const found = await db.query("select avatar from riders where id = $1 and avatar is not null", [req.kid.id]);
    if (found.rows.length === 0) throw new ApiError(404, "no_avatar", "Аватара нет");
    sendAvatar(res, found.rows[0].avatar);
  });

  // --- Отключить телефон ребёнка.
  app.delete("/v1/profile/kids/:kid/devices/:device", guardian, async (req, res) => {
    await profiles.revokeDevice(req.kid.id, req.params.device);
    await answer(req, res);
  });

  // --- Добавить ребёнка в свою группу. Имя занято — отказ name_taken, приложение просит уточнить и шлёт name.
  app.put("/v1/profile/kids/:kid/groups/:group", guardian, async (req, res) => {
    const people = UUID.test(req.params.group) ? await groups.members(req.params.group) : [];
    const adult = people.find((person) => person.rider_id === req.rider.id);
    if (!adult) throw new ApiError(404, "no_group", "Такой группы нет или вы в ней не состоите");
    if (!people.some((person) => person.rider_id === req.kid.id)) {
      const name = req.body?.name === undefined || req.body?.name === null ? req.kid.name : cleanName(req.body.name);
      await groups.checkSeat(adult.group_id, name);
      try {
        await groups.inTransaction((client) => enterGroup(client, { groupId: adult.group_id, adultMember: adult.id, kidId: req.kid.id, name }));
      } catch (error) {
        if (error?.code === "23505") throw new ApiError(409, "try_again", "Запрос уже выполняется, повторите");
        throw error;
      }
      clearStats();
    }
    await answer(req, res);
  });

  // --- Убрать ребёнка из группы. Профиль и треки остаются.
  app.delete("/v1/profile/kids/:kid/groups/:group", guardian, async (req, res) => {
    const people = UUID.test(req.params.group) ? await groups.members(req.params.group) : [];
    const member = people.find((person) => person.rider_id === req.kid.id);
    if (!member) throw new ApiError(404, "no_group", "Ребёнка в этой группе нет");
    await groups.removeMember(db, member.id);
    clearStats();
    await answer(req, res);
  });

  // --- Удалить детский профиль с данными. Вернуть нельзя.
  app.delete("/v1/profile/kids/:kid", guardian, async (req, res) => {
    await profiles.eraseProfile(req.kid.id);
    res.json({ ok: true });
  });
}

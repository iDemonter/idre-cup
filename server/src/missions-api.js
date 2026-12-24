// «Тайные задания»: задание дня (/v1/missions…), вечерняя игра (/v1/missions/games…), гость в браузере (/play/<код игры>…)
// и данные для телевизора. Раздача и ход игры — в missions.js. Партия — строка games с kind = 'missions'.
// Гостевые адреса общие с «Блефом»: этот файл подключается раньше bluff-api.js и чужие коды пропускает дальше.

import { createHash, randomBytes, randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import qrcode from "qrcode-generator";
import { BluffError } from "./bluff.js";
import { advance, createState, cupResults, deal, finish, forgetPlayer, hasBegun, join, missionText, otherTarget, otherTask, playerOf, reject, setPick, skip, start, view } from "./missions.js";

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // без похожих O/0 и I/1
const CODE_LENGTH = 5;
const TV_KEEPS_MINUTES = 60; // сколько после конца телевизор держит итоги

const GAME_COLUMNS = `id, cup_id, to_char(day, 'YYYY-MM-DD') as day, status, code, state, results,
  extract(epoch from created_at)::float8 as created_at`;
const MISSION_COLUMNS = `id, participant_id as author, target_id as target, task, replaced, done_at is not null as done`;

const hashKey = (key) => createHash("sha256").update(key).digest("hex");
const newCode = () => Array.from({ length: CODE_LENGTH }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join("");

export function mountMissions(app, deps) {
  const { db, rules, ApiError, auth, inCupOnly, inTransaction, loadCup, loadPeople, today, isCupDay, limit, cleanName, isUuid, bearer } = deps;
  const settings = () => rules.evening.missions;
  const tasks = JSON.parse(readFileSync(new URL("../config/missions.json", import.meta.url), "utf8")).tasks;
  const templates = new Map(tasks.map((task) => [task.id, task.text]));
  const clock = () => Date.now() / 1000;

  const translated = async (work) => {
    try {
      return await work();
    } catch (error) {
      if (error instanceof BluffError) throw new ApiError(error.status, error.code, error.message);
      throw error;
    }
  };

  // --- День: раздача и моё задание.

  const issuedToday = async (client, cupId, date, lock = "") =>
    (await client.query(`select tasks from mission_days where cup_id = $1 and day = $2 ${lock}`, [cupId, date])).rows[0] ?? null;
  const missionsOf = async (client, cupId, date) =>
    (await client.query(`select ${MISSION_COLUMNS} from missions where cup_id = $1 and day = $2 order by id`, [cupId, date])).rows;
  /** Номера заданий прошлых дней кубка, по дням. */
  const historyOf = async (client, cupId, date) =>
    (await client.query("select tasks from mission_days where cup_id = $1 and day < $2 order by day", [cupId, date])).rows.map((row) => row.tasks);

  /** Раздать задания на сегодня, если пора и ещё не розданы. true — на сегодня они есть. */
  async function issue(cup, date) {
    if (await issuedToday(db, cup.id, date)) return true;
    // У кубка без дат каждый день «в зачёт», но задания круглый год не нужны.
    if (!cup.starts_on || !isCupDay(cup, date)) return false;
    const { issueHour, issueUntilHour, minPeople } = settings();
    const local = (await db.query("select extract(hour from now() at time zone $1)::int as hour", [cup.timezone])).rows[0].hour;
    if (local < issueHour || local >= issueUntilHour) return false;
    const people = await loadPeople(cup.id);
    if (people.length < minPeople) return false;
    return inTransaction(async (client) => {
      // Утром приложения открывают одновременно: замок на кубке пропускает раздачу по одной.
      await client.query("select 1 from cups where id = $1 for update", [cup.id]);
      if (await issuedToday(client, cup.id, date)) return true;
      // Детскому профилю без телефона присылать некуда.
      const online = await client.query("select distinct rider_id from rider_keys where rider_id = any($1::uuid[]) and revoked_at is null", [people.map((person) => person.rider_id)]);
      const connected = new Set(online.rows.map((row) => row.rider_id));
      const receivers = people.filter((person) => !person.kid || connected.has(person.rider_id));
      if (receivers.length < minPeople) return false;
      const dealt = deal({ people: people.map((person) => person.id), receivers: receivers.map((person) => person.id), tasks, history: await historyOf(client, cup.id, date) });
      await client.query("insert into mission_days (cup_id, day, tasks) values ($1, $2, $3)", [cup.id, date, JSON.stringify(dealt.map((item) => item.task))]);
      for (const { author, target, task } of dealt) {
        await client.query("insert into missions (cup_id, day, participant_id, target_id, task) values ($1, $2, $3, $4, $5)", [cup.id, date, author, target, task]);
      }
      return true;
    });
  }

  /** Названного больше нет в кубке, а задание не выполнено: в нём появляется другое имя. Замену это не тратит. */
  async function repair(client, cup, date, people) {
    const here = new Set(people.map((person) => person.id));
    const rows = await missionsOf(client, cup.id, date);
    for (const row of rows) {
      if (row.done || here.has(row.target)) continue;
      const target = otherTarget({ author: row.author, people: [...here], named: rows.map((item) => item.target) });
      if (!target) continue;
      await client.query("update missions set target_id = $2 where id = $1", [row.id, target]);
      row.target = target;
    }
    return rows;
  }

  /** Вечерняя игра этого дня дошла до заданий: авторы открыты, менять поздно. */
  const playedOn = async (client, cupId, date) =>
    (await client.query("select 1 from games where cup_id = $1 and day = $2 and kind = 'missions' and (state is null or (state->>'round')::int >= 0) limit 1", [cupId, date])).rows.length > 0;

  const nameOf = async (client, id) => (await client.query("select name from participants where id = $1", [id])).rows[0]?.name ?? "?";

  /** Моё задание на сегодня или null: рано, не день кубка, мало людей или меня утром ещё не было. */
  async function myMission(cup, me) {
    const date = await today(cup);
    if (!(await issue(cup, date))) return null;
    const people = await loadPeople(cup.id);
    if (!people.some((person) => person.id === me)) return null;
    let mine = (await missionsOf(db, cup.id, date)).find((row) => row.author === me);
    if (!mine) return null;
    if (!mine.done && !people.some((person) => person.id === mine.target)) {
      const rows = await inTransaction(async (client) => {
        await issuedToday(client, cup.id, date, "for update");
        return repair(client, cup, date, people);
      });
      mine = rows.find((row) => row.author === me) ?? mine;
    }
    const template = templates.get(mine.task);
    if (!template) return null; // задание убрали из списка посреди дня
    const closed = await playedOn(db, cup.id, date);
    return { day: date, text: missionText(template, await nameOf(db, mine.target)), done: mine.done, canReplace: !mine.done && !mine.replaced && !closed, closed };
  }

  /** Шаг с моим заданием под замком дня: вечерняя игра берёт задания под ним же. */
  async function changeMine(req, work) {
    const people = await inCupOnly(req);
    const cup = await loadCup(req.me.cup_id);
    const date = await today(cup);
    await inTransaction(async (client) => {
      const day = await issuedToday(client, cup.id, date, "for update");
      const rows = day ? await missionsOf(client, cup.id, date) : [];
      const mine = rows.find((row) => row.author === req.me.id);
      if (!mine) throw new ApiError(404, "no_mission", "Сегодня задания для вас нет");
      if (await playedOn(client, cup.id, date)) throw new ApiError(409, "missions_closed", "Игра уже началась: задания закрыты");
      await work({ client, cup, date, people, day, rows, mine });
    });
    return myMission(cup, req.me.id);
  }

  app.get("/v1/missions", auth, async (req, res) => {
    const cup = await loadCup(req.me.cup_id);
    res.json({ mission: await myMission(cup, req.me.id) });
  });

  app.post("/v1/missions/replace", auth, async (req, res) => {
    const mission = await changeMine(req, async ({ client, cup, date, people, day, rows, mine }) => {
      if (mine.done) throw new ApiError(409, "mission_done", "Задание уже выполнено");
      if (mine.replaced) throw new ApiError(409, "mission_replaced", "Заменить задание можно один раз за день");
      const target = otherTarget({ author: mine.author, avoid: mine.target, people: people.map((person) => person.id), named: rows.map((row) => row.target) });
      const task = otherTask({ current: mine.task, tasks, history: await historyOf(client, cup.id, date), today: day.tasks });
      await client.query("update missions set task = $2, target_id = $3, replaced = true where id = $1", [mine.id, task, target ?? mine.target]);
      await client.query("update mission_days set tasks = $3 where cup_id = $1 and day = $2", [cup.id, date, JSON.stringify([...day.tasks, task])]);
    });
    res.json({ mission });
  });

  // Второе нажатие (или повтор после обрыва связи) ничего не меняет.
  app.post("/v1/missions/done", auth, async (req, res) => {
    const mission = await changeMine(req, ({ client, mine }) => client.query("update missions set done_at = coalesce(done_at, now()) where id = $1", [mine.id]));
    res.json({ mission });
  });

  // --- Партия в базе. Меняется только под замком строки: ответы приходят одновременно.

  const rowBy = async (client, where, values, lock = "") =>
    (await client.query(`select ${GAME_COLUMNS} from games where kind = 'missions' and ${where} order by created_at desc limit 1 ${lock}`, values)).rows[0] ?? null;

  async function save(client, game) {
    const { state } = game;
    if (state.phase === "finished" && game.status === "open") {
      game.results = cupResults(state, rules.evening.gamePoints);
      game.status = "finished";
    }
    await client.query("update games set state = $2, status = $3, results = $4 where id = $1", [
      game.id,
      JSON.stringify(state),
      game.status,
      game.results === null ? null : JSON.stringify(game.results),
    ]);
  }

  /** Действие в партии: по часам, потом сам шаг, потом снова по часам (могли ответить все). */
  async function change(id, work) {
    return translated(() =>
      inTransaction(async (client) => {
        const game = await rowBy(client, "id = $1", [id], "for update");
        if (!game) throw new ApiError(404, "no_game", "Такой игры нет");
        if (!game.state) throw new ApiError(409, "game_closed", "Игра закончилась");
        const now = clock();
        const before = game.state.phase;
        advance(game.state, now, settings());
        if (game.state.phase === "finished" && before !== "finished") {
          // Время партии вышло раньше этого шага: сохраняем конец, а шаг опоздал.
          await save(client, game);
          game.late = true;
          return game;
        }
        await work(game.state, now, game, client);
        advance(game.state, now, settings());
        await save(client, game);
        return game;
      }),
    );
  }

  async function act(id, work) {
    const game = await change(id, work);
    if (game.late) throw new ApiError(409, "game_closed", "Игра закончилась");
    return game;
  }

  /** Прочитанная партия по часам: если пора дальше, сохраняет переход. */
  async function fresh(game) {
    if (!game?.state || game.status !== "open") return game;
    const probe = structuredClone(game.state);
    if (!advance(probe, clock(), settings())) return game;
    return change(game.id, () => {});
  }

  function show(game, playerId, extra = {}) {
    const base = { id: game.id, status: game.status, day: game.day, code: game.code, play: game.code ? `/play/${game.code}` : null, ...extra };
    const points = Object.fromEntries((game.results ?? []).map((row) => [row.id, row.points]));
    if (!game.state) {
      // Задания уже стёрты: остались места участников кубка.
      const results = (game.results ?? []).map((row) => ({ ...row, guest: false, cupPoints: row.points }));
      return { ...base, phase: "finished", round: -1, rounds: 0, left: 0, total: 0, players: [], me: null, results, failed: [] };
    }
    const seen = view(game.state, playerId, clock(), settings());
    if (seen.results) {
      seen.results = seen.results.map((row) => ({ ...row, cupPoints: row.guest ? null : points[row.id] ?? 0 }));
      seen.counted = Object.values(points).some((value) => value > 0);
    }
    return { ...base, ...seen };
  }

  const manages = (game, me) => me.is_admin || game.state?.hostId === me.id;

  /** Партия для участника. В сборе ему видно, можно ли начинать и отмечено ли его задание. */
  async function showMember(game, req, cup) {
    const extra = { tv: `/tv/${cup.invite_code}`, canManage: manages(game, req.me) };
    if (game.state?.phase === "lobby") {
      const rows = await missionsOf(db, cup.id, game.day);
      const inGame = rows.filter((row) => playerOf(game.state, row.author));
      const mine = rows.find((row) => row.author === req.me.id);
      extra.done = inGame.filter((row) => row.done).length;
      extra.canStart = game.state.players.length >= settings().minPlayers && extra.done > 0;
      extra.mine = mine ? { done: mine.done } : null;
    }
    return show(game, req.me.id, extra);
  }

  async function memberGame(req) {
    if (!isUuid(req.params.game)) throw new ApiError(404, "no_game", "Такой игры нет");
    const cup = await loadCup(req.me.cup_id);
    const game = await rowBy(db, "id = $1 and cup_id = $2", [req.params.game, cup.id]);
    if (!game) throw new ApiError(404, "no_game", "Такой игры нет");
    return { game, cup };
  }

  const memberOf = (req) => ({ id: req.me.id, name: req.me.name, guest: false });

  app.post("/v1/missions/games", auth, async (req, res) => {
    const people = await inCupOnly(req);
    const cup = await loadCup(req.me.cup_id);
    await deps.refreshGames(cup, people);
    const date = await today(cup);
    if (!(await issue(cup, date))) throw new ApiError(409, "no_missions", "Сегодня тайных заданий не было");
    const game = await translated(() =>
      inTransaction(async (client) => {
        // Две кнопки «Собрать игроков» сразу: замок на кубке пропускает по одной.
        await client.query("select 1 from cups where id = $1 for update", [cup.id]);
        const running = await client.query("select 1 from games where cup_id = $1 and status = 'open'", [cup.id]);
        if (running.rows.length > 0) throw new ApiError(409, "game_busy", "Одна игра уже идёт");
        if (await playedOn(client, cup.id, date)) throw new ApiError(409, "missions_played", "Сегодня в «Тайные задания» уже сыграли");
        const state = createState({ hostId: req.me.id, now: clock(), rules: settings() });
        join(state, memberOf(req), settings());
        let code = null;
        while (!code || (await client.query("select 1 from games where code = $1 limit 1", [code])).rows.length > 0) code = newCode();
        const created = await client.query(
          `insert into games (cup_id, day, kind, closes_at, delays, state, code)
           values ($1, $2::date, 'missions', now() + make_interval(mins => $3), '[]', $4, $5) returning ${GAME_COLUMNS}`,
          [cup.id, date, settings().lobbyMinutes, JSON.stringify(state), code],
        );
        return created.rows[0];
      }),
    );
    res.status(201).json({ missions: await showMember(game, req, cup) });
  });

  app.get("/v1/missions/games/:game", auth, async (req, res) => {
    const { game, cup } = await memberGame(req);
    res.json({ missions: await showMember(await fresh(game), req, cup) });
  });

  app.post("/v1/missions/games/:game/join", auth, async (req, res) => {
    await inCupOnly(req);
    const { game, cup } = await memberGame(req);
    res.json({ missions: await showMember(await act(game.id, (state) => join(state, memberOf(req), settings())), req, cup) });
  });

  app.post("/v1/missions/games/:game/pick", auth, async (req, res) => {
    const { game, cup } = await memberGame(req);
    const done = await act(game.id, (state) => {
      if (!playerOf(state, req.me.id)) throw new ApiError(403, "not_in_game", "Сначала войдите в игру");
      setPick(state, req.me.id, req.body ?? {});
    });
    res.json({ missions: await showMember(done, req, cup) });
  });

  /** Начало: задания дня берутся под замком дня, позже их не отметить и не заменить. */
  async function begin(state, now, game, client, cup, people) {
    await issuedToday(client, cup.id, game.day, "for update");
    const rows = await repair(client, cup, game.day, people);
    const list = [];
    for (const row of rows) {
      const text = templates.get(row.task);
      if (text) list.push({ author: row.author, target: row.target, targetName: await nameOf(client, row.target), text, done: row.done });
    }
    start(state, list, now, settings());
  }

  // Ведущий (кто собрал игру) и админ: начать, дальше, не засчитать, закончить.
  // Два нажатия подряд или нажатие вместе с таймером не должны пролистнуть лишнее задание.
  const stale = (state, body) => body?.round !== undefined && (body.round !== state.round || (body.phase !== undefined && body.phase !== state.phase));
  const controls = {
    start: (state, now, body, { game, client, cup, people }) => begin(state, now, game, client, cup, people),
    next: (state, now, body) => {
      if (!stale(state, body)) skip(state, now, settings());
    },
    reject: (state, now, body) => {
      if (!stale(state, body)) reject(state, now, settings());
    },
    finish: (state, now) => {
      if (state.phase !== "finished") finish(state, now);
    },
  };
  for (const [name, control] of Object.entries(controls)) {
    app.post(`/v1/missions/games/:game/${name}`, auth, async (req, res) => {
      const { game, cup } = await memberGame(req);
      if (!manages(game, req.me)) throw new ApiError(403, "host_only", "Это может тот, кто собрал игру, или админ");
      const people = await loadPeople(cup.id);
      const done = await act(game.id, (state, now, row, client) => control(state, now, req.body, { game: row, client, cup, people }));
      res.json({ missions: await showMember(done, req, cup) });
    });
  }

  // --- Гость в браузере. Код не наш — запрос идёт дальше, к «Блефу»: там же считаются промахи.

  async function guestGame(req) {
    const code = String(req.params.code ?? "").trim().toUpperCase();
    const found = await rowBy(db, "code = $1 and (status = 'open' or created_at > now() - interval '1 day')", [code]);
    if (!found?.state) return null;
    const game = await fresh(found);
    const key = bearer(req);
    const hash = key ? hashKey(key) : null;
    return { game, player: hash ? game.state.players.find((item) => item.guest && item.keyHash === hash) ?? null : null };
  }

  app.get("/play/:code/state", async (req, res, next) => {
    const guest = await guestGame(req);
    if (!guest) return void next();
    res.json({ missions: show(guest.game, guest.player?.id ?? null) });
  });

  app.post("/play/:code/join", async (req, res, next) => {
    const guest = await guestGame(req);
    if (!guest) return void next();
    limit(req, "play:");
    const { game, player } = guest;
    const name = cleanName(req.body?.name);
    if (player) return void res.json({ missions: show(game, player.id) });
    // Имя участника кубка гостю не достаётся, даже если тот ещё не вошёл в игру.
    const people = await loadPeople(game.cup_id);
    if (people.some((person) => person.name.toLowerCase() === name.toLowerCase())) throw new ApiError(409, "name_taken", "Это имя уже занято, выберите другое");
    const key = randomBytes(24).toString("base64url");
    const id = `g-${randomBytes(6).toString("hex")}`;
    const joined = await act(game.id, (state) => join(state, { id, name, guest: true, keyHash: hashKey(key) }, settings()));
    res.status(201).json({ key, missions: show(joined, id) });
  });

  app.post("/play/:code/pick", async (req, res, next) => {
    const guest = await guestGame(req);
    if (!guest) return void next();
    const { game, player } = guest;
    if (!player) throw new ApiError(401, "no_guest", "Сначала введите имя");
    res.json({ missions: show(await act(game.id, (state) => setPick(state, player.id, req.body ?? {})), player.id) });
  });

  // QR со ссылкой для гостей. Адрес — тот, по которому телевизор открыл страницу.
  app.get("/play/:code/qr.svg", async (req, res, next) => {
    const guest = await guestGame(req);
    if (!guest) return void next();
    const host = String(req.headers.host ?? "");
    if (!/^[\w.-]+(:\d+)?$/.test(host)) throw new ApiError(400, "bad_request", "Неверный адрес");
    const scheme = String(req.headers["x-forwarded-proto"] ?? req.protocol).split(",")[0].trim() === "https" ? "https" : "http";
    const code = qrcode(0, "M");
    code.addData(`${scheme}://${host}/play/${guest.game.code}`);
    code.make();
    res.type("image/svg+xml").send(code.createSvgTag({ cellSize: 8, margin: 16, scalable: true }));
  });

  // --- Для остального сервера.

  return {
    /** Идущая партия кубка, доведённая до текущей секунды. */
    async refresh(cupId) {
      const game = await rowBy(db, "cup_id = $1 and status = 'open'", [cupId]);
      return game ? fresh(game) : null;
    },

    /** Для вкладки «Вечер»: были ли сегодня задания, сколько выполнено (без имён), сыграли ли, и партия, идущая или последняя за сегодня. */
    async summary(cup, me) {
      const date = await today(cup);
      const rows = (await issuedToday(db, cup.id, date)) ? await missionsOf(db, cup.id, date) : [];
      const game = await fresh(await rowBy(db, "cup_id = $1 and (status = 'open' or day = $2)", [cup.id, date]));
      if (rows.length === 0 && !game) return null;
      const shown = game ? show(game, me) : null;
      return {
        total: rows.length,
        done: rows.filter((row) => row.done).length,
        played: game?.day === date && (!game.state || hasBegun(game.state)) && game.status === "finished",
        game: shown && {
          id: shown.id,
          status: shown.status,
          joined: shown.players.some((player) => player.id === me),
          players: shown.players.length,
          host: shown.players.find((player) => player.id === shown.hostId)?.name ?? null,
          results: shown.results ?? [],
        },
      };
    },

    /** Партия для телевизора: идущая или недавно законченная, если викторины после неё не было. at — когда её собрали. */
    async forTv(cup, newerThan) {
      const game = await fresh(await rowBy(db, "cup_id = $1 and (status = 'open' or created_at > now() - make_interval(mins => $2))", [cup.id, TV_KEEPS_MINUTES + 30]));
      if (!game?.state || game.created_at < newerThan) return null;
      if (game.state.phase === "finished" && clock() - game.state.endsAt > TV_KEEPS_MINUTES * 60) return null;
      return { at: game.created_at, game: show(game, null) };
    },

    /** Человек удаляет профиль: его задания и имя в партиях. Чужое задание с его именем правится само (repair). */
    async forget(client, participantIds, goneName) {
      const games = await client.query(
        `select g.id, g.state from games g where g.kind = 'missions' and g.state is not null
           and g.cup_id in (select c.id from cups c join participants p on p.group_id = c.group_id where p.id = any($1::uuid[])) for update`,
        [participantIds],
      );
      for (const game of games.rows) {
        const touched = participantIds.map((id) => forgetPlayer(game.state, id, goneName)).some(Boolean);
        if (touched) await client.query("update games set state = $2 where id = $1", [game.id, JSON.stringify(game.state)]);
      }
      await client.query("delete from missions where participant_id = any($1::uuid[])", [participantIds]);
    },

    /** Раз в 10 минут: раздать задания, доиграть брошенные партии, стереть вчерашнее (следующий день, полдень по времени кубка). */
    async sweep() {
      const current = await db.query(
        `select id from cups where starts_on is not null
           and (now() at time zone timezone)::date between starts_on and starts_on + days - 1`,
      );
      for (const { id } of current.rows) {
        const cup = await loadCup(id);
        await issue(cup, await today(cup));
      }
      const open = await db.query(`select ${GAME_COLUMNS} from games where kind = 'missions' and status = 'open'`);
      for (const game of open.rows) await fresh(game);
      const past = (day) => `now() >= ((${day} + 1)::timestamp + make_interval(hours => $1)) at time zone c.timezone`;
      const hour = [rules.cup?.saveResultsHour ?? 12];
      await db.query(`update games g set state = null, code = null from cups c
         where c.id = g.cup_id and g.kind = 'missions' and g.status = 'finished' and g.state is not null and ${past("g.day")}`, hour);
      const purged = await db.query(`delete from missions m using cups c where c.id = m.cup_id and ${past("m.day")}`, hour);
      return purged.rowCount;
    },
  };
}

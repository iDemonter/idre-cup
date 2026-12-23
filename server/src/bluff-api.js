// «Блеф»: запросы приложения (/v1/bluff…), гостя в браузере (/play/<код игры>…) и данные для телевизора.
// Ход игры — в bluff.js, здесь только база, входы и вопросы. Партия — строка games с kind = 'bluff'.

import { createHash, randomBytes, randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import qrcode from "qrcode-generator";
import { BluffError, advance, createState, cupResults, finish, forgetPlayer, join, playerOf, setLie, setPick, setTruth, shuffle, skip, start, view } from "./bluff.js";
import { dayMoments } from "./moments.js";
import { PLAY_PAGE } from "./play.js";
import { toLine, toMeters } from "./trails.js";

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // без похожих O/0 и I/1
const CODE_LENGTH = 5;
const TV_KEEPS_MINUTES = 60; // сколько после конца телевизор и страница гостя держат итоги
const GENERAL_OFFERS = 6;

const BLUFF_COLUMNS = `id, cup_id, to_char(day, 'YYYY-MM-DD') as day, status, code, state, results,
  extract(epoch from created_at)::float8 as created_at`;

const hashKey = (key) => createHash("sha256").update(key).digest("hex");
const newCode = () => Array.from({ length: CODE_LENGTH }, () => CODE_ALPHABET[randomInt(CODE_ALPHABET.length)]).join("");

export function mountBluff(app, deps) {
  const { db, rules, ApiError, auth, inCupOnly, inTransaction, loadCup, today, dayStats, dayPoints, resorts, limit, cleanName, isUuid, bearer } = deps;
  const settings = () => rules.evening.bluff;
  const pool = JSON.parse(readFileSync(new URL("../config/bluff.json", import.meta.url), "utf8")).questions;
  const clock = () => Date.now() / 1000;

  // --- Вопросы.

  const places = resorts.flatMap((resort) =>
    resort.info.filter((trail) => trail.name && trail.coords.length > 1).map((trail) => ({ resort, name: trail.name, coords: trail.coords })),
  );
  /** Ближайшая трасса, если до неё рукой подать. */
  function placeOf(point) {
    let best = null;
    for (const { resort, name, coords } of places) {
      if (Math.abs(resort.lat - point.lat) > 0.3 || Math.abs(resort.lon - point.lon) > 0.6) continue;
      const gap = toLine([0, 0], coords.map(([lat, lon]) => toMeters(point, lat, lon)));
      if (gap <= settings().moments.placeMeters && (!best || gap < best.gap)) best = { gap, name };
    }
    return best?.name ?? null;
  }
  const trailNames = new Map(resorts.flatMap((resort) => resort.info).filter((trail) => String(trail.id).startsWith("idre:")).map((trail) => [Number(String(trail.id).slice(5)), trail.name]));

  /** Вопросы о сегодняшнем дне участника. Видит их только он, пока не ответит. Не посчитались — игра идёт без них. */
  async function dayOffers(personId, cup, people) {
    try {
      const date = await today(cup);
      const stats = await dayStats(personId, date, cup);
      if (stats.spans.firstRun === null) return [];
      const kid = people.some((person) => person.id === personId && person.kid);
      // «Обычное» время на трассе — по взрослым: детская езда в сравнение не идёт.
      const everyone = (await Promise.all(people.filter((person) => !person.kid).map(async (person) => (await dayStats(person.id, date, cup)).trailRuns))).flat();
      const others = await Promise.all(people.filter((person) => person.id !== personId).map((person) => dayPoints(person.id, date, cup, 30)));
      const moments = dayMoments(
        { points: await dayPoints(personId, date, cup, 5), trailRuns: stats.trailRuns, from: stats.spans.firstRun, to: stats.spans.lastRun, others, everyone, kid },
        { rules: settings().moments, timezone: cup.timezone, placeOf, trailName: (number) => trailNames.get(number) ?? null },
      );
      return moments.map(({ own, shown }) => ({ source: "day", own, shown }));
    } catch (error) {
      console.error("«Блеф»: вопросы о дне не посчитались", error);
      return [];
    }
  }

  /** Вопросы «о вас»: сначала те, которых ещё ни у кого нет и не было в прошлых партиях вечера. */
  function generalOffers(state) {
    const taken = new Set([...state.usedQuestions, ...state.players.flatMap((player) => player.offers.map((offer) => offer.key))]);
    const order = [...shuffle(pool.filter((item) => !taken.has(item.id))), ...shuffle(pool.filter((item) => taken.has(item.id)))];
    return order.slice(0, GENERAL_OFFERS).map((item) => ({ source: "about", key: item.id, own: item.own, shown: item.shown }));
  }

  // --- Партия в базе. Меняется только под замком строки: ответы приходят одновременно.

  const rowBy = async (client, where, values, lock = "") =>
    (await client.query(`select ${BLUFF_COLUMNS} from games where kind = 'bluff' and ${where} order by created_at desc limit 1 ${lock}`, values)).rows[0] ?? null;

  const translated = async (work) => {
    try {
      return await work();
    } catch (error) {
      if (error instanceof BluffError) throw new ApiError(error.status, error.code, error.message);
      throw error;
    }
  };

  async function save(client, game) {
    const { state } = game;
    if (state.phase === "finished" && game.status === "open") {
      const earlier = await client.query(
        `select 1 from games where cup_id = $1 and day = $2 and kind = 'bluff' and status = 'finished'
           and jsonb_path_exists(results, '$[*] ? (@.points > 0)') limit 1`,
        [game.cup_id, game.day],
      );
      game.results = cupResults(state, rules.evening.gamePoints, earlier.rows.length === 0);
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
        await work(game.state, now, game);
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

  async function show(game, playerId, extra = {}) {
    const base = { id: game.id, status: game.status, day: game.day, code: game.code, play: game.code ? `/play/${game.code}` : null, ...extra };
    const points = Object.fromEntries((game.results ?? []).map((row) => [row.id, row.points]));
    if (!game.state) {
      // Ответы уже стёрты: остались места участников кубка.
      const results = (game.results ?? []).map((row) => ({ ...row, guest: false, cupPoints: row.points }));
      return { ...base, phase: "finished", round: -1, rounds: 0, left: 0, total: 0, players: [], me: null, results, bestLie: null, next: null };
    }
    const seen = view(game.state, playerId, clock(), settings());
    if (seen.results) {
      seen.results = seen.results.map((row) => ({ ...row, cupPoints: row.guest ? null : points[row.id] ?? 0 }));
      seen.counted = Object.values(points).some((value) => value > 0);
    }
    return { ...base, ...seen };
  }

  const manages = (game, me) => me.is_admin || game.state?.hostId === me.id;
  const showMember = (game, req, cup) => show(game, req.me.id, { tv: `/tv/${cup.invite_code}`, canManage: manages(game, req.me) });

  async function memberGame(req) {
    if (!isUuid(req.params.game)) throw new ApiError(404, "no_game", "Такой игры нет");
    const cup = await loadCup(req.me.cup_id);
    const game = await rowBy(db, "id = $1 and cup_id = $2", [req.params.game, cup.id]);
    if (!game) throw new ApiError(404, "no_game", "Такой игры нет");
    return { game, cup };
  }

  const mustPlay = (state, playerId) => {
    if (!playerOf(state, playerId)) throw new ApiError(403, "not_in_game", "Сначала войдите в игру");
  };

  // --- Запросы приложения.

  async function joinMember(gameId, req, cup, people) {
    const offers = await dayOffers(req.me.id, cup, people);
    return act(gameId, (state) => {
      join(state, { id: req.me.id, name: req.me.name, guest: false }, [...offers, ...generalOffers(state)], settings());
    });
  }

  app.post("/v1/bluff", auth, async (req, res) => {
    const people = await inCupOnly(req);
    const cup = await loadCup(req.me.cup_id);
    const again = req.body?.again;
    const previous = typeof again === "string" && isUuid(again) ? await rowBy(db, "id = $1 and cup_id = $2", [again, cup.id]) : null;
    if (previous?.state?.next) {
      // «Ещё раз» уже нажал кто-то другой: входим в его партию.
      const next = await fresh(await rowBy(db, "id = $1", [previous.state.next]));
      if (next?.status === "open") return void res.json({ bluff: await showMember(await joinMember(next.id, req, cup, people), req, cup) });
    }
    await deps.refreshGames(cup, people);
    const offers = await dayOffers(req.me.id, cup, people);
    const date = await today(cup);
    const game = await translated(() =>
      inTransaction(async (client) => {
        // Две кнопки «Собрать игроков» сразу: замок на кубке пропускает по одной.
        await client.query("select 1 from cups where id = $1 for update", [cup.id]);
        const running = await client.query("select 1 from games where cup_id = $1 and status = 'open'", [cup.id]);
        if (running.rows.length > 0) throw new ApiError(409, "game_busy", "Одна игра уже идёт");
        const old = previous ? await rowBy(client, "id = $1", [previous.id], "for update") : null;
        const guests = old?.state && old.status === "finished" ? old.state.players.filter((player) => player.guest) : [];
        const state = createState({ hostId: req.me.id, now: clock(), rules: settings(), usedQuestions: old?.state?.usedQuestions ?? [], guests });
        for (const guest of state.players) guest.offers = generalOffers(state);
        join(state, { id: req.me.id, name: req.me.name, guest: false }, [...offers, ...generalOffers(state)], settings());
        let code = old?.state ? old.code : null;
        while (!code || (await client.query("select 1 from games where code = $1 and (status = 'open' or created_at > now() - interval '2 days') and cup_id <> $2 limit 1", [code, cup.id])).rows.length > 0) code = newCode();
        const created = await client.query(
          `insert into games (cup_id, day, kind, closes_at, delays, state, code)
           values ($1, $2::date, 'bluff', now() + make_interval(mins => $3), '[]', $4, $5) returning ${BLUFF_COLUMNS}`,
          [cup.id, date, settings().lobbyMinutes, JSON.stringify(state), code],
        );
        if (old?.state) {
          old.state.next = created.rows[0].id;
          await client.query("update games set state = $2 where id = $1", [old.id, JSON.stringify(old.state)]);
        }
        return created.rows[0];
      }),
    );
    res.status(201).json({ bluff: await showMember(game, req, cup) });
  });

  app.get("/v1/bluff/:game", auth, async (req, res) => {
    const { game, cup } = await memberGame(req);
    res.json({ bluff: await showMember(await fresh(game), req, cup) });
  });

  app.post("/v1/bluff/:game/join", auth, async (req, res) => {
    const people = await inCupOnly(req);
    const { game, cup } = await memberGame(req);
    res.json({ bluff: await showMember(await joinMember(game.id, req, cup, people), req, cup) });
  });

  // Правда, ложь и выбор одинаковы у участника и гостя: различается только, кто спрашивает.
  const steps = {
    truth: (state, playerId, body) => setTruth(state, playerId, body ?? {}, settings()),
    lie: (state, playerId, body) => setLie(state, playerId, body ?? {}, settings()),
    pick: (state, playerId, body) => setPick(state, playerId, body ?? {}),
  };
  for (const [name, step] of Object.entries(steps)) {
    app.post(`/v1/bluff/:game/${name}`, auth, async (req, res) => {
      const { game, cup } = await memberGame(req);
      const done = await act(game.id, (state) => {
        mustPlay(state, req.me.id);
        step(state, req.me.id, req.body);
      });
      res.json({ bluff: await showMember(done, req, cup) });
    });

    app.post(`/play/:code/${name}`, async (req, res) => {
      const { game, player } = await guestGame(req);
      if (!player) throw new ApiError(401, "no_guest", "Сначала введите имя");
      res.json({ bluff: await show(await act(game.id, (state) => step(state, player.id, req.body)), player.id) });
    });
  }

  // Ведущий (кто собрал игру) и админ: начать, дальше, закончить.
  const controls = {
    start: (state, now) => start(state, now, settings()),
    next: (state, now, body) => {
      // Два нажатия подряд или нажатие вместе с таймером не должны пролистнуть лишний вопрос.
      if (body?.round !== undefined && (body.round !== state.round || (body.phase !== undefined && body.phase !== state.phase))) return;
      skip(state, now, settings());
    },
    finish: (state, now) => {
      if (state.phase !== "finished") finish(state, now);
    },
  };
  for (const [name, control] of Object.entries(controls)) {
    app.post(`/v1/bluff/:game/${name}`, auth, async (req, res) => {
      const { game, cup } = await memberGame(req);
      if (!manages(game, req.me)) throw new ApiError(403, "host_only", "Это может тот, кто собрал игру, или админ");
      res.json({ bluff: await showMember(await act(game.id, (state, now) => control(state, now, req.body)), req, cup) });
    });
  }

  // --- Гость в браузере: код игры в адресе, свой ключ в памяти браузера.

  async function gameByCode(req) {
    const code = String(req.params.code ?? "").trim().toUpperCase();
    const game = await rowBy(db, `code = $1 and (status = 'open' or created_at > now() - interval '1 day')`, [code]);
    if (game?.state) return fresh(game);
    limit(req, "play-miss:"); // перебирать коды нельзя, промах считается
    throw new ApiError(404, "no_game", "Игры с таким кодом нет. Проверьте код на телевизоре");
  }

  async function guestGame(req) {
    const game = await gameByCode(req);
    const key = bearer(req);
    const hash = key ? hashKey(key) : null;
    const player = hash ? game.state.players.find((item) => item.guest && item.keyHash === hash) ?? null : null;
    return { game, player };
  }

  app.get("/play/:code", (_req, res) => {
    res.set("Referrer-Policy", "no-referrer").type("html").send(PLAY_PAGE);
  });

  app.get("/play/:code/state", async (req, res) => {
    const { game, player } = await guestGame(req);
    res.json({ bluff: await show(game, player?.id ?? null) });
  });

  app.post("/play/:code/join", async (req, res) => {
    limit(req, "play:");
    const name = cleanName(req.body?.name);
    const { game, player } = await guestGame(req);
    if (player) return void res.json({ bluff: await show(game, player.id) });
    // Имя участника кубка гостю не достаётся, даже если тот ещё не вошёл в игру.
    const people = await deps.loadPeople(game.cup_id);
    if (people.some((person) => person.name.toLowerCase() === name.toLowerCase())) throw new ApiError(409, "name_taken", "Это имя уже занято, выберите другое");
    const key = randomBytes(24).toString("base64url");
    const id = `g-${randomBytes(6).toString("hex")}`;
    const joined = await act(game.id, (state) => join(state, { id, name, guest: true, keyHash: hashKey(key) }, generalOffers(state), settings()));
    res.status(201).json({ key, bluff: await show(joined, id) });
  });

  // QR со ссылкой для гостей. Адрес — тот, по которому телевизор открыл страницу.
  app.get("/play/:code/qr.svg", async (req, res) => {
    const game = await gameByCode(req);
    const host = String(req.headers.host ?? "");
    if (!/^[\w.-]+(:\d+)?$/.test(host)) throw new ApiError(400, "bad_request", "Неверный адрес");
    const scheme = String(req.headers["x-forwarded-proto"] ?? req.protocol).split(",")[0].trim() === "https" ? "https" : "http";
    const code = qrcode(0, "M");
    code.addData(`${scheme}://${host}/play/${game.code}`);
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

    /** Партия для вкладки «Вечер»: идущая или последняя за сегодня. */
    async summary(cup, me) {
      const game = await fresh(await rowBy(db, "cup_id = $1 and (status = 'open' or day = (now() at time zone $2)::date)", [cup.id, cup.timezone]));
      if (!game) return null;
      const { id, status, phase, players, results, hostId } = await show(game, me);
      return { id, status, phase, joined: players.some((player) => player.id === me), players: players.length, host: players.find((player) => player.id === hostId)?.name ?? null, results: results ?? [] };
    },

    /** Партия для телевизора: идущая или недавно законченная, если викторины после неё не было. */
    async forTv(cup, newerThan) {
      const game = await fresh(await rowBy(db, "cup_id = $1 and (status = 'open' or created_at > now() - make_interval(mins => $2))", [cup.id, TV_KEEPS_MINUTES + 30]));
      if (!game?.state || game.created_at < newerThan) return null;
      if (game.state.phase === "finished" && clock() - game.state.endsAt > TV_KEEPS_MINUTES * 60) return null;
      return show(game, null);
    },

    /** Имя и ответы человека, который удаляет профиль. */
    async forget(client, participantIds, goneName) {
      const games = await client.query(
        `select g.id, g.state from games g where g.kind = 'bluff' and g.state is not null
           and g.cup_id in (select c.id from cups c join participants p on p.group_id = c.group_id where p.id = any($1::uuid[])) for update`,
        [participantIds],
      );
      for (const game of games.rows) {
        const touched = participantIds.map((id) => forgetPlayer(game.state, id, goneName)).some(Boolean);
        if (touched) await client.query("update games set state = $2 where id = $1", [game.id, JSON.stringify(game.state)]);
      }
    },

    /** Раз в 10 минут: доиграть брошенные партии и стереть ответы вчерашних (следующий день, полдень по времени кубка). */
    async sweep() {
      const open = await db.query(`select ${BLUFF_COLUMNS} from games where kind = 'bluff' and status = 'open'`);
      for (const game of open.rows) await fresh(game);
      const purged = await db.query(
        `update games g set state = null, code = null from cups c
         where c.id = g.cup_id and g.kind = 'bluff' and g.status = 'finished' and g.state is not null
           and now() >= ((g.day + 1)::timestamp + make_interval(hours => $1)) at time zone c.timezone`,
        [rules.cup?.saveResultsHour ?? 12],
      );
      return purged.rowCount;
    },
  };
}

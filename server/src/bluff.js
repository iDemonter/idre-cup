// «Блеф»: ход игры без базы и без сети. Состояние — обычный объект (games.state), время — секунды с 1970.
// Каждое действие меняет состояние на месте; advance() переводит игру вперёд по часам сервера.
// Кто что видит, решает только view(): правда уходит на телефон не раньше раскрытия.

import { randomInt } from "node:crypto";

export class BluffError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}
const fail = (status, code, message) => {
  throw new BluffError(status, code, message);
};

export function shuffle(items) {
  const copy = [...items];
  for (let index = copy.length - 1; index > 0; index -= 1) {
    const other = randomInt(index + 1);
    [copy[index], copy[other]] = [copy[other], copy[index]];
  }
  return copy;
}

/** Ответ в одном виде для всех: без лишних пробелов, с заглавной буквы и без точки в конце. Оформление не выдаёт правду. */
export function tidy(value, limit) {
  if (typeof value !== "string") fail(400, "bad_answer", "Нужен текст ответа");
  const flat = value.replace(/[\p{Cc}\p{Cf}]/gu, " ").replace(/\s+/g, " ").trim().replace(/(?<!\.)\.$/, "").trim();
  if (!/[\p{L}\p{N}]/u.test(flat)) fail(400, "bad_answer", "Напишите ответ словами");
  if ([...flat].length > limit) fail(400, "bad_answer", `Ответ: до ${limit} знаков`);
  const [first, ...rest] = [...flat];
  return first.toLocaleUpperCase("ru") + rest.join("");
}

const plain = (text) => text.toLocaleLowerCase("ru").replace(/ё/g, "е").replace(/[^\p{L}\p{N}]+/gu, " ").trim();
const wordSet = (text) => plain(text).split(" ").sort().join(" ");

function editDistance(a, b) {
  let row = Array.from({ length: b.length + 1 }, (_, index) => index);
  for (let i = 1; i <= a.length; i += 1) {
    const next = [i];
    for (let j = 1; j <= b.length; j += 1) {
      next[j] = Math.min(next[j - 1] + 1, row[j] + 1, row[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    }
    row = next;
  }
  return row[b.length];
}

/** Тот же ответ: без учёта регистра, знаков и порядка слов; в длинном прощается одна опечатка на восемь букв. */
export function sameAnswer(a, b) {
  if (wordSet(a) === wordSet(b)) return true;
  const [left, right] = [plain(a), plain(b)];
  const slips = Math.floor(Math.max(left.length, right.length) / 8);
  // Числа отличаются одной цифрой, а это другой ответ.
  if (left.replace(/\D/g, "") !== right.replace(/\D/g, "")) return false;
  return slips > 0 && editDistance(left, right) <= slips;
}

export const heroOf = (state) => state.rounds[state.round] ?? null;
export const playerOf = (state, id) => state.players.find((player) => player.id === id) ?? null;
const nameOf = (state, id) => playerOf(state, id)?.name ?? "?";
const withName = (state, round) => round.shown.replaceAll("{name}", nameOf(state, round.hero));
const settled = (player) => player.truth !== null || player.skipped;

export function createState({ hostId, now, rules, usedQuestions = [], guests = [] }) {
  return {
    phase: "lobby",
    round: -1,
    endsAt: now + rules.lobbyMinutes * 60,
    hostId,
    players: guests.map((guest) => newPlayer(guest)),
    rounds: [],
    usedQuestions,
    next: null,
  };
}

function newPlayer({ id, name, guest, keyHash = null }) {
  return { id, name, guest, keyHash, score: 0, fooled: 0, offers: [], offer: 0, truth: null, skipped: false, away: false, played: false };
}

/** Войти в игру. Повторный вход ничего не меняет. offers — вопросы, из которых человек выбирает свой. */
export function join(state, person, offers, rules) {
  const known = playerOf(state, person.id);
  if (known) {
    if (state.phase === "lobby" && known.offers.length === 0) known.offers = offers;
    return known;
  }
  if (state.phase === "finished") fail(409, "game_closed", "Игра закончилась");
  if (state.players.length >= rules.maxPlayers) fail(409, "game_full", `В игре уже ${rules.maxPlayers} человек`);
  if (state.players.some((player) => plain(player.name) === plain(person.name))) fail(409, "name_taken", "Это имя уже занято, выберите другое");
  const player = newPlayer(person);
  if (state.phase === "lobby") player.offers = offers;
  state.players.push(player);
  return player;
}

/** Перед игрой: правда о себе, другой вопрос или отказ. */
export function setTruth(state, playerId, { text, another, skip }, rules) {
  const player = playerOf(state, playerId);
  if (state.phase !== "lobby") fail(409, "round_closed", "Игра уже началась");
  if (another === true) {
    if (player.offers.length > 1) player.offer = (player.offer + 1) % player.offers.length;
    player.truth = null;
    player.skipped = false;
    return;
  }
  if (skip === true) {
    player.truth = null;
    player.skipped = true;
    return;
  }
  if (player.offers.length === 0) fail(409, "no_question", "Вопроса для вас нет");
  player.truth = tidy(text, rules.answerLength);
  player.skipped = false;
}

export function start(state, now, rules) {
  if (state.phase !== "lobby") fail(409, "round_closed", "Игра уже началась");
  if (state.players.length < rules.minPlayers) fail(409, "few_players", `Нужно хотя бы ${rules.minPlayers} игрока`);
  const willing = shuffle(state.players.filter((player) => player.truth !== null));
  if (willing.length === 0) fail(409, "no_truth", "Пока никто не ответил на вопрос о себе");
  // Вопросы из дня на горе берутся первыми, а порядок в игре всё равно случайный.
  const day = (player) => player.offers[player.offer].source === "day";
  const chosen = [...willing.filter(day), ...willing.filter((player) => !day(player))].slice(0, rules.rounds);
  state.rounds = shuffle(chosen).map((player) => {
    const offer = player.offers[player.offer];
    return { hero: player.id, source: offer.source, own: offer.own, shown: offer.shown, truth: player.truth, lies: {}, options: [], picks: {}, gains: {}, steps: [], step: 0, scored: false };
  });
  for (const player of state.players) {
    const offer = player.offers[player.offer];
    if (offer?.key) state.usedQuestions = [...new Set([...state.usedQuestions, offer.key])];
    player.offers = []; // остальные вопросы о человеке больше не нужны
  }
  openRound(state, 0, now, rules);
}

function openRound(state, index, at, rules) {
  if (index >= state.rounds.length) {
    state.phase = "finished";
    state.endsAt = at;
    return;
  }
  state.round = index;
  state.phase = "lie";
  state.endsAt = at + rules.lieSeconds;
}

export function setLie(state, playerId, { round: index, text }, rules) {
  const round = heroOf(state);
  if (state.phase !== "lie" || index !== state.round) fail(409, "round_closed", "Время вышло");
  if (round.hero === playerId) fail(409, "hero_waits", "Это вопрос про вас: врут другие");
  const lie = tidy(text, rules.answerLength);
  if (sameAnswer(lie, round.truth)) fail(409, "too_close", "Слишком близко к правде, придумайте другое");
  round.lies[playerId] = lie;
  active(state, playerId);
}

const ownOption = (option, playerId) => option.authors.includes(playerId);
/** Выбирать есть из чего: автору единственной лжи осталась бы только правда. */
const canPick = (round, playerId) => round.hero !== playerId && round.options.filter((option) => !ownOption(option, playerId)).length >= 2;

export function setPick(state, playerId, { round: index, option: optionId }) {
  const round = heroOf(state);
  if (state.phase !== "pick" || index !== state.round) fail(409, "round_closed", "Время вышло");
  if (round.hero === playerId) fail(409, "hero_waits", "Это вопрос про вас: правду ищут другие");
  const option = round.options.find((item) => item.id === optionId);
  if (!option) fail(400, "bad_answer", "Нет такого варианта");
  if (ownOption(option, playerId)) fail(409, "own_answer", "Свой ответ выбрать нельзя");
  if (!canPick(round, playerId)) fail(409, "hero_waits", "Выбирать здесь не из чего");
  round.picks[playerId] = optionId;
  active(state, playerId);
}

function active(state, playerId) {
  const player = playerOf(state, playerId);
  player.away = false;
  player.played = true;
}

function buildOptions(round, rules) {
  const groups = [];
  for (const [author, text] of Object.entries(round.lies)) {
    const same = groups.find((group) => wordSet(group.text) === wordSet(text));
    if (same) same.authors.push(author);
    else groups.push({ text, authors: [author], truth: false });
  }
  const lies = shuffle(groups).slice(0, rules.maxOptions - 1);
  round.options = shuffle([{ text: round.truth, authors: [], truth: true }, ...lies]).map((option, index) => ({ id: index + 1, ...option }));
}

const believersOf = (round, option) => Object.keys(round.picks).filter((id) => round.picks[id] === option.id);

function score(state, round, rules) {
  const add = (id, points) => {
    round.gains[id] = (round.gains[id] ?? 0) + points;
  };
  let missed = 0;
  for (const option of round.options) {
    const believers = believersOf(round, option);
    if (option.truth) {
      for (const id of believers) add(id, rules.points.found);
      continue;
    }
    missed += believers.length;
    for (const author of option.authors) {
      add(author, believers.length * rules.points.fooled);
      const player = playerOf(state, author);
      if (player) player.fooled += believers.length;
    }
  }
  add(round.hero, Math.min(rules.points.heroMax, missed * rules.points.hero));
  for (const [id, points] of Object.entries(round.gains)) {
    const player = playerOf(state, id);
    if (player) player.score += points;
  }
  round.scored = true;
  const hero = playerOf(state, round.hero);
  if (hero) hero.played = true;
}

const stepSeconds = (round, rules) => (round.steps[round.step] === truthOf(round).id ? rules.truthSeconds : rules.revealSeconds);
const truthOf = (round) => round.options.find((option) => option.truth);

function openReveal(state, at, rules) {
  const round = heroOf(state);
  // Сначала ложь, на которую попались, от слабой к сильной; последней — правда.
  const fooled = round.options
    .filter((option) => !option.truth)
    .map((option) => ({ id: option.id, count: believersOf(round, option).length }))
    .filter((item) => item.count > 0)
    .sort((a, b) => a.count - b.count);
  round.steps = [...fooled.map((item) => item.id), truthOf(round).id];
  round.step = 0;
  state.phase = "reveal";
  state.endsAt = at + stepSeconds(round, rules);
  // Кто за весь вопрос не сделал ничего, того на следующем не ждут, пока он не ответит сам.
  for (const player of state.players) {
    if (player.id !== round.hero && !round.lies[player.id] && !round.picks[player.id]) player.away = true;
  }
}

/** Все, кого ждём, ответили. Ушедших не ждут; если ушли все, фаза идёт до конца времени. */
function everyoneIn(state, answers, able) {
  const waited = state.players.filter((player) => !player.away && able(player.id));
  return waited.length > 0 && waited.every((player) => answers[player.id] !== undefined);
}

function closeLies(state, at, rules) {
  const round = heroOf(state);
  buildOptions(round, rules);
  if (round.options.length < 2) return openReveal(state, at, rules);
  state.phase = "pick";
  state.endsAt = at + rules.pickSeconds;
}

function closePicks(state, at, rules) {
  score(state, heroOf(state), rules);
  openReveal(state, at, rules);
}

/** Переводит игру вперёд: вышло время или ответили все. Возвращает true, если что-то изменилось. */
export function advance(state, now, rules) {
  let changed = false;
  while (state.phase !== "finished") {
    const round = heroOf(state);
    const late = now >= state.endsAt;
    // Пропущенное время (телефоны спали) отсчитывается от конца фазы, а не от момента запроса.
    const at = late ? state.endsAt : now;
    if (state.phase === "lobby") {
      if (!late) break;
      state.phase = "finished";
    } else if (state.phase === "lie") {
      if (!late && !everyoneIn(state, round.lies, (id) => id !== round.hero)) break;
      closeLies(state, at, rules);
    } else if (state.phase === "pick") {
      if (!late && !everyoneIn(state, round.picks, (id) => canPick(round, id))) break;
      closePicks(state, at, rules);
    } else {
      if (!late) break;
      if (round.step + 1 < round.steps.length) {
        round.step += 1;
        state.endsAt = at + stepSeconds(round, rules);
      } else {
        openRound(state, state.round + 1, at, rules);
      }
    }
    changed = true;
  }
  return changed;
}

/** «Дальше» ведущего: вопрос без ответов пропадает без очков, раскрытие листается. */
export function skip(state, now, rules) {
  if (state.phase === "lobby") fail(409, "round_closed", "Игра ещё не началась");
  if (state.phase === "finished") fail(409, "game_closed", "Игра закончилась");
  const round = heroOf(state);
  if (state.phase === "reveal" && round.step + 1 < round.steps.length) {
    round.step += 1;
    state.endsAt = now + stepSeconds(round, rules);
    return;
  }
  openRound(state, state.round + 1, now, rules);
}

export function finish(state, now) {
  state.phase = "finished";
  state.endsAt = now;
}

/** Итоги игры: места по счёту, при равенстве выше обманувший больше людей. Кто не сыграл ни разу, в итоги не попадает. */
export function ranking(state) {
  const rows = state.players
    .filter((player) => player.played)
    .map(({ id, name, guest, score: total, fooled }) => ({ id, name, guest, score: total, fooled }))
    .sort((a, b) => b.score - a.score || b.fooled - a.fooled);
  return withPlaces(rows);
}

function withPlaces(rows) {
  let place = 0;
  return rows.map((row, index) => {
    const above = rows[index - 1];
    if (!above || above.score !== row.score || above.fooled !== row.fooled) place = index + 1;
    return { ...row, place };
  });
}

/** Строки для games.results: только участники кубка, места между собой. counts — идёт ли партия в зачёт. */
export function cupResults(state, gamePoints, counts) {
  const members = withPlaces(ranking(state).filter((row) => !row.guest));
  const worth = counts && members.length >= 2;
  return members.map(({ id, name, place, score: total }) => ({ id, name, place, score: total, points: worth ? gamePoints[place - 1] ?? 0 : 0 }));
}

/** Лучшая ложь вечера: на неё попалось больше всего людей. */
export function bestLie(state) {
  let best = null;
  for (const round of state.rounds) {
    if (!round.scored) continue;
    for (const option of round.options) {
      const count = option.truth ? 0 : believersOf(round, option).length;
      if (count > (best?.count ?? 0)) best = { text: option.text, authors: option.authors, count, question: withName(state, round) };
    }
  }
  return best;
}

/**
 * Что видит один человек (playerId) или телевизор (null). Правда и чужая ложь с автором уходят только при раскрытии:
 * в «Поиске правды» у вариантов нет ничего, что отличает правду.
 */
export function view(state, playerId, now, rules) {
  const me = playerId ? playerOf(state, playerId) : null;
  const round = heroOf(state);
  const playing = ["lie", "pick", "reveal"].includes(state.phase);
  const last = playing && state.phase === "reveal" && round.step === round.steps.length - 1;
  // Пока правда не открыта, счёт показывается прежний: иначе он выдал бы итог вопроса.
  const shownScore = (player) => player.score - (playing && round.scored && !last ? round.gains[player.id] ?? 0 : 0);
  const ready = (player) => {
    if (state.phase === "lobby") return settled(player);
    if (state.phase === "lie") return round.lies[player.id] !== undefined;
    if (state.phase === "pick") return round.picks[player.id] !== undefined;
    return false;
  };
  const waits = (player) => {
    if (state.phase === "lie") return player.id !== round.hero;
    if (state.phase === "pick") return canPick(round, player.id);
    return state.phase === "lobby";
  };
  const reply = {
    phase: state.phase,
    round: state.round,
    rounds: state.rounds.length,
    left: state.phase === "finished" ? 0 : Math.max(0, Math.ceil(state.endsAt - now)),
    total: { lie: rules.lieSeconds, pick: rules.pickSeconds }[state.phase] ?? 0,
    answerLength: rules.answerLength,
    minPlayers: rules.minPlayers,
    hostId: state.hostId,
    players: state.players.map((player) => ({
      id: player.id,
      name: player.name,
      guest: player.guest,
      score: shownScore(player),
      ready: ready(player),
      waits: waits(player) && !player.away,
    })),
    me: me ? { id: me.id, name: me.name, guest: me.guest } : null,
  };
  if (state.phase === "lobby") {
    reply.canStart = state.players.length >= rules.minPlayers && state.players.some((player) => player.truth !== null);
    if (me) {
      const offer = me.offers[me.offer];
      // shown — вопрос, каким его увидят все: отвечать нужно на него, иначе правду выдаст форма («чинил» среди «спит»).
      reply.mine = offer ? { question: offer.own, shown: offer.shown.replaceAll("{name}", me.name), source: offer.source, truth: me.truth, skipped: me.skipped, more: me.offers.length > 1 } : null;
    }
  }
  if (playing) {
    const isHero = me?.id === round.hero;
    reply.question = { text: isHero ? round.own : withName(state, round), source: round.source, hero: round.hero, heroName: nameOf(state, round.hero) };
    if (isHero) reply.truth = round.truth;
    if (me && !isHero) reply.lie = round.lies[me.id] ?? null;
    if (state.phase === "pick") {
      reply.options = round.options.map((option) => ({ id: option.id, text: option.text, own: me ? ownOption(option, me.id) : false }));
      if (me) {
        reply.picked = round.picks[me.id] ?? null;
        reply.canPick = canPick(round, me.id);
      }
    }
    if (state.phase === "reveal") {
      const open = last ? round.options : round.options.filter((option) => round.steps.slice(0, round.step + 1).includes(option.id));
      const item = (option) => ({
        id: option.id,
        text: option.text,
        truth: option.truth,
        authors: option.authors.map((id) => ({ id, name: nameOf(state, id) })),
        believers: believersOf(round, option).map((id) => ({ id, name: nameOf(state, id) })),
        points: option.truth ? rules.points.found : believersOf(round, option).length * rules.points.fooled,
      });
      reply.reveal = {
        current: round.steps[round.step],
        last,
        items: open.map(item).sort((a, b) => Number(b.truth) - Number(a.truth) || b.believers.length - a.believers.length || a.id - b.id),
        // Варианты без ответа, правда это или ложь: телевизор держит их на экране до конца раскрытия.
        options: round.options.map((option) => ({ id: option.id, text: option.text })),
      };
      if (last && round.scored && me) {
        reply.gain = { points: round.gains[me.id] ?? 0, found: round.picks[me.id] === truthOf(round).id, picked: round.picks[me.id] ?? null };
      }
    }
  }
  if (state.phase === "finished") {
    const best = bestLie(state);
    reply.results = ranking(state);
    reply.bestLie = best ? { ...best, authors: best.authors.map((id) => nameOf(state, id)) } : null;
    reply.next = state.next;
  }
  return reply;
}

/** Стереть человека: имя, правду и ложь. Очки и места остаются. */
export function forgetPlayer(state, playerId, goneName) {
  const player = playerOf(state, playerId);
  if (!player) return false;
  Object.assign(player, { name: goneName, truth: null, skipped: true, offers: [], away: true });
  for (const round of state.rounds) {
    if (round.lies[playerId] !== undefined) round.lies[playerId] = "…";
    if (round.hero === playerId) Object.assign(round, { truth: "…", own: "…", shown: "…" });
    for (const option of round.options) {
      if (option.authors.includes(playerId) || (option.truth && round.hero === playerId)) option.text = "…";
    }
  }
  return true;
}

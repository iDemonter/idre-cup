// «Тайные задания»: раздача на день и ход вечерней игры без базы и без сети. Устройство — как у «Блефа» (bluff.js):
// состояние — обычный объект (games.state), время — секунды с 1970, advance() переводит игру вперёд по часам сервера.
// Кто что видит, решает только view(): автор задания уходит на телефоны и телевизор не раньше раскрытия.

import { BluffError, shuffle } from "./bluff.js";

const fail = (status, code, message) => {
  throw new BluffError(status, code, message);
};

// --- Утро: кому какое задание.

const ON_THE_HILL = ["lift", "queue"]; // эти задания не выполнить, если названный не катается

/** Текст с именем. Имя только в именительном падеже: склонять его сервер не умеет. */
export const missionText = (template, name) => template.replaceAll("{name}", () => name);

/** Задания по порядку выдачи: сначала не бывшие в кубке, потом самые давние; среди равных — случайно. history — номера по дням. */
function inTurn(tasks, history) {
  const last = new Map();
  history.forEach((ids, index) => ids.forEach((id) => last.set(id, index)));
  return shuffle(tasks).sort((a, b) => (last.get(a.id) ?? -1) - (last.get(b.id) ?? -1));
}

/**
 * Раздать задания. people — весь состав кубка, receivers — кому есть куда прислать.
 * Имена идут по кругу случайного порядка: каждого называют не больше одного раза, себя — никогда.
 */
export function deal({ people, receivers, tasks, history = [] }) {
  const circle = shuffle(people);
  const pool = inTurn(tasks, history);
  const able = new Set(receivers);
  return circle
    .map((author, index) => ({ author, target: circle[(index + 1) % circle.length] }))
    .filter((item) => able.has(item.author))
    .map((item, index) => ({ ...item, task: pool[index % pool.length].id }));
}

/** Другое имя для задания: кого сегодня называли реже. avoid — кого лучше не брать. null, если назвать некого. */
export function otherTarget({ author, avoid = null, people, named }) {
  const others = people.filter((id) => id !== author);
  const pool = others.some((id) => id !== avoid) ? others.filter((id) => id !== avoid) : others;
  const count = (id) => named.filter((item) => item === id).length;
  return shuffle(pool).sort((a, b) => count(a) - count(b))[0] ?? null;
}

/** Замена: другое место, а после подъёмника и очереди — кафе или домик. today — номера, которые сегодня уже у кого-то есть. */
export function otherTask({ current, tasks, history = [], today = [] }) {
  const old = tasks.find((task) => task.id === current);
  const fits = (task) => (ON_THE_HILL.includes(old?.place) ? !ON_THE_HILL.includes(task.place) : task.place !== old?.place);
  const free = tasks.filter((task) => fits(task) && !today.includes(task.id));
  return inTurn(free.length > 0 ? free : tasks.filter((task) => task.id !== current), history)[0].id;
}

// --- Вечер.

const sameName = (a, b) => a.toLocaleLowerCase("ru").replace(/ё/g, "е").trim() === b.toLocaleLowerCase("ru").replace(/ё/g, "е").trim();

export const playerOf = (state, id) => state.players.find((player) => player.id === id) ?? null;
const roundOf = (state) => state.rounds[state.round] ?? null;
const nameOf = (state, id) => state.names[id] ?? playerOf(state, id)?.name ?? "?";
/** Задание с нынешним именем; у стёртого вместо текста многоточие. */
const textOf = (state, item) => missionText(item.text, nameOf(state, item.target));

export function createState({ hostId, now, rules }) {
  // names — имена названных в заданиях: их самих в игре может не быть.
  return { phase: "lobby", round: -1, endsAt: now + rules.lobbyMinutes * 60, hostId, players: [], names: {}, authors: [], rounds: [], failed: [] };
}

/** Войти в игру. Повторный вход ничего не меняет. */
export function join(state, { id, name, guest, keyHash = null }, rules) {
  const known = playerOf(state, id);
  if (known) return known;
  if (state.phase === "finished") fail(409, "game_closed", "Игра закончилась");
  if (state.players.length >= rules.maxPlayers) fail(409, "game_full", `В игре уже ${rules.maxPlayers} человек`);
  if (state.players.some((player) => sameName(player.name, name))) fail(409, "name_taken", "Это имя уже занято, выберите другое");
  const player = { id, name, guest, keyHash, score: 0, away: false, played: false };
  state.players.push(player);
  return player;
}

/** missions — задания дня: { author, target, targetName, text, done }. В игру идут задания только вошедших. */
export function start(state, missions, now, rules) {
  if (state.phase !== "lobby") fail(409, "round_closed", "Игра уже началась");
  if (state.players.length < rules.minPlayers) fail(409, "few_players", `Нужно хотя бы ${rules.minPlayers} игрока`);
  const mine = missions.filter((mission) => playerOf(state, mission.author));
  const done = mine.filter((mission) => mission.done);
  if (done.length === 0) fail(409, "no_done", "Среди вошедших никто не отметил задание выполненным");
  for (const mission of mine) state.names[mission.target] = mission.targetName;
  // По алфавиту: в порядке раздачи автор стоял бы прямо перед тем, кого называет, и список выдавал бы его.
  state.authors = mine.map((mission) => mission.author).sort((a, b) => nameOf(state, a).localeCompare(nameOf(state, b), "ru"));
  const bare = ({ author, target, text }) => ({ author, target, text });
  state.rounds = shuffle(done).map((mission) => ({ ...bare(mission), picks: {}, gains: {} }));
  state.failed = shuffle(mine.filter((mission) => !mission.done)).map(bare);
  openRound(state, 0, now, rules);
}

function openRound(state, index, at, rules) {
  if (index >= state.rounds.length) {
    state.phase = "finished";
    state.endsAt = at;
    return;
  }
  state.round = index;
  state.phase = "guess";
  state.endsAt = at + rules.guessSeconds;
}

/** Из кого выбирает этот игрок; для телевизора (null) — все, кроме названного. */
const candidates = (state, round, playerId) => state.authors.filter((id) => id !== round.target && id !== playerId);
/** Из одного человека выбирать нечего. Для автора условие то же, что для других: оно его не выдаёт. */
const canPick = (state, round, playerId) => candidates(state, round, playerId).length >= 2;

export function setPick(state, playerId, { round: index, person }) {
  const round = roundOf(state);
  if (state.phase !== "guess" || index !== state.round) fail(409, "round_closed", "Время вышло");
  if (person === playerId) fail(409, "own_answer", "Себя выбрать нельзя");
  if (person === round.target) fail(409, "named_answer", "Того, кто назван в задании, выбрать нельзя");
  if (!candidates(state, round, playerId).includes(person)) fail(400, "bad_answer", "Нет такого варианта");
  if (!canPick(state, round, playerId)) fail(409, "hero_waits", "Выбирать здесь не из чего");
  round.picks[playerId] = person;
  const player = playerOf(state, playerId);
  player.away = false;
  player.played = true;
}

/** Голоса, которые считаются: без автора. */
const votersOf = (round) => Object.keys(round.picks).filter((id) => id !== round.author);
const guessedOf = (round) => votersOf(round).filter((id) => round.picks[id] === round.author);

function addPoints(state, round, sign) {
  for (const [id, points] of Object.entries(round.gains)) {
    const player = playerOf(state, id);
    if (player) player.score += sign * points;
  }
}

function openReveal(state, at, rules) {
  const round = roundOf(state);
  for (const player of state.players) {
    // Кто не выбрал никого, того дальше не ждут, пока он не ответит сам.
    if (canPick(state, round, player.id) && !round.picks[player.id]) player.away = true;
  }
  const guessed = guessedOf(round);
  const secret = guessed.length === 0 && votersOf(round).length > 0;
  round.gains = { [round.author]: rules.points.done + (secret ? rules.points.secret : 0) };
  for (const id of guessed) round.gains[id] = rules.points.guessed;
  addPoints(state, round, 1);
  const author = playerOf(state, round.author);
  if (author) author.played = true;
  state.phase = "reveal";
  state.endsAt = at + rules.revealSeconds;
}

/** Все, кого ждём, выбрали. Ушедших не ждут; если ушли все, время идёт до конца. */
function everyoneIn(state) {
  const round = roundOf(state);
  const able = state.players.filter((player) => canPick(state, round, player.id));
  if (able.length === 0) return true;
  const waited = able.filter((player) => !player.away);
  return waited.length > 0 && waited.every((player) => round.picks[player.id] !== undefined);
}

/** Переводит игру вперёд: вышло время или ответили все. Возвращает true, если что-то изменилось. */
export function advance(state, now, rules) {
  let changed = false;
  while (state.phase !== "finished") {
    const late = now >= state.endsAt;
    // Пропущенное время отсчитывается от конца фазы, а не от момента запроса.
    const at = late ? state.endsAt : now;
    if (state.phase === "lobby") {
      if (!late) break;
      state.phase = "finished";
    } else if (state.phase === "guess") {
      if (!late && !everyoneIn(state)) break;
      openReveal(state, at, rules);
    } else {
      if (!late) break;
      openRound(state, state.round + 1, at, rules);
    }
    changed = true;
  }
  return changed;
}

/** «Дальше» ведущего: закрыть голосование раньше времени или перейти к следующему заданию. */
export function skip(state, now, rules) {
  if (state.phase === "lobby") fail(409, "round_closed", "Игра ещё не началась");
  if (state.phase === "finished") fail(409, "game_closed", "Игра закончилась");
  if (state.phase === "guess") openReveal(state, now, rules);
  else openRound(state, state.round + 1, now, rules);
}

/** «Не засчитать»: за столом решили, что задания не было. Очки снимаются, задание уходит к невыполненным. */
export function reject(state, now, rules) {
  if (state.phase !== "reveal") fail(409, "round_closed", "Не засчитать можно, когда автор уже открыт");
  const round = roundOf(state);
  addPoints(state, round, -1);
  round.gains = {};
  state.failed.push({ author: round.author, target: round.target, text: round.text });
  openRound(state, state.round + 1, now, rules);
}

export function finish(state, now) {
  state.phase = "finished";
  state.endsAt = now;
}

function withPlaces(rows) {
  let place = 0;
  return rows.map((row, index) => {
    if (index === 0 || rows[index - 1].score !== row.score) place = index + 1;
    return { ...row, place };
  });
}

/** Итоги игры. Кто ни разу не голосовал и чьё задание не показали, в итоги не попадает. */
export function ranking(state) {
  const rows = state.players.filter((player) => player.played).map(({ id, name, guest, score }) => ({ id, name, guest, score }));
  return withPlaces(rows.sort((a, b) => b.score - a.score));
}

/** Строки для games.results: только участники кубка, места между собой. */
export function cupResults(state, gamePoints) {
  const members = withPlaces(ranking(state).filter((row) => !row.guest));
  const worth = members.length >= 2;
  return members.map(({ id, name, place, score }) => ({ id, name, place, score, points: worth ? gamePoints[place - 1] ?? 0 : 0 }));
}

/** Игра дошла до заданий: сегодня второй уже не будет. */
export const hasBegun = (state) => state.round >= 0;

/** Что видит один человек (playerId) или телевизор (null). */
export function view(state, playerId, now, rules) {
  const me = playerId ? playerOf(state, playerId) : null;
  const round = roundOf(state);
  const guessing = state.phase === "guess";
  const person = (id) => ({ id, name: nameOf(state, id) });
  const reply = {
    phase: state.phase,
    round: state.round,
    rounds: state.rounds.length,
    left: state.phase === "finished" ? 0 : Math.max(0, Math.ceil(state.endsAt - now)),
    total: guessing ? rules.guessSeconds : 0,
    minPlayers: rules.minPlayers,
    hostId: state.hostId,
    players: state.players.map((player) => ({
      id: player.id,
      name: player.name,
      guest: player.guest,
      score: player.score,
      ready: guessing && round.picks[player.id] !== undefined,
      waits: guessing && !player.away && canPick(state, round, player.id),
    })),
    me: me ? { id: me.id, name: me.name, guest: me.guest } : null,
  };
  if (guessing || state.phase === "reveal") reply.text = textOf(state, round);
  if (guessing) {
    reply.people = candidates(state, round, me?.id).map(person);
    if (me) {
      reply.picked = round.picks[me.id] ?? null;
      reply.canPick = canPick(state, round, me.id);
    }
  }
  if (state.phase === "reveal") {
    reply.reveal = {
      author: person(round.author),
      points: round.gains[round.author] ?? 0,
      guessed: guessedOf(round).map(person),
      // Из скольких: все, кто мог угадать, кроме автора.
      voters: state.players.filter((player) => player.id !== round.author && canPick(state, round, player.id)).length,
    };
    if (me) reply.gain = { points: round.gains[me.id] ?? 0 };
  }
  if (state.phase === "finished") {
    reply.results = ranking(state);
    // Игру закрыли раньше: задания, до которых не дошли, остаются тайной.
    reply.failed = hasBegun(state) ? state.failed.map((item) => ({ text: textOf(state, item), author: person(item.author) })) : [];
  }
  return reply;
}

/** Стереть человека: имя и его задания. Очки и места остаются. */
export function forgetPlayer(state, playerId, goneName) {
  const player = playerOf(state, playerId);
  const named = state.names[playerId] !== undefined;
  if (!player && !named) return false;
  if (player) Object.assign(player, { name: goneName, away: true });
  if (named) state.names[playerId] = goneName;
  // До его задания ещё не дошли — его не будет; показанное остаётся в счёте без текста.
  state.rounds = state.rounds.filter((round, index) => index <= state.round || round.author !== playerId);
  state.authors = state.authors.filter((id) => id !== playerId);
  for (const round of state.rounds) if (round.author === playerId) round.text = "…";
  state.failed = state.failed.filter((item) => item.author !== playerId);
  return true;
}

// Механики «кататься вместе»: паровоз, ставки зрителей на дуэль, антипризы вечера.
// Чистые функции без базы: все числа приходят из config/rules.json.

/**
 * Паровозы дня: трое и больше стартовали на одной трассе с разницей не больше окна.
 * Окно считается от первого старта в составе. Один участник в составе учитывается один раз.
 * @param {{id:string, number:number, start:number}[]} starts пройденные трассы всех участников за день
 * @param {{startWindowSeconds:number, minRiders:number, points:number[]}} rules
 * @returns {{number:number, start:number, ids:string[], points:number}[]} составы по времени
 */
export function findTrains(starts, rules) {
  const byTrail = new Map();
  for (const run of starts) {
    if (!byTrail.has(run.number)) byTrail.set(run.number, []);
    byTrail.get(run.number).push(run);
  }
  const trains = [];
  for (const [number, runs] of byTrail) {
    runs.sort((a, b) => a.start - b.start);
    let index = 0;
    while (index < runs.length) {
      const first = runs[index];
      let end = index;
      const ids = [];
      while (end < runs.length && runs[end].start - first.start <= rules.startWindowSeconds) {
        if (!ids.includes(runs[end].id)) ids.push(runs[end].id);
        end += 1;
      }
      if (ids.length >= rules.minRiders) {
        trains.push({ number, start: first.start, ids, points: trainPoints(ids.length, rules) });
        index = end;
      } else {
        index += 1;
      }
    }
  }
  return trains.sort((a, b) => a.start - b.start || a.number - b.number);
}

/** Очки каждому в составе: таблица по числу участников сверх минимума, дальше последнее значение. */
export function trainPoints(size, rules) {
  if (size < rules.minRiders || rules.points.length === 0) return 0;
  return rules.points[Math.min(size - rules.minRiders, rules.points.length - 1)];
}

/**
 * Очки паровозов по участникам с дневными пределами: на одной трассе в зачёт идёт один состав
 * (самый длинный), всего за день не больше perDayLimit — берутся самые дорогие.
 * @returns {Map<string, {points:number, count:number}>}
 */
export function trainScores(trains, rules) {
  const mine = new Map();
  for (const train of trains) {
    for (const id of train.ids) {
      if (!mine.has(id)) mine.set(id, []);
      mine.get(id).push(train);
    }
  }
  const result = new Map();
  for (const [id, list] of mine) {
    const better = (a, b) => b.points - a.points || a.start - b.start;
    const counted = [];
    const used = new Map();
    for (const train of [...list].sort(better)) {
      const taken = used.get(train.number) ?? 0;
      if (taken >= rules.perTrailPerDay || counted.length >= rules.perDayLimit) continue;
      used.set(train.number, taken + 1);
      counted.push(train);
    }
    result.set(id, { points: counted.reduce((sum, train) => sum + train.points, 0), count: counted.length });
  }
  return result;
}

/**
 * Очки ставок зрителей: угадал победителя дуэли — плюс ставка, не угадал — минус. Ничья ставки возвращает.
 * @param {{participantId:string, pickId:string, winnerId:string|null, stake:number}[]} bets ставки на законченные дуэли
 * @returns {Map<string, {points:number, won:number, lost:number}>}
 */
export function betScores(bets) {
  const result = new Map();
  for (const bet of bets) {
    if (!bet.winnerId) continue;
    const row = result.get(bet.participantId) ?? { points: 0, won: 0, lost: 0 };
    if (bet.pickId === bet.winnerId) {
      row.points += bet.stake;
      row.won += 1;
    } else {
      row.points -= bet.stake;
      row.lost += 1;
    }
    result.set(bet.participantId, row);
  }
  return result;
}

const EARTH = 6_371_000;
function distance(a, b) {
  const lat = ((a.lat + b.lat) / 2) * (Math.PI / 180);
  const x = (b.lon - a.lon) * (Math.PI / 180) * Math.cos(lat);
  const y = (b.lat - a.lat) * (Math.PI / 180);
  return Math.hypot(x, y) * EARTH;
}

/** Самый долгий перерыв между первым и последним спуском: стоял на месте или запись молчала. Секунды. */
export function longestBreak(points, from, to, movingSpeed) {
  let longest = 0;
  let stillFrom = null;
  let previous = null;
  for (const point of points) {
    if (point.t < from || point.t > to) continue;
    if (previous) {
      const dt = point.t - previous.t;
      const speed = point.speed >= 0 ? point.speed : dt > 0 ? distance(previous, point) / dt : 0;
      // Разрыв в записи дольше минуты — тоже перерыв: телефон убрали или запись поставили на паузу.
      const moving = speed >= movingSpeed && dt <= 60;
      if (moving) {
        if (stillFrom !== null) longest = Math.max(longest, previous.t - stillFrom);
        stillFrom = null;
      } else if (stillFrom === null) {
        stillFrom = previous.t;
      }
    }
    previous = point;
  }
  if (stillFrom !== null && previous) longest = Math.max(longest, previous.t - stillFrom);
  return longest;
}

/** Среднее расстояние до остальных по минутам, когда на склоне одновременно были он и хотя бы двое других. Метры или null. */
export function apartness(rider, others, sampleSeconds, minSamples) {
  const bucket = (points) => {
    const map = new Map();
    for (const point of points) {
      const key = Math.floor(point.t / sampleSeconds);
      if (!map.has(key)) map.set(key, point);
    }
    return map;
  };
  const mine = bucket(rider.points);
  const theirs = others.map((other) => bucket(other.points));
  let sum = 0;
  let count = 0;
  for (const [key, point] of mine) {
    const near = theirs.map((map) => map.get(key)).filter(Boolean);
    if (near.length < 2) continue;
    const center = {
      lat: near.reduce((total, item) => total + item.lat, 0) / near.length,
      lon: near.reduce((total, item) => total + item.lon, 0) / near.length,
    };
    sum += distance(point, center);
    count += 1;
  }
  return count >= minSamples ? sum / count : null;
}

/**
 * Антипризы вечера: шуточные награды по трекам дня, очков не дают. Нужны, чтобы назвали каждого:
 * один человек получает не больше одного антиприза, пока есть катавшиеся без него.
 * @param {{id:string, name:string, kid?:boolean, firstLift:number|null, firstRun:number|null, lastRun:number|null,
 *          topSpeed:number, trails:number, points:{t:number, lat:number, lon:number, speed:number}[]}[]} riders
 *        только те, у кого сегодня были спуски
 * @param {{kinds:string[], touristMinMinutes:number, lostMinRiders:number, sampleSeconds:number, lostMinSamples:number,
 *          collectorMinTrails:number}} rules
 * @param {number} movingSpeed порог движения из track.movingSpeed
 * @returns {{kind:string, id:string, name:string, value:number}[]}
 */
export function antiprizes(riders, rules, movingSpeed) {
  const byName = (a, b) => a.name.localeCompare(b.name, "ru");
  const grown = riders.filter((rider) => !rider.kid);
  const ranked = (values, direction) =>
    values
      .filter((entry) => entry.value !== null && Number.isFinite(entry.value))
      .sort((a, b) => direction * (a.value - b.value) || byName(a, b));
  const rankings = {
    // Жаворонок: раньше всех на склоне — первый подъём или, если он не записан, первый спуск.
    lark: () =>
      ranked(
        riders.map((rider) => {
          const starts = [rider.firstLift, rider.firstRun].filter((value) => value !== null && value !== undefined);
          return { ...rider, value: starts.length > 0 ? Math.min(...starts) : null };
        }),
        1,
      ),
    // Последний герой: позже всех закончил последний спуск.
    lastHero: () => ranked(riders.map((rider) => ({ ...rider, value: rider.lastRun })), -1),
    // Турист: самый долгий перерыв в середине дня, минуты.
    tourist: () =>
      ranked(
        riders.map((rider) => {
          const seconds = rider.firstRun && rider.lastRun ? longestBreak(rider.points, rider.firstRun, rider.lastRun, movingSpeed) : 0;
          return { ...rider, value: seconds >= rules.touristMinMinutes * 60 ? Math.round(seconds / 60) : null };
        }),
        -1,
      ),
    // Потеряшка: в среднем дальше всех от остальных, метры.
    lost: () =>
      riders.length < rules.lostMinRiders
        ? []
        : ranked(
            riders.map((rider) => {
              const meters = apartness(rider, riders.filter((other) => other.id !== rider.id), rules.sampleSeconds, rules.lostMinSamples);
              return { ...rider, value: meters === null ? null : Math.round(meters) };
            }),
            -1,
          ),
    // Коллекционер: больше всех разных зачётных трасс за день.
    collector: () => ranked(riders.map((rider) => ({ ...rider, value: rider.trails >= rules.collectorMinTrails ? rider.trails : null })), -1),
    // Тихоход: самая скромная максимальная скорость дня, м/с. Нужны хотя бы двое, иначе сравнивать не с кем.
    // Детям не даётся: насмешка за медленную езду — тоже подталкивание.
    slow: () => (grown.length < 2 ? [] : ranked(grown.map((rider) => ({ ...rider, value: rider.topSpeed > 0 ? rider.topSpeed : null })), 1)),
  };

  const count = new Map();
  const given = new Map();
  const waiting = [];
  const give = (kind, entry) => {
    count.set(entry.id, (count.get(entry.id) ?? 0) + 1);
    given.set(kind, entry);
  };
  for (const kind of rules.kinds) {
    const ranking = rankings[kind]?.() ?? [];
    if (ranking.length === 0) continue;
    const pick = ranking.find((entry) => !count.has(entry.id));
    if (pick) give(kind, pick);
    else waiting.push([kind, ranking]);
  }
  // Второй антиприз одному человеку — только когда антиприз уже есть у каждого катавшегося.
  // Оставшиеся раздаём тем, у кого их меньше, чтобы все не достались одному.
  if (riders.every((rider) => count.has(rider.id))) {
    for (const [kind, ranking] of waiting) {
      const fewest = Math.min(...ranking.map((entry) => count.get(entry.id) ?? 0));
      give(kind, ranking.find((entry) => (count.get(entry.id) ?? 0) === fewest));
    }
  }
  return rules.kinds
    .filter((kind) => given.has(kind))
    .map((kind) => {
      const entry = given.get(kind);
      return { kind, id: entry.id, name: entry.name, value: entry.value };
    });
}

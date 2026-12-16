// Разбор трека на спуски и подъёмы. Тот же алгоритм, что в приложении
// (app/IdreCup/TrackAnalyzer.swift): по нему телефон показывает «Мой день», а сервер считает очки.
//
// Точка: { t: секунды с 1970, lat, lon, alt: м, speed: м/с (меньше нуля = неизвестна) }.

/** Расстояние по земле между двумя точками, м. */
export function meters(a, b) {
  const north = (b.lat - a.lat) * 111_320;
  const east = (b.lon - a.lon) * 111_320 * Math.cos((a.lat * Math.PI) / 180);
  return Math.hypot(north, east);
}

/** Пороги по умолчанию. Сервер подставляет значения из config/rules.json. */
export const standardRules = {
  holdSeconds: 3,
  reversal: 10,
  minVertical: 20,
  gap: 120,
  movingSpeed: 1.5,
};

/** Что не похоже на катание. Одинаково в приложении и на сервере. */
const sanity = {
  // Машина: столько секунд подряд быстро в горку или очень быстро по ровному. На лыжах так не выйдет.
  carSeconds: 30,
  climbSpeed: 8,
  climbRise: 4,
  // Круче дороги не бывают: если весь быстрый кусок в среднем круче, это трасса или канатная дорога.
  roadGrade: 0.18,
  flatSpeed: 12,
  // Поездка кончилась, если столько секунд никто не двигался быстрее шага.
  parkedSeconds: 60,
  walkSpeed: 2.5,
  // Положе и быстрее этого на лыжах вниз не едут: трение.
  coastGrade: 0.05,
  coastSpeed: 8,
  // Спуск и подъём занимают место: в домике высота плывёт, а человек сидит.
  clearExtent: 200,
  minExtent: 60,
  minProgress: 0.6,
  // Быстрее этого по вертикали не бывает: сбой датчика, м/с.
  maxSink: 15,
};

/** Высота точек. Ровно 0 — телефон её не знает: берём последнюю известную. */
function knownAltitudes(points) {
  let last = points.find((point) => point.alt !== 0)?.alt ?? 0;
  return Float64Array.from(points, (point) => {
    if (point.alt !== 0) last = point.alt;
    return last;
  });
}

/** Где ехали на машине (или автобусе): 1 у каждой такой точки. */
function vehicleMask(points, speed, height, step, breakBefore) {
  const count = points.length;
  const mask = new Uint8Array(count);
  // Уклон каждого быстрого куска целиком, от одной медленной точки до другой.
  const steep = new Uint8Array(count);
  for (let i = 0; i < count; i += 1) {
    if (speed[i] < sanity.climbSpeed) continue;
    let end = i;
    let length = 0;
    while (end + 1 < count && !breakBefore[end + 1] && speed[end + 1] >= sanity.climbSpeed) length += step[++end];
    if (Math.abs(height[end] - height[i]) > length * sanity.roadGrade) steep.fill(1, i, end + 1);
    i = end;
  }

  let slow = -1; // последняя точка медленнее climbSpeed или разрыв
  let cruise = -1; // то же для flatSpeed
  let from = 0;
  let found = false;
  for (let i = 0; i < count; i += 1) {
    if (breakBefore[i]) {
      slow = i - 1;
      cruise = i - 1;
    }
    if (speed[i] < sanity.climbSpeed) slow = i;
    if (speed[i] < sanity.flatSpeed) cruise = i;
    // Окно: самое короткое, в котором набралось carSeconds.
    while (from + 1 < i && points[i].t - points[from + 1].t >= sanity.carSeconds) {
      from += 1;
    }
    if (points[i].t - points[from].t < sanity.carSeconds || slow >= from || steep[i]) continue;
    const rise = height[i] - height[from];
    if (rise < sanity.climbRise && !(cruise < from && rise >= 0)) continue;
    found = true;
    for (let k = i; k >= from && !mask[k]; k -= 1) mask[k] = 1;
  }
  if (!found) return mask;

  // Вся поездка целиком: в обе стороны, пока не постояли.
  const spread = (start, end, move) => {
    let active = false;
    let lastFast = 0;
    for (let i = start; i !== end; i += move) {
      if (mask[i]) {
        active = true;
        lastFast = points[i].t;
        continue;
      }
      if (!active) continue;
      if (speed[i] > sanity.walkSpeed) lastFast = points[i].t;
      if (Math.abs(points[i].t - lastFast) > sanity.parkedSeconds) active = false;
      else mask[i] = 1;
    }
  };
  spread(0, count, 1);
  spread(count - 1, -1, -1);
  return mask;
}

/** Похож ли участок на спуск или подъём, а не на домик, сбой датчика или спокойную дорогу вниз. */
function plausible(points, first, last, change, distance) {
  const seconds = points[last].t - points[first].t;
  if (seconds <= 0 || Math.abs(change) / seconds > sanity.maxSink) return false;
  let extent = 0;
  for (let i = first; i <= last; i += 1) extent = Math.max(extent, meters(points[first], points[i]));
  if (extent < sanity.clearExtent && (extent < sanity.minExtent || extent / seconds < sanity.minProgress)) return false;
  return !(change < 0 && -change < distance * sanity.coastGrade && distance / seconds >= sanity.coastSpeed);
}

/**
 * @param {{t:number,lat:number,lon:number,alt:number,speed:number}[]} points по возрастанию времени
 * @returns {{topSpeed:number, vertical:number, runs:number, runDistance:number,
 *            totalDistance:number, movingTime:number, pointCount:number, segments:object[]}}
 */
export function analyze(points, rules = standardRules) {
  const stats = {
    topSpeed: 0,
    vertical: 0,
    runs: 0,
    runDistance: 0,
    totalDistance: 0,
    movingTime: 0,
    pointCount: points.length,
    segments: [],
  };
  const count = points.length;
  if (count < 2) return stats;

  // Шаг от предыдущей точки, скорость, разрывы записи.
  const step = new Float64Array(count);
  const speed = new Float64Array(count);
  const breakBefore = new Uint8Array(count);
  speed[0] = Math.max(points[0].speed, 0);
  for (let i = 1; i < count; i += 1) {
    const seconds = points[i].t - points[i - 1].t;
    if (seconds <= 0 || seconds > rules.gap) {
      breakBefore[i] = 1;
      speed[i] = Math.max(points[i].speed, 0);
      continue;
    }
    const moved = meters(points[i - 1], points[i]);
    step[i] = moved;
    speed[i] = points[i].speed >= 0 ? points[i].speed : moved / seconds;
  }

  // Сглаженная высота: среднее по соседним точкам в пределах 10 секунд.
  const altitude = knownAltitudes(points);
  const height = new Float64Array(count);
  for (let i = 0; i < count; i += 1) {
    let sum = 0;
    let used = 0;
    for (let near = Math.max(0, i - 4); near <= Math.min(count - 1, i + 4); near += 1) {
      if (Math.abs(points[near].t - points[i].t) <= 10) {
        sum += altitude[near];
        used += 1;
      }
    }
    height[i] = sum / Math.max(used, 1);
  }

  // Дорога на машине в путь и время дня не входит.
  const mask = vehicleMask(points, speed, height, step, breakBefore);
  for (let i = 1; i < count; i += 1) {
    if (mask[i] !== mask[i - 1]) breakBefore[i] = 1;
    if (breakBefore[i] || mask[i]) continue;
    stats.totalDistance += step[i];
    if (speed[i] >= rules.movingSpeed) stats.movingTime += points[i].t - points[i - 1].t;
  }

  // Развороты высоты. Каждый непрерывный кусок записи даёт свою цепочку.
  const chains = [];
  let chain = [0];
  let direction = 0;
  let extreme = 0;
  for (let i = 1; i < count; i += 1) {
    if (breakBefore[i]) {
      if (chain.at(-1) !== extreme) chain.push(extreme);
      if (chain.at(-1) !== i - 1) chain.push(i - 1);
      chains.push(chain);
      chain = [i];
      direction = 0;
      extreme = i;
      continue;
    }
    if (direction === 0) {
      if (height[i] >= height[extreme] + rules.reversal) {
        direction = 1;
        extreme = i;
      } else if (height[i] <= height[extreme] - rules.reversal) {
        direction = -1;
        extreme = i;
      }
    } else if (direction === 1) {
      if (height[i] > height[extreme]) {
        extreme = i;
      } else if (height[i] <= height[extreme] - rules.reversal) {
        chain.push(extreme);
        direction = -1;
        extreme = i;
      }
    } else if (height[i] < height[extreme]) {
      extreme = i;
    } else if (height[i] >= height[extreme] + rules.reversal) {
      chain.push(extreme);
      direction = 1;
      extreme = i;
    }
  }
  if (chain.at(-1) !== extreme) chain.push(extreme);
  if (chain.at(-1) !== count - 1) chain.push(count - 1);
  chains.push(chain);

  // Участки между разворотами.
  for (const pivots of chains) {
    if (mask[pivots[0]]) continue;
    for (let position = 1; position < pivots.length; position += 1) {
      const from = pivots[position - 1];
      const to = pivots[position];
      if (to <= from) continue;
      const change = height[to] - height[from];
      if (Math.abs(change) < rules.minVertical) continue;

      // Стояние в начале и в конце участка в него не входит.
      let first = from;
      let last = to;
      while (first < last && speed[first + 1] < rules.movingSpeed) first += 1;
      while (last > first && speed[last] < rules.movingSpeed) last -= 1;
      if (last <= first) continue;

      let distance = 0;
      for (let i = first + 1; i <= last; i += 1) distance += step[i];
      if (!plausible(points, first, last, change, distance)) continue;
      stats.segments.push({
        kind: change < 0 ? "run" : "lift",
        start: points[first].t,
        end: points[last].t,
        vertical: Math.abs(change),
        distance,
        topSpeed: heldSpeed(speed, points, first, last, rules.holdSeconds),
      });
    }
  }

  for (const segment of stats.segments) {
    if (segment.kind !== "run") continue;
    stats.runs += 1;
    stats.vertical += segment.vertical;
    stats.runDistance += segment.distance;
    stats.topSpeed = Math.max(stats.topSpeed, segment.topSpeed);
  }
  return stats;
}

/** Наибольшая скорость, которая держалась не меньше hold секунд подряд. */
function heldSpeed(speed, points, from, to, hold) {
  let best = 0;
  let end = from;
  for (let start = from; start <= to; start += 1) {
    if (end < start) end = start;
    while (end < to && points[end].t - points[start].t < hold) end += 1;
    const span = points[end].t - points[start].t;
    if (span < hold) break; // до конца участка осталось меньше hold секунд
    if (span > hold + 3) continue; // дыра в записи, окно не считается
    let lowest = Infinity;
    for (let i = start; i <= end; i += 1) lowest = Math.min(lowest, speed[i]);
    best = Math.max(best, lowest);
  }
  return best;
}

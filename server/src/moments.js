// Странные моменты дня для «Блефа»: долгая остановка, трасса вдвое дольше обычного, крюк в сторону от всех,
// одна и та же трасса много раз подряд. Чистые функции без базы: все пороги приходят из config/rules.json.
//
// У момента два текста. own — вопрос самому человеку, на «вы». shown — тот же вопрос остальным, в настоящем
// времени: прошедшее потребовало бы знать род. {name} подставляется при показе: имя в вопросе не хранится.

import { meters } from "./analyzer.js";

const plural = (count, one, few, many) => {
  const tail = count % 100;
  if (tail >= 11 && tail <= 14) return many;
  if (count % 10 === 1) return one;
  return count % 10 >= 2 && count % 10 <= 4 ? few : many;
};
const minutesText = (count) => `${count} ${plural(count, "минуту", "минуты", "минут")}`;

/** Время вопроса: до пяти минут, точнее человек всё равно не помнит. */
function clock(t, timezone) {
  const rounded = Math.round(t / 300) * 300;
  return new Intl.DateTimeFormat("ru-RU", { timeZone: timezone, hour: "2-digit", minute: "2-digit" }).format(new Date(rounded * 1000));
}

/** Остановки: сколько времени точки держатся рядом с местом, где человек встал. Молчание записи на том же месте — тоже остановка. */
export function findStops(points, { radiusMeters, minMinutes }) {
  const stops = [];
  let index = 0;
  while (index < points.length) {
    const anchor = points[index];
    let last = index;
    while (last + 1 < points.length && meters(anchor, points[last + 1]) <= radiusMeters) last += 1;
    const seconds = points[last].t - anchor.t;
    if (seconds >= minMinutes * 60) {
      stops.push({ start: anchor.t, seconds, lat: anchor.lat, lon: anchor.lon });
      index = last + 1;
    } else {
      index += 1;
    }
  }
  return stops.sort((a, b) => b.seconds - a.seconds);
}

/** Самое долгое время вдали от каждого из остальных. others — точки остальных, у каждого по времени. */
export function findDetour(points, others, { farMeters, minMinutes, sampleSeconds, minOthers }) {
  const buckets = others.map((list) => {
    const map = new Map();
    for (const point of list) map.set(Math.floor(point.t / sampleSeconds), point);
    return map;
  });
  let best = null;
  let current = null;
  let previous = null;
  for (const point of points) {
    const key = Math.floor(point.t / sampleSeconds);
    if (key === previous) continue;
    previous = key;
    const near = buckets.map((map) => map.get(key)).filter(Boolean);
    const alone = near.length >= minOthers && near.every((other) => meters(point, other) >= farMeters);
    if (!alone) {
      current = null;
      continue;
    }
    if (!current || point.t - current.end > sampleSeconds * 3) current = { start: point.t, end: point.t, points: [] };
    current.end = point.t;
    current.points.push(point);
    if (!best || current.end - current.start > best.end - best.start) best = current;
  }
  if (!best || best.end - best.start < minMinutes * 60) return null;
  const middle = best.points[Math.floor(best.points.length / 2)];
  return { start: best.start, seconds: best.end - best.start, lat: middle.lat, lon: middle.lon };
}

/** Самая длинная серия подряд пройденной одной трассы. */
export function longestSeries(trailRuns, minTimes) {
  let best = null;
  let current = null;
  for (const run of [...trailRuns].sort((a, b) => a.start - b.start)) {
    if (current?.number === run.number) current.times += 1;
    else current = { number: run.number, times: 1 };
    if (current.times >= minTimes && (!best || current.times > best.times)) best = { ...current };
  }
  return best;
}

/** Трасса, которую человек ехал намного дольше обычного: обычное — середина всех сегодняшних времён на ней. */
export function slowestPass(mine, everyone, { slowRatio, slowExtraSeconds }) {
  let best = null;
  for (const run of mine) {
    const usual = everyone.filter((other) => other.number === run.number && other !== run).map((other) => other.seconds).sort((a, b) => a - b);
    if (usual.length === 0) continue;
    const middle = usual[Math.floor(usual.length / 2)];
    if (run.seconds < middle * slowRatio || run.seconds - middle < slowExtraSeconds) continue;
    if (!best || run.seconds / middle > best.seconds / best.usual) best = { number: run.number, start: run.start, seconds: run.seconds, usual: middle };
  }
  return best;
}

/**
 * Вопросы о дне одного человека, самые странные первыми.
 * @param {object} day
 *   points: точки человека по времени; trailRuns: его пройденные трассы; from, to: первый и последний спуск;
 *   others: точки остальных; everyone: пройденные трассы всех, вместе с его собственными;
 *   kid: детский профиль — про медленную езду не спрашиваем.
 * @param {(place: {lat:number, lon:number}) => string|null} placeOf название трассы рядом
 * @param {(number: number) => string|null} trailName
 * @returns {{ kind: string, own: string, shown: string }[]}
 */
export function dayMoments(day, { rules, timezone, placeOf, trailName }) {
  const found = [];
  const at = (place) => (place ? `, трасса «${place}»` : "");
  const nearby = (place) => (place ? ` у трассы «${place}»` : "");

  const inside = day.points.filter((point) => point.t >= day.from && point.t <= day.to);
  for (const stop of findStops(inside, rules.stop).slice(0, rules.stop.limit)) {
    const time = clock(stop.start, timezone);
    const long = minutesText(Math.max(5, Math.round(stop.seconds / 300) * 5));
    const place = placeOf(stop);
    found.push({
      kind: "stop",
      own: `В ${time} вы ${long} стояли${place ? nearby(place) : " на одном месте"}. Что вы делали?`,
      shown: `${time}${at(place)}. {name} стоит ${place ? "здесь" : "на одном месте"} ${long}. Что происходит?`,
    });
  }

  const slow = day.kid ? null : slowestPass(day.trailRuns, day.everyone, rules.slow);
  const slowName = slow && trailName(slow.number);
  if (slowName) {
    const time = clock(slow.start, timezone);
    const long = minutesText(Math.max(1, Math.round(slow.seconds / 60)));
    const usual = minutesText(Math.max(1, Math.round(slow.usual / 60)));
    found.push({
      kind: "slow",
      own: `В ${time} вы ехали по трассе «${slowName}» ${long}, хотя обычно на неё уходит ${usual}. Что случилось?`,
      shown: `${time}, трасса «${slowName}». {name} едет по ней ${long}, хотя обычно на неё уходит ${usual}. Что происходит?`,
    });
  }

  const detour = findDetour(day.points, day.others, rules.detour);
  if (detour) {
    const time = clock(detour.start, timezone);
    const place = placeOf(detour);
    found.push({
      kind: "detour",
      own: `В ${time} вы оказались далеко от всех${place ? `,${nearby(place)}` : ""}. Зачем вы туда поехали?`,
      shown: `${time}${at(place)}. {name} катается далеко от всех. Зачем?`,
    });
  }

  const series = longestSeries(day.trailRuns, rules.series.minTimes);
  const seriesName = series && trailName(series.number);
  if (seriesName) {
    const times = `${series.times} ${plural(series.times, "раз", "раза", "раз")}`;
    found.push({
      kind: "series",
      own: `Вы ${times} подряд проехали трассу «${seriesName}». Почему именно её?`,
      shown: `{name} ${times} подряд едет по трассе «${seriesName}». Почему именно по ней?`,
    });
  }
  return found;
}

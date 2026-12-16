// Условия на курортах: открытые лифты и трассы, часы работы, погода и снег с сайтов курортов
// (Idre Fjäll, SkiStar, Ski Stockholm, Edsåsdalen, Flottsbro) и прогноз MET Norway (yr.no).
//
// Готового API у курортов нет: сервер читает их страницы и разбирает текст. Если курорт переделает сайт,
// разбор вернёт пустые поля, а не упадёт: приложение тогда просто не покажет эту часть.

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", aring: "å", Aring: "Å", auml: "ä", Auml: "Ä", ouml: "ö", Ouml: "Ö", eacute: "é", ndash: "–", mdash: "—", deg: "°" };

/** HTML → строки текста: теги и скрипты выкинуты, сущности раскрыты, пустые строки убраны. */
export function htmlLines(html) {
  return html
    .replace(/<(script|style|noscript|svg)[\s\S]*?<\/\1>/gi, "\n")
    .replace(/<[^>]+>/g, "\n")
    .split("\n")
    .map((line) =>
      line
        .replace(/&#x([0-9a-f]+);/gi, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
        .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(Number(dec)))
        .replace(/&([a-z]+);/gi, (all, name) => ENTITIES[name] ?? all)
        .replace(/\s+/g, " ")
        .trim(),
    )
    .filter(Boolean);
}

const num = (text) => {
  const found = String(text ?? "").replace(",", ".").match(/-?\d+(\.\d+)?/);
  return found ? Number(found[0]) : null;
};
const after = (lines, label, from = 0) => {
  const index = lines.indexOf(label, from);
  return index < 0 ? null : lines[index + 1];
};
const STATUS = { "öppen": "open", "stängd": "closed", "öppnar senare": "later", "prognos": "later" };
const statusOf = (line) => STATUS[(line ?? "").toLowerCase()] ?? null;

// --- Часы работы: «09.00-17.00», «Mån–tors 09.00-17.00», «Fre–sön 07.00–19.00».
const DAYS = ["sön", "mån", "tis", "ons", "tor", "fre", "lör"];
// День недели целиком («Tor», «tors», «Torsdag», «Lördagar»), а не начало чужого слова («Torpliften»).
const DAY = "(sön|mån|tis|ons|tor|fre|lör)(?:s|dag|sdag|dagar|sdagar)?";
const DAY_RANGE = new RegExp(`(?:^|[^a-zåäö])${DAY}\s*[-–]\s*${DAY}(?![a-zåäö])`);
const DAY_SINGLE = new RegExp(`^(?:🕘\s*)?${DAY}(?![a-zåäö])`);

/** Дни недели из подписи: «Tor-sön» → [4, 5, 6, 0], «Lördag» → [6]; нет дней — null. */
export function parseDays(text) {
  const line = String(text ?? "").toLowerCase();
  const range = line.match(DAY_RANGE);
  if (range) {
    const [from, to] = [DAYS.indexOf(range[1]), DAYS.indexOf(range[2])];
    const days = [];
    for (let day = from; ; day = (day + 1) % 7) {
      days.push(day);
      if (day === to) break;
    }
    return days;
  }
  const single = line.match(DAY_SINGLE);
  return single ? [DAYS.indexOf(single[1])] : null;
}

export function parseHours(line) {
  const time = String(line ?? "").match(/(\d{1,2})[.:](\d{2})\s*[-–]\s*(\d{1,2})[.:](\d{2})/);
  if (!time) return null;
  const pad = (h, m) => `${String(h).padStart(2, "0")}:${m}`;
  return { opens: pad(time[1], time[2]), closes: pad(time[3], time[4]), days: parseDays(line) };
}

// --- Даты сезона: «18 december-23 januari», «10-17 december», «8 februari-2 maj*».
const MONTHS = ["januari", "februari", "mars", "april", "maj", "juni", "juli", "augusti", "september", "oktober", "november", "december"];
/** Строка целиком — промежуток дат → { from: { month, day }, to: { month, day } } (месяцы с 1), иначе null. */
export function parseDateRange(line) {
  const found = String(line ?? "").toLowerCase().match(/^(\d{1,2})(?:\s+([a-zåäö]+))?\s*[-–]\s*(\d{1,2})\s+([a-zåäö]+)\*?$/);
  if (!found) return null;
  const to = MONTHS.indexOf(found[4]) + 1;
  const from = found[2] ? MONTHS.indexOf(found[2]) + 1 : to;
  if (!to || !from) return null;
  return { from: { month: from, day: Number(found[1]) }, to: { month: to, day: Number(found[3]) } };
}

/** Попадает ли дата { month, day } в промежуток (промежуток может переходить через Новый год). */
export function rangeHas(range, date) {
  const key = (x) => x.month * 100 + x.day;
  const [from, to, at] = [key(range.from), key(range.to), key(date)];
  return from <= to ? at >= from && at <= to : at >= from || at <= to;
}

/** Часы на сегодня (weekday 0 = воскресенье): подходящее правило, иначе правило без дней. */
export function hoursFor(list, weekday) {
  return list.find((hours) => hours.days?.includes(weekday)) ?? list.find((hours) => !hours.days) ?? null;
}

// --- Idre Fjäll: страница «Liftar, backar & spår».
export function parseIdre(lines) {
  const report = lines.indexOf("Driftrapport", lines.indexOf("Driftrapport") + 1);
  const at = report < 0 ? 0 : report;
  const count = (label) => {
    const index = lines.indexOf(label, at);
    return index < 0 ? null : { open: num(lines[index + 1]), total: num(lines[index + 2]) };
  };
  const top = lines.indexOf("Topp", at);
  const valley = lines.indexOf("Dal", top < 0 ? at : top);
  const windAt = lines.indexOf("Vindstyrka & riktning", top);
  // Списки: раздел «Liftar» (буква — название, часы, статус, примечание), за ним «Pister» (номер — название, статус).
  const lifts = [];
  const pistes = [];
  const liftsAt = lines.indexOf("Liftar", at);
  const coded = (text) => text?.match(/^([A-ZÅÄÖ]{1,3}|\d{1,3}) - (.+)$/) ?? null;
  const isEnd = (text) => text === "Webbkameror" || text === "Pister";
  let inPistes = false;
  // Лифт без буквы («Nordtransporten»): строка названия, сразу за ней часы со значком.
  const startsItem = (index) =>
    Boolean(coded(lines[index])) || (!inPistes && /^🕘/.test(lines[index + 1] ?? "") && !statusOf(lines[index]) && !parseHours(lines[index]));
  for (let index = liftsAt < 0 ? lines.length : liftsAt + 1; index < lines.length; index += 1) {
    const line = lines[index];
    if (line === "Webbkameror") break;
    if (line === "Pister") {
      inPistes = true;
      continue;
    }
    if (!startsItem(index)) continue;
    const item = coded(line);
    const hours = [];
    let status = null;
    let comment = null;
    let next = index + 1;
    for (; next < lines.length && next < index + 8; next += 1) {
      const text = lines[next];
      if (isEnd(text) || startsItem(next)) break;
      const parsed = parseHours(text);
      if (parsed && !status) hours.push(parsed);
      else if (statusOf(text)) status ??= statusOf(text);
      else if (status && !comment && !/Skipass/.test(text)) comment = text;
    }
    if (inPistes) {
      if (item) pistes.push({ ref: item[1], name: item[2], status, comment });
    } else {
      // Буквы нет — кодом служит название: приложение ждёт строку.
      lifts.push({ code: item ? item[1] : line, name: item ? item[2] : line, status, hours, comment });
    }
    index = next - 1;
  }
  return {
    pistes: count("Öppna pister"),
    lifts: count("Öppna liftar"),
    snow: {
      piste: num(after(lines, "Snödjup (pist)", at)),
      terrain: num(after(lines, "Snödjup (terräng)", at)),
      fresh: num(after(lines, "Snödjup (nysnö)", at)),
    },
    weather: {
      top: top < 0 ? null : { temp: num(after(lines, "Temperatur", top)), wind: windAt < 0 ? null : num(lines[windAt + 1]), gust: windAt < 0 ? null : num(lines[windAt + 2]), direction: windAt < 0 ? null : lines[windAt + 4] ?? null },
      valley: valley < 0 ? null : { temp: num(after(lines, "Temperatur", valley)) },
    },
    liftList: lifts,
    pisteList: pistes,
  };
}

// --- SkiStar: «SimpleView» одной зоны курорта (Åre by, Högzon, Vemdalsskalet…).
// Счётчик в заголовке («9 av 16 liftar öppna för säsongen») считает открытое за сезон, а не сегодня:
// сегодняшнее состояние — только в списках, поэтому открытые считаем по ним.

/** Лифты или трассы из списка: «Название, код», «код», «Название», статус и (у открытого лифта) часы на сегодня. */
function skistarItems(lines, from, to, key) {
  const items = [];
  const seen = new Set();
  if (from < 0) return items;
  for (let index = from + 1; index < (to < 0 ? lines.length : to); index += 1) {
    const line = lines[index];
    const coded = line.match(/^(.+), (\S+)$/);
    let name;
    let code;
    let at;
    if (coded && lines[index + 1] === coded[2] && lines[index + 2] === coded[1]) [name, code, at] = [coded[1], coded[2], index + 3];
    // Без кода (парки, ковры): «Название,» и ещё раз «Название».
    else if (line.endsWith(",") && lines[index + 1] === line.slice(0, -1)) [name, code, at] = [line.slice(0, -1), null, index + 2];
    else continue;
    const item = { [key]: code ?? (key === "code" ? name : null), name, status: statusOf(lines[at]) };
    if (key === "code") {
      const today = item.status === "closed" ? null : parseHours(lines[at + 1]);
      item.hours = today ? [{ opens: today.opens, closes: today.closes, days: null }] : [];
    }
    // У горки вне сезона статуса нет вовсе: следующая строка — уже другой лифт.
    index = item.status ? at : at - 1;
    // Блок «Avvikelser» наверху повторяет лифты и трассы из списка: второй раз не берём.
    const id = `${code}|${name}`;
    if (seen.has(id)) continue;
    seen.add(id);
    items.push(item);
  }
  return items;
}

/** Сколько открыто по списку; если статусов в списке нет, верим счётчику. */
const tally = (list, header) =>
  list.some((item) => item.status) ? { open: list.filter((item) => item.status === "open").length, total: list.length } : header;

/** Без статуса в списке: счётчик «0 из N» значит, что закрыто всё, «N из N» — что всё открыто. */
const fillStatus = (list, counter) => {
  if (!counter || list.some((item) => item.status)) return list;
  const status = counter.open === 0 ? "closed" : counter.open === counter.total ? "open" : null;
  return list.map((item) => ({ ...item, status }));
};

export function parseSkistar(lines) {
  // У курортов заголовок «9 av 16 liftar öppna för säsongen», у Hammarbybacken просто «4 liftar».
  const liftsAt = lines.findIndex((line) => /liftar öppna|^\d+ liftar$/.test(line));
  const pistesAt = lines.findIndex((line) => /pister öppna|^\d+ pister$/.test(line));
  const hoursAt = lines.findIndex((line) => /^Öppettider/.test(line));
  // «0 / 4», «Öppna liftar just nu» (Hammarbybacken) — счётчик на сейчас, ему верим; «av … för säsongen» — нет.
  const now = (label) => {
    const at = lines.indexOf(label);
    const found = at > 0 ? lines[at - 1].match(/^(\d+)\s*\/\s*(\d+)$/) : null;
    return found ? { open: Number(found[1]), total: Number(found[2]) } : null;
  };
  const liftsNow = now("Öppna liftar just nu");
  const pistesNow = now("Öppna pister just nu");
  const lifts = fillStatus(skistarItems(lines, liftsAt, pistesAt, "code"), liftsNow);
  const pistes = fillStatus(skistarItems(lines, pistesAt, hoursAt, "ref"), pistesNow);

  // Часы. Блок начинается с дат («18 december-23 januari»), дальше пары «подпись» → «время»:
  // «VM8:an (Å22)» → «08:00-16:30», «Tor-sön» → «09:00-15:00», «Mån-ons» → «Stängt».
  // У одного лифта бывают свои даты: «Bergbanan (Å33)», «10 - 17 december», «15:00-22:00».
  const hours = [];
  const ranges = [];
  let season = null;
  if (hoursAt >= 0) {
    let range = null;
    let pending = null;
    for (let index = hoursAt + 1; index < lines.length - 1; index += 1) {
      const line = lines[index];
      if (/säsongens öppettider|^Med reservation/.test(line)) break;
      const next = lines[index + 1];
      const dates = parseDateRange(line);
      const time = parseHours(next);
      if (dates) {
        if (time && pending) {
          hours.push({ ...pending, opens: time.opens, closes: time.closes, days: time.days, range: dates });
          index += 1;
        } else {
          range = dates;
          ranges.push(dates);
          season ??= line;
          pending = null;
        }
        continue;
      }
      // Особые дни («OBS! Julafton») — не правило на каждый день.
      if (/julafton|nyårs/i.test(line)) {
        if (time) index += 1;
        continue;
      }
      const label = { name: line.replace(/\s*\(.*$/, "").replace(/\*$/, ""), code: line.match(/\(([^)]+)\)/)?.[1] ?? null };
      const days = label.code ? null : parseDays(line);
      if (time) {
        hours.push({ ...label, opens: time.opens, closes: time.closes, days: days ?? time.days, range });
        pending = null;
        index += 1;
      } else if (days && /^stängt/i.test(next)) {
        hours.push({ ...label, closed: true, days, range });
        index += 1;
      } else if (parseDateRange(next)) {
        pending = label;
      }
    }
  }

  const top = lines.indexOf("Topp");
  const valley = lines.indexOf("Dal", top < 0 ? 0 : top);
  const block = (from) =>
    from < 0 ? null : { temp: num(lines[from + 1]), wind: num(lines[from + 2]), gust: num(lines[from + 4]) };
  const snowAt = lines.indexOf("Aktuellt snödjup");
  const counts = (at) => {
    const found = at < 0 ? null : lines[at].match(/(\d+) av (\d+)/);
    return found ? { open: Number(found[1]), total: Number(found[2]) } : null;
  };
  return {
    lifts: tally(lifts, liftsNow ?? counts(liftsAt)),
    pistes: tally(pistes, pistesNow ?? counts(pistesAt)),
    preseason: hoursAt >= 0 && /^Stängt för säsongen/.test(lines[hoursAt + 1] ?? ""),
    liftList: lifts,
    pisteList: pistes,
    hours,
    ranges,
    season,
    weather: { top: block(top), valley: block(valley), sky: top > 0 ? lines[top - 1] : null },
    snow:
      snowAt < 0
        ? null
        : {
            terrain: num(after(lines, "Terräng", snowAt)),
            piste: num(after(lines, "Pist", snowAt)),
            last24h: num(after(lines, "Snö senaste 24h", snowAt)),
            last72h: num(after(lines, "Snö senaste 72h", snowAt)),
          },
  };
}

// --- Ski Stockholm (Väsjöbacken, Ekebyhovsbacken): счётчики и часы по дням недели, без статуса каждого лифта.
const WEEKDAYS = ["Söndag", "Måndag", "Tisdag", "Onsdag", "Torsdag", "Fredag", "Lördag"];
export function parseSkiStockholm(lines) {
  const count = (label) => {
    const value = after(lines, label)?.match(/(\d+)\s*\/\s*(\d+)/);
    return value ? { open: Number(value[1]), total: Number(value[2]) } : null;
  };
  const hours = [];
  const from = lines.indexOf("Ordinarie öppettider");
  if (from >= 0) {
    for (let index = from + 1; index < Math.min(lines.length - 1, from + 20); index += 1) {
      const day = WEEKDAYS.indexOf(lines[index]);
      if (day < 0) continue;
      const parsed = parseHours(lines[index + 1]);
      if (parsed) hours.push({ name: lines[index], code: null, ...parsed, days: [day] });
    }
  }
  // Списки названий: «Nedfarter» до «Liftar», «Liftar» до «Park…» («Park», «Park och längdspår»).
  const list = (title, until) => {
    const at = lines.indexOf(title);
    if (at < 0) return [];
    const end = lines.findIndex((line, index) => index > at && until.test(line));
    return lines.slice(at + 1, end < 0 || end > at + 12 ? at + 1 : end);
  };
  const lifts = count("Öppna liftar");
  const pistes = count("Öppna nedfarter");
  // Статуса каждого лифта сайт не даёт. Он известен, только когда счётчик говорит «ни одного» или «все».
  const all = (counter) => (!counter ? null : counter.open === 0 ? "closed" : counter.open === counter.total ? "open" : null);
  return {
    lifts,
    pistes,
    liftList: list("Liftar", /^(Park|Park och .*|Planera besöket)$/).map((name) => ({ code: name, name, status: all(lifts), hours: [] })),
    pisteList: list("Nedfarter", /^(Liftar|Park|Planera besöket)$/).map((name) => ({ ref: null, name, status: all(pistes) })),
    hours,
    ranges: [],
    season: null,
    // До открытия сезона часов нет, а на странице написано: «Vi siktar på att öppna så snart vädret tillåter».
    preseason: lines.some((line) => /^Vi siktar på att öppna/.test(line)),
    weather: null,
    snow: null,
  };
}

// --- Edsåsdalen: таблицы «Pist / Svårighetsgrad / Status / Kommentar» и «Lift / Lifttyp / Status / Kommentar».
export function parseEdsasdalen(lines, now = new Date()) {
  const state = (line) => (/^(Öppen|Öppet|Delvis öppen)/i.test(line ?? "") ? "open" : /^Stäng/i.test(line ?? "") ? "closed" : null);
  const rows = (from, kinds, until) => {
    const items = [];
    if (from < 0) return items;
    for (let index = from + 1; index < lines.length - 2 && !until.test(lines[index]); index += 1) {
      if (!kinds.test(lines[index + 1])) continue;
      const status = state(lines[index + 2]);
      // После статуса — примечание, если следующая строка не начинает новый ряд таблицы.
      const extra = lines[index + 3];
      const comment = extra && !kinds.test(lines[index + 4] ?? "") && !until.test(extra) ? extra : null;
      items.push({ name: lines[index], status, comment, season: /för säsongen/i.test(lines[index + 2]) });
      index += comment ? 3 : 2;
    }
    return items;
  };
  const header = (title, second) => lines.findIndex((line, index) => line === title && lines[index + 1] === second);
  const pistes = rows(header("Pist", "Svårighetsgrad"), /^(Mycket lätt|Lätt|Medelsvår|Svår|Skiroute.*)$/, /^Lift$/);
  const lifts = rows(header("Lift", "Lifttyp"), /^(Rullband|Knapplift|Bygellift|Stollift|Ankarlift)$/, /^Gå till sidan$/);
  // Часы подписаны сезоном («vintersäsongen 25/26»): прошлогодние не берём.
  const title = lines.findIndex((line) => /vintersäsongen \d\d\/\d\d/.test(line));
  const ends = title < 0 ? null : 2000 + Number(lines[title].match(/\/(\d\d)/)[1]);
  const fresh = ends !== null && now < new Date(Date.UTC(ends, 5, 1));
  const range = fresh ? parseDateRange(lines[title + 1]) : null;
  const hours = [];
  for (let index = title + 2; fresh && index < title + 8; index += 1) {
    const time = parseHours(lines[index + 1]);
    if (!time) continue;
    hours.push({ name: lines[index].replace(/^\*/, ""), code: null, ...time, range });
    index += 1;
  }
  return {
    lifts: tally(lifts, null),
    pistes: tally(pistes, null),
    liftList: lifts.map(({ name, status, comment }) => ({ code: name, name, status, hours: [], comment })),
    pisteList: pistes.map(({ name, status, comment }) => ({ ref: null, name, status, comment })),
    hours,
    ranges: range ? [range] : [],
    season: range ? lines[title + 1] : null,
    preseason: lifts.length > 0 && lifts.every((lift) => lift.season),
    weather: null,
    snow: null,
  };
}

// --- Flottsbro: сколько открыто, сайт не пишет. Известно только, идёт ли сезон.
export function parseFlottsbro(lines) {
  return {
    lifts: null,
    pistes: null,
    liftList: [],
    pisteList: [],
    hours: [],
    ranges: [],
    season: null,
    preseason: lines.some((line) => /^Skidbacken har stängt för säsongen/.test(line)),
    weather: null,
    snow: null,
  };
}

/** Несколько зон SkiStar → один курорт: лифты и трассы вместе, погода и снег с первой зоны. */
export function mergeSkistar(parts) {
  const sum = (key) => {
    const list = parts.map((part) => part[key]).filter(Boolean);
    return list.length ? { open: list.reduce((s, x) => s + x.open, 0), total: list.reduce((s, x) => s + x.total, 0) } : null;
  };
  // Один лифт может стоять в списках двух зон (кабина из Åre by в Högzon): берём один раз.
  const unique = (key, id) => {
    const seen = new Set();
    return parts.flatMap((part) => part[key] ?? []).filter((item) => {
      const mark = `${item[id]}|${item.name}`;
      if (seen.has(mark)) return false;
      seen.add(mark);
      return true;
    });
  };
  const liftList = unique("liftList", "code");
  const pisteList = unique("pisteList", "ref");
  return {
    lifts: tally(liftList, sum("lifts")),
    pistes: tally(pisteList, sum("pistes")),
    liftList,
    pisteList,
    hours: parts.flatMap((part) => part.hours),
    preseason: parts.length > 0 && parts.every((part) => part.preseason),
    ranges: parts.flatMap((part) => part.ranges ?? []),
    season: parts.find((part) => part.season)?.season ?? null,
    weather: parts.find((part) => part.weather?.top)?.weather ?? null,
    snow: parts.find((part) => part.snow)?.snow ?? null,
  };
}

/** Правило часов действует в этот день недели и на эту дату (дата необязательна). */
const applies = (rule, weekday, date) =>
  (!rule.days || rule.days.includes(weekday)) && (!date || !rule.range || rangeHas(rule.range, date));

/**
 * Последний лифт закрывается (вечернее катание после 20:00 не считается, если днём лифты работают).
 * Часы открытых лифтов из списка точнее общих правил; если все лифты закрыты, закрытия нет.
 * @param {{month:number, day:number}} [date] сегодняшняя дата: без неё правила не проверяются на даты сезона
 */
export function closingTime(status, weekday, date) {
  const lifts = status.liftList ?? [];
  if (lifts.length && lifts.every((lift) => lift.status === "closed")) return null;
  const times = [];
  for (const lift of lifts) {
    if (lift.status === "closed") continue;
    const today = hoursFor(lift.hours ?? [], weekday);
    if (today) times.push(today.closes);
  }
  if (!times.length) {
    for (const rule of status.hours ?? []) {
      if (!rule.closed && applies(rule, weekday, date)) times.push(rule.closes);
    }
  }
  // Если днём ничего нет (горки в городе работают по вечерам), берём вечернее закрытие.
  const day = times.filter((time) => time <= "20:00").sort();
  return day.at(-1) ?? times.sort().at(-1) ?? null;
}

const plusDays = (date, days) => {
  const moved = new Date(Date.UTC(date.year ?? 2001, date.month - 1, date.day + days));
  return { year: moved.getUTCFullYear(), month: moved.getUTCMonth() + 1, day: moved.getUTCDate() };
};

/**
 * Что с курортом сегодня: open — что-то работает, closed — сегодня закрыт, preseason — сезон ещё не начался,
 * null — неизвестно (сайт не говорит). next — когда откроется, если это видно из расписания.
 * @param {{year?:number, month:number, day:number}} date сегодняшняя дата на курорте
 * @returns {{day: "open"|"closed"|"preseason"|null, next: {year:number, month:number, day:number, opens:string|null}|null}}
 */
export function dayState(status, weekday, date) {
  const lifts = status.liftList ?? [];
  const known = lifts.filter((lift) => lift.status);
  if (known.some((lift) => lift.status !== "closed")) return { day: "open", next: null };
  if (status.preseason) return { day: "preseason", next: null };

  // Сезон ещё не начался: сегодня не попадает ни в один промежуток дат из расписания.
  const ranges = status.ranges ?? [];
  if (ranges.length && !ranges.some((range) => rangeHas(range, date))) {
    for (let ahead = 1; ahead <= 150; ahead += 1) {
      const at = plusDays(date, ahead);
      if (!ranges.some((range) => rangeHas(range, at))) continue;
      const rule = (status.hours ?? []).find((item) => !item.closed && applies(item, (weekday + ahead) % 7, at));
      return { day: "preseason", next: { ...at, opens: rule?.opens ?? null } };
    }
  }

  const rules = status.hours ?? [];
  const closedToday = rules.some((rule) => rule.closed && applies(rule, weekday, date));
  const allClosed = lifts.length > 0 && known.length === lifts.length;
  if (closedToday || allClosed || status.lifts?.open === 0) {
    // Ближайший день недели, когда по расписанию открыто.
    for (let ahead = 1; ahead <= 6; ahead += 1) {
      const at = plusDays(date, ahead);
      const day = (weekday + ahead) % 7;
      if (rules.some((rule) => rule.closed && applies(rule, day, at))) continue;
      const rule = rules.find((item) => !item.closed && item.days && applies(item, day, at));
      if (rule) return { day: "closed", next: { ...at, opens: rule.opens } };
    }
    return { day: "closed", next: null };
  }
  return { day: (status.lifts?.open ?? 0) > 0 ? "open" : null, next: null };
}

// --- Прогноз MET Norway (api.met.no, locationforecast compact): сводка на день и ближайшие часы.
const SYMBOLS = {
  clearsky: "ясно", fair: "малооблачно", partlycloudy: "переменная облачность", cloudy: "облачно", fog: "туман",
  lightsnow: "небольшой снег", snow: "снег", heavysnow: "сильный снег", lightsnowshowers: "снежные заряды", snowshowers: "снежные заряды", heavysnowshowers: "сильные снежные заряды",
  lightsleet: "мокрый снег", sleet: "мокрый снег", heavysleet: "мокрый снег", sleetshowers: "мокрый снег",
  lightrain: "небольшой дождь", rain: "дождь", heavyrain: "сильный дождь", rainshowers: "ливни", lightrainshowers: "небольшой дождь",
};
export const symbolText = (code) => (code ? SYMBOLS[code.replace(/_(day|night|polartwilight)$/, "")] ?? code : null);

/** @param {string} timezone часовой пояс курорта, @param {Date} now */
export function summarizeForecast(json, timezone, now = new Date()) {
  const series = json?.properties?.timeseries ?? [];
  const local = (time) => new Date(time).toLocaleString("sv-SE", { timeZone: timezone, hour12: false });
  const today = local(now).slice(0, 10);
  const hours = series.map((item) => {
    const details = item.data.instant.details;
    const next = item.data.next_1_hours ?? item.data.next_6_hours;
    return {
      time: item.time,
      local: local(item.time),
      temp: details.air_temperature,
      wind: details.wind_speed,
      gust: details.wind_speed_of_gust ?? null,
      symbol: next?.summary?.symbol_code ?? null,
      precipitation: next?.details?.precipitation_amount ?? 0,
    };
  });
  // Дневное время 9–16 на дату; если часов на сегодня уже не осталось, берём ближайшие 8.
  const summary = (date, fallback) => {
    const daytime = hours.filter((hour) => hour.local.slice(0, 10) === date && hour.local.slice(11, 13) >= "09" && hour.local.slice(11, 13) <= "16");
    const pick = daytime.length ? daytime : fallback ? hours.slice(0, 8) : [];
    if (!pick.length) return null;
    const symbols = pick.map((hour) => hour.symbol).filter(Boolean);
    const count = (code) => symbols.filter((x) => x === code).length;
    const common = [...symbols].sort((a, b) => count(b) - count(a))[0] ?? null;
    return {
      date,
      min: Math.round(Math.min(...pick.map((hour) => hour.temp))),
      max: Math.round(Math.max(...pick.map((hour) => hour.temp))),
      wind: Math.round(Math.max(...pick.map((hour) => hour.wind))),
      precipitation: Math.round(pick.reduce((sum, hour) => sum + hour.precipitation, 0) * 10) / 10,
      symbol: common,
      text: symbolText(common),
    };
  };
  const tomorrow = local(new Date(now.getTime() + 86_400_000)).slice(0, 10);
  const day = summary(today, true);
  if (!day) return null;
  return {
    day,
    tomorrow: summary(tomorrow, false),
    hours: hours.filter((hour) => new Date(hour.time) >= new Date(now.getTime() - 3_600_000)).slice(0, 12).map(({ local: _, ...hour }) => ({ ...hour, text: symbolText(hour.symbol) })),
  };
}

// Номера iPhone (UDID), на которые ещё нужно поставить Idre Cup.
//
// Телефон сообщает номер сам: Safari загружает профиль «Profile Service», и «Настройки» отправляют нам UDID, модель
// и версию iOS. Профиль на телефоне не остаётся. Номера лежат рядом со сборкой, пока их не добавили в аккаунт Apple;
// на страницы и в журнал они не попадают. Посмотреть и забрать их можно только на сервере (deploy.md, «Номера телефонов»):
//
//   node phones.js         — модель, iOS, когда пришёл и последние 4 знака номера
//   node phones.js apple   — файл для «Register Multiple Devices» на developer.apple.com, с номерами целиком
//   node phones.js clear   — удалить номера, которые уже попали в файл для Apple

import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const MAX_PHONES = 40;
// Первое число в сборке iOS → версия, которую знает человек.
const IOS = { 21: "17", 22: "18", 23: "26", 24: "27" };

/**
 * Ответ телефона: подписанный конверт (CMS), а в нём обычный plist. Подпись не проверяем: адрес закрыт ключом,
 * а в аккаунт Apple номера добавляет человек.
 * @param {Buffer} body
 * @returns {{ udid: string, model: string, system: string } | null} system — сборка iOS, например «22B83».
 */
export function readDevice(body) {
  const text = body.toString("latin1");
  const value = (key) => text.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]{1,64})</string>`))?.[1].trim() ?? "";
  const device = { udid: value("UDID").toUpperCase(), model: value("PRODUCT"), system: value("VERSION") };
  const isWhole = /^[0-9A-F-]{25,40}$/.test(device.udid) && /^[A-Za-z]+\d+,\d+$/.test(device.model);
  return isWhole ? { ...device, system: /^\d+[A-Z]\w*$/.test(device.system) ? device.system : "" } : null;
}

/** iOS 18 ставится на iPhone XR, XS и новее: это модели от iPhone11. Приложение только для iPhone. */
export const canRun = ({ udid, model }) => Number(model.match(/^iPhone(\d+),/)?.[1] ?? 0) >= 11 && /^[0-9A-F]{8}-[0-9A-F]{16}$/.test(udid);

/** Приложению нужна iOS 18.1, это сборка 22B. */
export function needsUpdate({ system }) {
  const [, major, minor] = system.match(/^(\d+)([A-Z])/) ?? [];
  return major !== undefined && (Number(major) < 22 || (Number(major) === 22 && minor < "B"));
}

export function phoneList(dir) {
  const file = join(dir, "phones.json");
  let last = Promise.resolve();

  async function all() {
    try {
      return JSON.parse(await readFile(file, "utf8"));
    } catch (error) {
      if (error.code === "ENOENT") return [];
      throw error;
    }
  }

  // Телефоны отвечают одновременно, поэтому список меняется по очереди: иначе второй номер затёр бы первый.
  function change(edit) {
    const next = async () => {
      const phones = edit(await all());
      const draft = `${file}.${process.pid}.tmp`;
      await mkdir(dir, { recursive: true });
      await writeFile(draft, JSON.stringify(phones), { mode: 0o600 });
      await rename(draft, file);
      return phones;
    };
    last = last.then(next, next);
    return last;
  }

  return {
    all,
    /** Сколько номеров стало в списке; 0 — места нет. */
    async add(phone) {
      const phones = await change((list) => {
        const known = list.find((item) => item.udid === phone.udid);
        if (known) return list.map((item) => (item === known ? { ...known, ...phone } : item));
        return list.length < MAX_PHONES ? [...list, { ...phone, date: new Date().toISOString() }] : list;
      });
      return phones.some((item) => item.udid === phone.udid) ? phones.length : 0;
    },
    /** Отмечает номера, которые попали в файл для Apple. */
    markTaken: (taken) => change((list) => list.map((item) => (taken.some(({ udid }) => udid === item.udid) ? { ...item, taken: true } : item))),
    /** Удаляет отмеченные. Номер, который пришёл после файла, остаётся. */
    clearTaken: () => change((list) => list.filter((item) => !item.taken)),
  };
}

const nameOf = ({ udid }) => `phone-${udid.slice(-4)}`;

function describe(phone) {
  const system = `iOS ${IOS[phone.system.slice(0, 2)] ?? "?"}${phone.system ? ` (${phone.system})` : ""}${needsUpdate(phone) ? ", нужно обновить" : ""}`;
  const date = new Date(phone.date).toLocaleString("ru-RU", { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit", timeZone: "Europe/Stockholm" });
  return [nameOf(phone), phone.model, system, date, ...(phone.taken ? ["есть в файле для Apple"] : [])].join(" · ");
}

/** Файл для Apple: столбцы через табуляцию, первая строка — заголовок, её Apple пропускает. */
export const appleFile = (phones) =>
  ["Device ID\tDevice Name\tDevice Platform", ...phones.map((phone) => `${phone.udid}\t${nameOf(phone)}\tios`), ""].join("\n");

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const list = phoneList(process.env.INSTALL_DIR ?? "/data");
  const phones = await list.all();
  const command = process.argv[2];
  if (command === undefined) {
    console.log(phones.length ? phones.map(describe).join("\n") : "номеров нет");
  } else if (command === "apple") {
    process.stdout.write(appleFile(phones));
    await list.markTaken(phones);
  } else if (command === "clear") {
    const rest = await list.clearTaken();
    console.log(`удалено номеров: ${phones.length - rest.length}`);
    if (rest.length) console.log(`остались, их ещё не было в файле для Apple:\n${rest.map(describe).join("\n")}`);
  } else {
    console.error("команды: без слов — список, apple — файл для Apple, clear — удалить то, что попало в файл");
    process.exitCode = 1;
  }
}

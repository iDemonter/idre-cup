// Установка Idre Cup на зарегистрированные iPhone (Ad Hoc): принимает .ipa от сборки и отдаёт его по закрытой ссылке.
//
// Отдельный контейнер без зависимостей и без доступа к базе. Внутри .ipa лежат номера устройств (UDID), поэтому:
//   - адреса с ключом и сами ключи в журнал не пишутся;
//   - на любой неверный адрес или ключ ответ один — 404;
//   - хранится только последняя сборка.
//
//   PUT  /install/upload                — приём файла, ключ INSTALL_UPLOAD_KEY в заголовке Authorization
//   GET  /install/<ключ ссылки>/        — страница с кнопкой «Установить»
//   GET  /install/<ключ ссылки>/manifest.plist и IdreCup.ipa — то, что скачивает сам iPhone
//
// Телефона ещё нет в списке Apple — он сообщает свой номер (phones.js):
//   GET  /install/<ключ ссылки>/phone   — страница с кнопкой «Сообщить номер»
//   GET  /install/<ключ ссылки>/phone.mobileconfig — профиль, по которому «Настройки» пришлют номер
//   POST /install/<ключ ссылки>/phone   — сам номер; в ответ телефон открывает страницу phone-sent и подобные

import { createHash, randomUUID, timingSafeEqual } from "node:crypto";
import { createReadStream, createWriteStream, readFileSync } from "node:fs";
import { mkdir, open, readFile, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { join } from "node:path";
import { Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import { fileURLToPath } from "node:url";
import { canRun, needsUpdate, phoneList, readDevice } from "./phones.js";

const BUNDLE_ID = "com.idemonter.idrecup";
const MIN_KEY = 32;

const source = (name) => readFileSync(new URL(name, import.meta.url), "utf8");
const template = (name) => source(name).replace("{{style}}", () => source("style.css").trim());
const PAGE = template("page.html");
const PHONE_PAGE = template("phone.html");
const ANSWER_PAGE = template("answer.html");

const NEXT = "Телефон добавят в список и соберут для него приложение. Когда всё будет готово, вам напишут: откройте ту же ссылку и нажмите «Установить».";
/** Что показать, когда телефон сообщил номер. Имя — последняя часть адреса. */
const ANSWERS = {
  "phone-sent": { title: "Номер получен", text: NEXT },
  "phone-update": {
    title: "Номер получен. Обновите iOS",
    text: `Приложению нужна iOS 18.1 или новее, а на этом телефоне более старая. Обновите её: «Настройки» → «Основные» → «Обновление ПО». ${NEXT}`,
  },
  "phone-unfit": {
    title: "На это устройство не поставить",
    text: "Idre Cup работает на iPhone XR, XS и новее, с iOS 18.1. Если ребёнок катается с другим телефоном, сообщите номер с него.",
  },
  "phone-failed": { title: "Номер не дошёл", text: "Попробуйте ещё раз. Не получится снова — напишите организатору.", again: true },
};

const digest = (value) => createHash("sha256").update(String(value)).digest();
const same = (a, b) => timingSafeEqual(digest(a), digest(b));
const escape = (value) => String(value).replace(/[&<>"']/g, (char) => `&#${char.charCodeAt(0)};`);

class Refused extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

/**
 * @param {{ dir: string, origin: string, uploadKey?: string, linkKey?: string, maxBytes?: number }} options
 * origin: публичный адрес сервера, https://… Без него iPhone не найдёт файл.
 * Ключи — случайные строки от 32 знаков, разные. Нет ключей — раздача выключена: всё отвечает 404.
 */
export function createInstallServer({ dir, origin, uploadKey = "", linkKey = "", maxBytes = 100 * 1024 * 1024 }) {
  const enabled = uploadKey.length >= MIN_KEY && linkKey.length >= MIN_KEY && uploadKey !== linkKey;
  const buildFile = join(dir, "build.json");
  const phones = phoneList(dir);

  const current = async () => {
    try {
      return JSON.parse(await readFile(buildFile, "utf8"));
    } catch (error) {
      if (error.code === "ENOENT") return null;
      throw error;
    }
  };

  async function receive(req) {
    const version = String(req.headers["x-app-version"] ?? "");
    const build = String(req.headers["x-app-build"] ?? "");
    const expected = String(req.headers["x-app-sha256"] ?? "").toLowerCase();
    if (!/^\d+(\.\d+){0,2}$/.test(version) || !/^\d+(\.\d+){0,2}$/.test(build)) throw new Refused(400, "нет версии или номера сборки");
    if (!/^[0-9a-f]{64}$/.test(expected)) throw new Refused(400, "нет контрольной суммы");
    if (Number(req.headers["content-length"] ?? 0) > maxBytes) throw new Refused(413, "файл слишком большой");

    await mkdir(dir, { recursive: true });
    const file = `${randomUUID()}.ipa`;
    const path = join(dir, file);
    const hash = createHash("sha256");
    let size = 0;
    try {
      await pipeline(
        req,
        new Transform({
          transform(chunk, _encoding, done) {
            size += chunk.length;
            if (size > maxBytes) return done(new Refused(413, "файл слишком большой"));
            hash.update(chunk);
            done(null, chunk);
          },
        }),
        createWriteStream(path, { mode: 0o600 }),
      );
      if (hash.digest("hex") !== expected) throw new Refused(400, "контрольная сумма не совпала");
      const handle = await open(path);
      const { buffer } = await handle.read(Buffer.alloc(2), 0, 2, 0).finally(() => handle.close());
      if (buffer.toString("latin1") !== "PK") throw new Refused(400, "это не .ipa");

      // Новая сборка появляется целиком: описание подменяется одним переименованием, старый файл удаляется после.
      const next = { file, version, build, size, date: new Date().toISOString() };
      await writeFile(`${buildFile}.tmp`, JSON.stringify(next), { mode: 0o600 });
      await rename(`${buildFile}.tmp`, buildFile);
    } catch (error) {
      await rm(path, { force: true });
      throw error;
    }
    for (const name of await readdir(dir)) {
      if (name.endsWith(".ipa") && name !== file) await rm(join(dir, name), { force: true });
    }
    console.log(`принята сборка ${build}, ${(size / 1048576).toFixed(1)} МБ`);
    return { ok: true, build, size };
  }

  const base = `${origin.replace(/\/+$/, "")}/install/${linkKey}`;

  function page(build) {
    const link = `itms-services://?action=download-manifest&url=${encodeURIComponent(`${base}/manifest.plist`)}`;
    const about = build
      ? `Версия ${build.version}, сборка ${build.build} от ${new Date(build.date).toLocaleDateString("ru-RU", { day: "numeric", month: "long", timeZone: "Europe/Stockholm" })}`
      : "Сборки пока нет. Загляните позже.";
    return PAGE.replace("{{about}}", () => escape(about))
      .replace("{{link}}", () => escape(link))
      .replace("{{phone}}", () => escape(`${base}/phone`))
      .replace("{{hidden}}", build ? "" : "hidden");
  }

  const phonePage = () => PHONE_PAGE.replace("{{link}}", () => escape(`${base}/phone.mobileconfig`));

  const answerPage = ({ title, text, again }) =>
    ANSWER_PAGE.replaceAll("{{title}}", () => escape(title))
      .replace("{{text}}", () => escape(text))
      .replace("{{link}}", () => escape(`${base}/phone`))
      .replace("{{hidden}}", again ? "" : "hidden");

  // «Profile Service»: настроек в профиле нет, телефон только отвечает на вопрос и ничего у себя не сохраняет.
  const profile = () => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadType</key><string>Profile Service</string>
  <key>PayloadVersion</key><integer>1</integer>
  <key>PayloadIdentifier</key><string>${BUNDLE_ID}.phone-number</string>
  <key>PayloadUUID</key><string>${randomUUID().toUpperCase()}</string>
  <key>PayloadOrganization</key><string>Idre Cup</string>
  <key>PayloadDisplayName</key><string>Номер телефона для Idre Cup</string>
  <key>PayloadDescription</key><string>Один раз сообщает номер этого iPhone, его модель и версию iOS, чтобы на него можно было поставить Idre Cup. Ничего не меняет и на телефоне не остаётся.</string>
  <key>PayloadContent</key>
  <dict>
    <key>URL</key><string>${escape(`${base}/phone`)}</string>
    <key>DeviceAttributes</key>
    <array>
      <string>UDID</string>
      <string>PRODUCT</string>
      <string>VERSION</string>
    </array>
  </dict>
</dict>
</plist>
`;

  /** Принимает номер и возвращает имя страницы с ответом. */
  async function takePhone(req) {
    const chunks = [];
    let size = 0;
    for await (const chunk of req) {
      size += chunk.length;
      if (size > 64 * 1024) throw new Refused(413, "слишком длинный ответ");
      chunks.push(chunk);
    }
    const device = readDevice(Buffer.concat(chunks));
    if (!device) {
      console.log(`ответ телефона не разобран, байт: ${size}`);
      return "phone-failed";
    }
    if (!canRun(device)) {
      console.log(`приложение на это устройство не поставить: ${device.model}`);
      return "phone-unfit";
    }
    const count = await phones.add(device);
    if (!count) return "phone-failed";
    console.log(`телефон сообщил номер, в списке теперь: ${count}`);
    return needsUpdate(device) ? "phone-update" : "phone-sent";
  }

  const manifest = (build) => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key><string>software-package</string>
          <key>url</key><string>${escape(`${base}/IdreCup.ipa`)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key><string>${BUNDLE_ID}</string>
        <key>bundle-version</key><string>${escape(build.build)}</string>
        <key>kind</key><string>software</string>
        <key>title</key><string>Idre Cup</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
`;

  function send(req, res, status, type, body) {
    res.writeHead(status, {
      "Content-Type": type,
      "Content-Length": Buffer.byteLength(body),
      "Cache-Control": "private, no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "X-Content-Type-Options": "nosniff",
      "Referrer-Policy": "no-referrer",
      "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    });
    res.end(req.method === "HEAD" ? undefined : body);
  }
  const json = (req, res, status, body) => send(req, res, status, "application/json; charset=utf-8", JSON.stringify(body));

  async function handle(req, res) {
    const path = req.url.split("?")[0];
    if (path === "/health") return json(req, res, 200, { ok: true });

    if (enabled && path === "/install/upload" && req.method === "PUT") {
      if (same(req.headers.authorization ?? "", `Bearer ${uploadKey}`)) return json(req, res, 200, await receive(req));
    } else if (enabled && ["GET", "HEAD", "POST"].includes(req.method)) {
      const [, key, name] = path.match(/^\/install\/([^/]+)(?:\/([^/]*))?$/) ?? [];
      if (key && same(key, linkKey) && req.method === "POST") {
        if (name === "phone") {
          // Ответ 301 возвращает человека из «Настроек» в Safari, на страницу с итогом.
          res.writeHead(301, { Location: `${base}/${await takePhone(req)}`, "Content-Length": 0, "Cache-Control": "no-store" });
          return res.end();
        }
      } else if (key && same(key, linkKey)) {
        const build = await current();
        if (!name) return send(req, res, 200, "text/html; charset=utf-8", page(build));
        if (name === "phone") return send(req, res, 200, "text/html; charset=utf-8", phonePage());
        if (name === "phone.mobileconfig") {
          // Загрузок больше, чем номеров, — кто-то не дошёл до конца: например, iPhone попросил подождать час.
          if (req.method === "GET") console.log("телефон загрузил профиль для номера");
          return send(req, res, 200, "application/x-apple-aspen-config", profile());
        }
        if (Object.hasOwn(ANSWERS, name)) return send(req, res, 200, "text/html; charset=utf-8", answerPage(ANSWERS[name]));
        if (build && name === "manifest.plist") return send(req, res, 200, "text/xml; charset=utf-8", manifest(build));
        if (build && name === "IdreCup.ipa") {
          const file = join(dir, build.file);
          const { size } = await stat(file);
          res.writeHead(200, {
            "Content-Type": "application/octet-stream",
            "Content-Length": size,
            "Cache-Control": "private, no-store",
            "X-Robots-Tag": "noindex, nofollow",
          });
          if (req.method === "HEAD") return res.end();
          return pipeline(createReadStream(file), res);
        }
      }
    }
    req.resume();
    json(req, res, 404, { error: "not_found" });
  }

  return createServer((req, res) => {
    handle(req, res).catch((error) => {
      if (error.code === "ERR_STREAM_PREMATURE_CLOSE" || error.code === "ECONNRESET") return res.destroy(); // телефон или сборка оборвали связь
      if (!(error instanceof Refused)) console.error("ошибка:", error.code ?? error.name);
      if (res.headersSent || res.destroyed) return res.destroy();
      res.setHeader("Connection", "close");
      json(req, res, error.status ?? 500, { error: error.status ? error.message : "internal_error" });
    });
  });
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT ?? 8081);
  const { INSTALL_UPLOAD_KEY: uploadKey = "", INSTALL_LINK_KEY: linkKey = "", INSTALL_ORIGIN: origin = "", INSTALL_DIR: dir = "/data" } = process.env;
  const server = createInstallServer({ dir, origin, uploadKey, linkKey });
  server.listen(port, () => {
    const on = uploadKey.length >= MIN_KEY && linkKey.length >= MIN_KEY && uploadKey !== linkKey;
    console.log(on ? `раздача сборок слушает порт ${port}` : "раздача выключена: нужны два разных ключа от 32 знаков (INSTALL_UPLOAD_KEY, INSTALL_LINK_KEY)");
  });
  for (const signal of ["SIGTERM", "SIGINT"]) process.on(signal, () => server.close(() => process.exit(0)));
}

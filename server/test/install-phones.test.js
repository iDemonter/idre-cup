// Номер телефона со страницы установки: профиль для iPhone, приём ответа, список на сервере и файл для Apple.

import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { phoneList } from "../install/phones.js";
import { createInstallServer } from "../install/server.js";

const linkKey = "l".repeat(40);
const base = `https://example.test/install/${linkKey}`;
const cli = fileURLToPath(new URL("../install/phones.js", import.meta.url));

// Выдуманные номера нужной формы.
const udid = (n) => `00008110-${n.toString(16).toUpperCase().padStart(16, "0")}`;

/** Ответ iPhone: plist внутри двоичного конверта с подписью. */
function answer({ UDID = udid(0xabcd), PRODUCT = "iPhone14,5", VERSION = "24D60" } = {}) {
  const fields = Object.entries({ PRODUCT, UDID, VERSION }).map(([key, value]) => `\t<key>${key}</key>\n\t<string>${value}</string>\n`);
  const plist = `<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n${fields.join("")}</dict>\n</plist>\n`;
  return Buffer.concat([Buffer.from([0x30, 0x82, 0x0f, 0xff, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7]), Buffer.from(plist), Buffer.alloc(900, 0xc3)]);
}

let dir;
let server;
let url;
let phones;

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), "idre-phones-"));
  phones = phoneList(dir);
  server = createInstallServer({ dir, origin: "https://example.test/", uploadKey: "u".repeat(40), linkKey });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  url = `http://127.0.0.1:${server.address().port}`;
});
afterEach(async () => {
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
  await rm(dir, { recursive: true, force: true });
});

const post = (body, path = `/install/${linkKey}/phone`) =>
  fetch(url + path, { method: "POST", body, redirect: "manual", headers: { "Content-Type": "application/pkcs7-signature" } });
const read = async (path) => (await fetch(`${url}/install/${linkKey}/${path}`)).text();

test("со страницы установки телефон доходит до профиля с адресом сервера, загрузка видна в журнале", async (t) => {
  const log = t.mock.method(console, "log", () => {});
  assert.match(await read(""), new RegExp(`href="${base}/phone"`));
  const page = await read("phone");
  assert.match(page, new RegExp(`href="${base}/phone\\.mobileconfig"`));
  assert.doesNotMatch(page, /\{\{/);

  const file = await fetch(`${url}/install/${linkKey}/phone.mobileconfig`);
  assert.equal(file.headers.get("content-type"), "application/x-apple-aspen-config");
  assert.equal(file.headers.get("cache-control"), "private, no-store");
  const profile = await file.text();
  assert.match(profile, /<key>PayloadType<\/key><string>Profile Service<\/string>/);
  assert.match(profile, new RegExp(`<key>URL</key><string>${base}/phone</string>`));
  assert.deepEqual([...profile.matchAll(/^ {6}<string>(\w+)<\/string>$/gm)].map((match) => match[1]), ["UDID", "PRODUCT", "VERSION"]);

  await fetch(`${url}/install/${linkKey}/phone.mobileconfig`, { method: "HEAD" });
  assert.deepEqual(log.mock.calls.map((call) => call.arguments), [["телефон загрузил профиль для номера"]]);
});

test("телефон сообщил номер: номер в списке, человек видит ответ, в журнале и на страницах номера нет", async (t) => {
  const log = t.mock.method(console, "log", () => {});
  const reply = await post(answer());
  assert.equal(reply.status, 301);
  assert.equal(reply.headers.get("location"), `${base}/phone-sent`);

  const [phone, ...others] = await phones.all();
  assert.deepEqual(others, []);
  assert.deepEqual({ ...phone, date: "" }, { udid: udid(0xabcd), model: "iPhone14,5", system: "24D60", date: "" });
  assert.ok(Math.abs(Date.now() - Date.parse(phone.date)) < 60_000);

  const page = await read("phone-sent");
  assert.match(page, /<h1>Номер получен<\/h1>/);
  assert.match(page, /class="button"[^>]* hidden>/);
  const shown = [page, await read(""), await read("phone"), ...log.mock.calls.flatMap((call) => call.arguments)].join("\n");
  assert.match(shown, /в списке теперь: 1/);
  assert.doesNotMatch(shown, /00008110|ABCD|\{\{/);
});

test("повтор не задваивает номер, одновременные ответы не теряются", async (t) => {
  t.mock.method(console, "log", () => {});
  const numbers = [1, 2, 3, 4, 5, 6, 7, 8, 3, 3, 5].map(udid);
  const replies = await Promise.all(numbers.map((UDID) => post(answer({ UDID }))));
  assert.ok(replies.every((reply) => reply.headers.get("location") === `${base}/phone-sent`));
  assert.deepEqual((await phones.all()).map((phone) => phone.udid).sort(), [1, 2, 3, 4, 5, 6, 7, 8].map(udid));

  // Телефон обновили и прислали номер снова: строка та же, версия новая.
  await post(answer({ UDID: udid(1), VERSION: "24E100" }));
  const known = (await phones.all()).filter((phone) => phone.udid === udid(1));
  assert.deepEqual(known.map((phone) => phone.system), ["24E100"]);
});

test("старая iOS — номер принят, но просим обновить; неподходящее устройство и мусор в список не попадают", async (t) => {
  const log = t.mock.method(console, "log", () => {});
  const result = async (body) => (await post(body)).headers.get("location").slice(base.length + 1);

  assert.equal(await result(answer({ UDID: udid(1), VERSION: "22A3354" })), "phone-update"); // iOS 18.0
  assert.equal(await result(answer({ UDID: udid(2), VERSION: "21H16" })), "phone-update"); // iOS 17
  assert.equal(await result(answer({ UDID: udid(3), VERSION: "22B83" })), "phone-sent"); // iOS 18.1
  assert.equal(await result(answer({ UDID: udid(4), PRODUCT: "iPhone11,8", VERSION: "" })), "phone-sent"); // iPhone XR, версию не прислал
  assert.equal((await phones.all()).length, 4);

  assert.equal(await result(answer({ UDID: "a".repeat(40), PRODUCT: "iPhone10,6", VERSION: "20H350" })), "phone-unfit"); // iPhone X
  assert.equal(await result(answer({ PRODUCT: "iPad14,1" })), "phone-unfit");
  for (const body of ["", "не телефон", answer({ UDID: "" }), answer({ UDID: "<b>1</b>" }), answer({ PRODUCT: "" }), answer({ PRODUCT: "iPhone" })]) {
    assert.equal(await result(body), "phone-failed");
  }
  assert.equal((await phones.all()).length, 4);

  const written = log.mock.calls.flatMap((call) => call.arguments).join("\n");
  assert.equal(written.match(/^ответ телефона не разобран, байт: \d+$/gm).length, 6);
  assert.match(written, /^приложение на это устройство не поставить: iPhone10,6$/m);
  assert.doesNotMatch(written, /00008110|a{40}|<b>/i);

  assert.match(await read("phone-update"), /iOS 18\.1/);
  assert.match(await read("phone-unfit"), /iPhone XR/);
  const failed = await read("phone-failed");
  assert.match(failed, new RegExp(`href="${base}/phone" >Попробовать ещё раз`));
});

test("слишком длинный ответ не принимается, больше 40 номеров не хранится", async (t) => {
  t.mock.method(console, "log", () => {});
  const long = await post(Buffer.alloc(200_000, 0x20)).catch(() => ({ status: 413 })); // сервер может закрыть связь раньше
  assert.equal(long.status, 413);

  for (let n = 1; n <= 40; n += 1) await phones.add({ udid: udid(n), model: "iPhone14,5", system: "24D60" });
  assert.equal((await post(answer({ UDID: udid(41) }))).headers.get("location"), `${base}/phone-failed`);
  assert.equal((await post(answer({ UDID: udid(40) }))).headers.get("location"), `${base}/phone-sent`); // уже в списке
  assert.equal((await phones.all()).length, 40);
});

test("без верного ключа номер не принимается, а список по ссылке не открыть", async () => {
  for (const path of [`/install/${"x".repeat(40)}/phone`, `/install/${"u".repeat(40)}/phone`, "/install/phone", `/install/${linkKey}/`, `/install/${linkKey}/phone-sent`, `/install/${linkKey}/phones.json`]) {
    assert.equal((await post(answer(), path)).status, 404, path);
  }
  assert.deepEqual(await phones.all(), []);

  await phones.add({ udid: udid(1), model: "iPhone14,5", system: "24D60" });
  for (const path of ["phones.json", "phones", "phones.js", "..%2fphones.json", "constructor"]) {
    assert.equal((await fetch(`${url}/install/${linkKey}/${path}`)).status, 404, path);
  }
  assert.equal((await fetch(`${url}/install/${"x".repeat(40)}/phone`)).status, 404);
  assert.equal((await fetch(`${url}/install/${"x".repeat(40)}/phone.mobileconfig`)).status, 404);
});

test("на сервере видно, кто прислал номер, целиком номера — только в файле для Apple, потом их можно удалить", async () => {
  const run = async (...words) => (await promisify(execFile)(process.execPath, [cli, ...words], { env: { ...process.env, INSTALL_DIR: dir } })).stdout;
  assert.equal(await run(), "номеров нет\n");

  await phones.add({ udid: udid(0x4f2a), model: "iPhone14,5", system: "24D60" });
  await phones.add({ udid: udid(0x77), model: "iPhone12,8", system: "22A3354" });
  const list = await run();
  assert.match(list, /^phone-4F2A · iPhone14,5 · iOS 27 \(24D60\) · \d\d\.\d\d, \d\d:\d\d\nphone-0077 · iPhone12,8 · iOS 18 \(22A3354\), нужно обновить · /);
  assert.doesNotMatch(list, /00008110/);

  // Пока файл не выгружали, удалять нечего.
  assert.match(await run("clear"), /^удалено номеров: 0\nостались, их ещё не было в файле для Apple:\nphone-4F2A · .*\nphone-0077 · /);
  const file = `Device ID\tDevice Name\tDevice Platform\n${udid(0x4f2a)}\tphone-4F2A\tios\n${udid(0x77)}\tphone-0077\tios\n`;
  assert.equal(await run("apple"), file);
  assert.equal(await run("apple"), file); // не скачался с первого раза — можно повторить
  assert.match(await run(), /^phone-4F2A · .* · есть в файле для Apple\nphone-0077 · .* · есть в файле для Apple\n$/);

  // Номер, который пришёл после файла, удаление переживает. Повтор от уже выгруженного телефона новым не считается.
  await phones.add({ udid: udid(0xbeef), model: "iPhone16,1", system: "24D60" });
  await phones.add({ udid: udid(0x77), model: "iPhone12,8", system: "24D60" });
  assert.match(await run("clear"), /^удалено номеров: 2\nостались, их ещё не было в файле для Apple:\nphone-BEEF · iPhone16,1 · iOS 27 \(24D60\) · [^\n]*\n$/);
  assert.deepEqual((await phones.all()).map((phone) => phone.udid), [udid(0xbeef)]);
  assert.equal(await run("apple"), `Device ID\tDevice Name\tDevice Platform\n${udid(0xbeef)}\tphone-BEEF\tios\n`);
  assert.equal(await run("clear"), "удалено номеров: 1\n");
  assert.equal(await run(), "номеров нет\n");
});

// Раздача сборок Ad Hoc: приём файла по ключу, закрытая ссылка, замена старой сборки.

import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { createInstallServer } from "../install/server.js";

const uploadKey = "u".repeat(40);
const linkKey = "l".repeat(40);
const ipa = (seed) => Buffer.concat([Buffer.from("PK\x03\x04"), Buffer.from(seed), randomBytes(200_000)]);

let dir;
let server;
let url;

async function listen(options) {
  const created = createInstallServer({ dir, origin: "https://example.test/", uploadKey, linkKey, maxBytes: 300_000, ...options });
  await new Promise((resolve) => created.listen(0, "127.0.0.1", resolve));
  return { created, address: `http://127.0.0.1:${created.address().port}` };
}

function upload(body, headers = {}, address = url) {
  return fetch(`${address}/install/upload`, {
    method: "PUT",
    body,
    headers: {
      Authorization: `Bearer ${uploadKey}`,
      "X-App-Version": "0.1.0",
      "X-App-Build": "210.1",
      "X-App-SHA256": createHash("sha256").update(body).digest("hex"),
      ...headers,
    },
  });
}
const files = async () => (await readdir(dir)).filter((name) => name.endsWith(".ipa"));

before(async () => {
  dir = await mkdtemp(join(tmpdir(), "idre-install-"));
  const started = await listen();
  server = started.created;
  url = started.address;
});
after(async () => {
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
  await rm(dir, { recursive: true, force: true });
});

test("пока сборки нет, страница открывается без кнопки, а файлов нет", async () => {
  const page = await fetch(`${url}/install/${linkKey}/`);
  assert.equal(page.status, 200);
  const html = await page.text();
  assert.match(html, /Сборки пока нет/);
  assert.match(html, /class="button"[^>]* hidden>/);
  assert.equal((await fetch(`${url}/install/${linkKey}/manifest.plist`)).status, 404);
  assert.equal((await fetch(`${url}/install/${linkKey}/IdreCup.ipa`)).status, 404);
});

test("без верного ключа файл не принимается", async () => {
  for (const Authorization of ["", "Bearer x", `Bearer ${linkKey}`, uploadKey]) {
    assert.equal((await upload(ipa("a"), { Authorization })).status, 404);
  }
  assert.deepEqual(await files(), []);
});

test("битый, чужой и слишком большой файл не принимается и не остаётся на диске", async () => {
  assert.equal((await upload(ipa("a"), { "X-App-SHA256": "0".repeat(64) })).status, 400);
  assert.equal((await upload(Buffer.from("это не архив"))).status, 400);
  assert.equal((await upload(ipa("a"), { "X-App-Build": "<b>" })).status, 400);
  const big = await upload(Buffer.alloc(400_000, "PK")).catch(() => ({ status: 413 })); // сервер может закрыть связь раньше
  assert.equal(big.status, 413);
  assert.deepEqual(await files(), []);
});

test("сборка принимается, и iPhone получает ссылку, описание и тот же файл", async () => {
  const body = ipa("первая");
  const answer = await upload(body);
  assert.equal(answer.status, 200);
  assert.deepEqual(await answer.json(), { ok: true, build: "210.1", size: body.length });

  const page = await fetch(`${url}/install/${linkKey}/`);
  assert.equal(page.headers.get("cache-control"), "private, no-store");
  assert.equal(page.headers.get("referrer-policy"), "no-referrer");
  const html = await page.text();
  const link = html.match(/href="([^"]+)"/)[1].replaceAll("&#38;", "&");
  assert.equal(link, `itms-services://?action=download-manifest&url=${encodeURIComponent(`https://example.test/install/${linkKey}/manifest.plist`)}`);
  assert.match(html, /сборка 210\.1/);
  assert.doesNotMatch(html, /\{\{|class="button"[^>]* hidden>/);

  const manifest = await (await fetch(`${url}/install/${linkKey}/manifest.plist`)).text();
  assert.match(manifest, new RegExp(`<string>https://example\\.test/install/${linkKey}/IdreCup\\.ipa</string>`));
  assert.match(manifest, /<key>bundle-identifier<\/key><string>com\.idemonter\.idrecup<\/string>/);

  const file = await fetch(`${url}/install/${linkKey}/IdreCup.ipa`);
  assert.equal(Number(file.headers.get("content-length")), body.length);
  assert.ok(Buffer.from(await file.arrayBuffer()).equals(body));
});

test("новая сборка заменяет старую, неудачная отправка её не портит", async () => {
  const body = ipa("вторая");
  assert.equal((await upload(body, { "X-App-Build": "211.1" })).status, 200);
  assert.equal((await files()).length, 1);
  assert.equal((await upload(ipa("третья"), { "X-App-SHA256": "0".repeat(64) })).status, 400);
  const file = await fetch(`${url}/install/${linkKey}/IdreCup.ipa`);
  assert.ok(Buffer.from(await file.arrayBuffer()).equals(body));
});

test("чужая ссылка и ключ отправки вместо ключа ссылки ничего не открывают", async () => {
  for (const path of ["/", "/install", "/install/", "/install/upload", `/install/${uploadKey}/`, `/install/${"x".repeat(40)}/IdreCup.ipa`, `/install/${linkKey}/build.json`, `/install/${linkKey}/..%2fbuild.json`]) {
    assert.equal((await fetch(url + path)).status, 404, path);
  }
});

test("без ключей, с короткими или одинаковыми ключами раздача выключена", async () => {
  for (const options of [{ uploadKey: "", linkKey: "" }, { uploadKey: "short" }, { linkKey: uploadKey }]) {
    const { created, address } = await listen(options);
    assert.equal((await upload(ipa("a"), {}, address)).status, 404);
    assert.equal((await fetch(`${address}/install/${options.linkKey || linkKey}/`)).status, 404);
    assert.equal((await fetch(`${address}/health`)).status, 200);
    created.closeAllConnections();
    await new Promise((resolve) => created.close(resolve));
  }
});

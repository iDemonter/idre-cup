// Профиль отдельно от кубка: профиль без кубка, один телефон в двух кубках, устройства, код возврата,
// удаление профиля и вход через Apple.
// Нужен Postgres: TEST_DATABASE_URL=postgres://user:pass@host/db npm test

import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { after, before, test } from "node:test";
import { APPLE_KEYS_URL } from "../src/apple.js";
import { migrate } from "../src/migrate.js";
import { freshDb, lap, options, startServer, tinyPng } from "./support.js";

// Вместо Apple: своя пара ключей. Сервер берёт открытый ключ через fetcher, как брал бы у Apple.
const AUDIENCE = "com.idemonter.idrecup";
const apple = generateKeyPairSync("rsa", { modulusLength: 2048 });
const impostor = generateKeyPairSync("rsa", { modulusLength: 2048 });
const jwk = { ...apple.publicKey.export({ format: "jwk" }), kid: "test-1", use: "sig", alg: "RS256" };
const asked = [];
async function fakeFetch(url) {
  asked.push(url);
  if (url === APPLE_KEYS_URL) return new Response(JSON.stringify({ keys: [jwk] }));
  return new Response("нет", { status: 404 });
}

const part = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
function appleToken(claims, { key = apple.privateKey, header = {} } = {}) {
  const now = Math.floor(Date.now() / 1000);
  const head = part({ alg: "RS256", kid: "test-1", ...header });
  const body = part({ iss: "https://appleid.apple.com", aud: AUDIENCE, iat: now, exp: now + 600, ...claims });
  return `${head}.${body}.${sign("RSA-SHA256", Buffer.from(`${head}.${body}`), key).toString("base64url")}`;
}

let db;
let server;
let call;

/** Весь вход через Apple, как его делает телефон: nonce у сервера → токен «от Apple» → вход. */
async function appleSignIn(subject, { token, name, device, claims = {}, signing } = {}) {
  const issued = (await call("POST", "/v1/auth/apple/nonce")).body;
  const identityToken = appleToken({ sub: subject, nonce: issued.requestNonce, ...claims }, signing);
  const reply = await call("POST", "/v1/auth/apple", { token, body: { identityToken, nonce: issued.nonce, name, device } });
  return { ...reply, identityToken, nonce: issued.nonce };
}

const count = async (table, where = "true", values = []) =>
  (await db.query(`select count(*)::int as count from ${table} where ${where}`, values)).rows[0].count;
const today = () => new Date().toISOString().slice(0, 10);

before(async () => {
  if (options.skip) return;
  db = await freshDb("profiles_test");
  await migrate(db, () => {});
  server = await startServer(db, { fetcher: fakeFetch });
  call = server.call;
});

after(async () => {
  server?.close();
  await db?.end();
});

test("профиль без кубка: имя → ключ, трек, курорты и аватар работают, запросы кубка ждут кубка", options, async () => {
  assert.equal((await call("POST", "/v1/profile", { body: {} })).status, 400);
  const created = await call("POST", "/v1/profile", { body: { name: " Анна ", device: "iPhone Анны" } });
  assert.equal(created.status, 201);
  assert.equal(created.body.profile.name, "Анна");
  assert.deepEqual(created.body.cups, []);
  assert.equal(created.body.activeCup, null);
  const token = created.body.token;

  const profile = await call("GET", "/v1/profile", { token });
  assert.equal(profile.status, 200);
  assert.equal(profile.body.profile.id, created.body.profile.id);
  assert.equal(profile.body.profile.avatar, null);

  // Трек принимается без кубка.
  const start = Math.floor(Date.now() / 1000) - 1000;
  const track = lap(start, { peakSpeed: 18 });
  const sent = await call("POST", "/v1/tracks", { token, body: { points: track } });
  assert.equal(sent.status, 200);
  assert.equal(sent.body.saved, track.length);
  assert.equal((await call("POST", "/v1/tracks", { token, body: { points: track.slice(0, 50) } })).body.saved, 0);
  assert.ok(Math.abs((await call("GET", "/v1/tracks/last", { token })).body.last - track.at(-1)[0]) < 0.01);

  // Курорты и состояние курорта — тоже.
  const resorts = await call("GET", "/v1/resorts", { token });
  assert.equal(resorts.status, 200);
  assert.ok(resorts.body.resorts.length > 1);
  assert.equal((await call("GET", `/v1/resorts/${resorts.body.resorts[0].id}`, { token })).status, 200);
  const conditions = await call("GET", "/v1/conditions", { token });
  assert.equal(conditions.status, 200);
  assert.equal(conditions.body.matched, "default");

  // Аватар профиля.
  const put = await fetch(`${server.base}/v1/profile/avatar`, {
    method: "PUT",
    headers: { authorization: `Bearer ${token}`, "content-type": "image/png" },
    body: tinyPng,
  });
  assert.deepEqual(await put.json(), { avatar: 1 });
  const picture = await fetch(`${server.base}/v1/profile/avatar?v=1`, { headers: { authorization: `Bearer ${token}` } });
  assert.equal(picture.headers.get("content-type"), "image/png");
  assert.deepEqual(Buffer.from(await picture.arrayBuffer()), tinyPng);
  assert.equal((await call("GET", "/v1/profile", { token })).body.profile.avatar, 1);
  assert.equal((await call("DELETE", "/v1/profile/avatar", { token })).body.avatar, null);
  assert.equal((await call("GET", "/v1/profile/avatar", { token })).status, 404);

  // Запросам кубка нужен кубок. /v1/me отвечает по-старому: так нынешнее приложение узнаёт, что его нет в кубке.
  for (const path of ["/v1/day", "/v1/standings", "/v1/season", "/v1/live", "/v1/duels"]) {
    const reply = await call("GET", path, { token });
    assert.equal(reply.status, 409, path);
    assert.equal(reply.body.error, "no_active_cup");
  }
  const me = await call("GET", "/v1/me", { token });
  assert.equal(me.status, 401);
  assert.equal(me.body.error, "bad_token");

  // Без ключа и с чужим ключом профиль не открыть.
  assert.equal((await call("GET", "/v1/profile")).body.error, "no_token");
  assert.equal((await call("GET", "/v1/profile", { token: "not-a-key" })).body.error, "bad_token");
});

test("один телефон в двух кубках: трек загружен один раз, день виден в обоих", options, async () => {
  const ivan = (await call("POST", "/v1/profile", { body: { name: "Иван" } })).body;
  const token = ivan.token;

  // Свой кубок с уже имеющимся ключом: тот же профиль, новый ключ не выдаётся.
  const first = await call("POST", "/v1/profile/cups", { token, body: { cupName: "Семья", startsOn: today() } });
  assert.equal(first.status, 201);
  assert.equal(first.body.me.name, "Иван");
  assert.equal(first.body.me.isAdmin, true);
  assert.equal(first.body.token, undefined);
  await call("POST", "/v1/join", { body: { code: first.body.cup.code, name: "Олег" } });

  // Чужой кубок: вход по коду тем же ключом.
  const maria = (await call("POST", "/v1/cups", { body: { cupName: "Друзья", name: "Мария", startsOn: today() } })).body;
  const second = await call("POST", "/v1/profile/cups/join", { token, body: { code: maria.cup.code.toLowerCase() } });
  assert.equal(second.status, 201);
  assert.equal(second.body.me.name, "Иван");
  assert.equal(second.body.me.isAdmin, false);
  assert.notEqual(second.body.me.id, first.body.me.id, "в каждом кубке своё участие");
  assert.equal(await count("riders", "name = 'Иван'"), 1, "личность одна");
  // Повторный вход в тот же кубок ничего не добавляет.
  const repeat = await call("POST", "/v1/profile/cups/join", { token, body: { code: maria.cup.code } });
  assert.equal(repeat.status, 200);
  assert.equal(repeat.body.me.id, second.body.me.id);

  // Выбран кубок, в который вошли последним.
  assert.equal((await call("GET", "/v1/me", { token })).body.cup.id, maria.cup.id);
  const cups = await call("GET", "/v1/profile/cups", { token });
  assert.deepEqual(cups.body.cups.map((item) => [item.cup.name, item.active]), [["Семья", false], ["Друзья", true]]);
  assert.equal(cups.body.activeCup, maria.cup.id);

  // Трек уходит один раз.
  const start = Math.floor(Date.now() / 1000) - 1000;
  const track = lap(start, { peakSpeed: 20 });
  assert.equal((await call("POST", "/v1/tracks", { token, body: { points: track } })).body.saved, track.length);

  const inSecond = await call("GET", "/v1/day", { token });
  assert.deepEqual(inSecond.body.rows.map((row) => [row.name, row.runs, row.speedPoints]), [["Иван", 1, 10], ["Мария", 0, 0]]);
  assert.equal((await call("GET", "/v1/day", { token: maria.token })).body.rows[0].name, "Иван", "друзья видят его день");

  // Переключаемся на первый кубок: тот же день, те же цифры, точек в базе столько же.
  assert.equal((await call("PUT", "/v1/profile/active-cup", { token, body: { cup: "нет" } })).status, 404);
  assert.equal((await call("PUT", "/v1/profile/active-cup", { token, body: { cup: maria.me.id } })).status, 404);
  const switched = await call("PUT", "/v1/profile/active-cup", { token, body: { cup: first.body.cup.id } });
  assert.equal(switched.body.activeCup, first.body.cup.id);
  assert.equal((await call("GET", "/v1/me", { token })).body.cup.id, first.body.cup.id);
  const inFirst = await call("GET", "/v1/day", { token });
  assert.deepEqual(inFirst.body.rows.map((row) => [row.name, row.runs, row.speedPoints]), [["Иван", 1, 10], ["Олег", 0, 0]]);
  assert.equal(inFirst.body.rows[0].vertical, inSecond.body.rows[0].vertical);
  assert.equal(inFirst.body.rows[0].topSpeed, inSecond.body.rows[0].topSpeed);
  // Повтор тех же точек из другого кубка — всё ещё повтор.
  assert.equal((await call("POST", "/v1/tracks", { token, body: { points: track } })).body.saved, 0);
  assert.equal(await count("track_points", "rider_id = $1", [ivan.profile.id]), track.length, "точки лежат один раз");
  assert.equal((await call("GET", "/v1/standings", { token })).body.rows[0].name, "Иван");
  assert.equal((await call("GET", "/v1/season", { token })).status, 200);

  // Имя занято: телефон уточняет имя для этого кубка.
  const third = (await call("POST", "/v1/cups", { body: { cupName: "Работа", name: "иван" } })).body;
  assert.equal((await call("POST", "/v1/profile/cups/join", { token, body: { code: third.cup.code } })).body.error, "name_taken");
  const named = await call("POST", "/v1/profile/cups/join", { token, body: { code: third.cup.code, name: "Иван Б." } });
  assert.equal(named.status, 201);
  assert.equal(named.body.me.name, "Иван Б.");
  assert.equal((await call("GET", "/v1/profile", { token })).body.profile.name, "Иван", "имя профиля прежнее");

  // Админ убирает его из кубка: телефон переходит в другой кубок профиля, профиль и трек остаются.
  assert.equal((await call("DELETE", `/v1/participants/${named.body.me.id}`, { token: third.token })).status, 200);
  const left = await call("GET", "/v1/profile", { token });
  assert.deepEqual(left.body.cups.map((item) => item.cup.name), ["Семья", "Друзья"]);
  assert.equal(left.body.activeCup, maria.cup.id);
  assert.equal((await call("GET", "/v1/me", { token })).status, 200);
  assert.equal(await count("track_points", "rider_id = $1", [ivan.profile.id]), track.length);
});

test("код группы на первом экране: вместо «истёк» сказано, где его вводят", options, async () => {
  const oleg = (await call("POST", "/v1/cups", { body: { cupName: "Снег", name: "Олег" } })).body;
  // Приложение пробует оба входа подряд и показывает последний ответ: подсказка нужна в обоих.
  for (const path of ["/v1/profile/restore", "/v1/restore"]) {
    const group = await call("POST", path, { body: { code: oleg.cup.code } });
    assert.equal(group.status, 404);
    assert.equal(group.body.error, "no_restore");
    assert.match(group.body.message, /из 8 знаков.+код группы.+«Войти по коду»/);
    const unknown = await call("POST", path, { body: { code: "AAAAAAAA" } });
    assert.equal(unknown.body.message, "Код возврата не подошёл или истёк");
  }
});

test("устройства и код возврата: второй телефон, свой активный кубок у каждого, отключение потерянного", options, async () => {
  const first = (await call("POST", "/v1/profile", { body: { name: "Вера", device: "Старый iPhone" } })).body;
  const cupA = (await call("POST", "/v1/profile/cups", { token: first.token, body: { cupName: "А" } })).body;
  const cupB = (await call("POST", "/v1/profile/cups", { token: first.token, body: { cupName: "Б" } })).body;

  // Код возврата владелец выдаёт сам себе.
  const issued = await call("POST", "/v1/profile/restore-code", { token: first.token });
  assert.match(issued.body.code, /^[A-Z2-9]{8}$/);
  assert.equal(issued.body.hours, 24);
  assert.equal((await call("POST", "/v1/profile/restore", { body: { code: "AAAAAAAA" } })).status, 404);
  const second = await call("POST", "/v1/profile/restore", { body: { code: issued.body.code.toLowerCase(), device: "Новый iPhone" } });
  assert.equal(second.status, 200);
  assert.equal(second.body.profile.id, first.profile.id);
  assert.notEqual(second.body.token, first.token);
  assert.equal((await call("POST", "/v1/profile/restore", { body: { code: issued.body.code } })).status, 404, "код одноразовый");
  // Прежний телефон продолжает работать: это второй телефон, а не замена.
  assert.equal((await call("GET", "/v1/profile", { token: first.token })).status, 200);

  // Активный кубок у каждого телефона свой.
  await call("PUT", "/v1/profile/active-cup", { token: first.token, body: { cup: cupA.cup.id } });
  assert.equal((await call("GET", "/v1/me", { token: first.token })).body.cup.id, cupA.cup.id);
  assert.equal((await call("GET", "/v1/me", { token: second.body.token })).body.cup.id, cupB.cup.id);

  const devices = await call("GET", "/v1/profile/devices", { token: second.body.token });
  assert.deepEqual(devices.body.devices.map((device) => [device.name, device.current]), [["Старый iPhone", false], ["Новый iPhone", true]]);
  assert.ok(devices.body.devices.every((device) => device.createdAt > 0 && device.lastUsedAt > 0));
  assert.deepEqual(devices.body.logins, []);
  const [oldDevice, newDevice] = devices.body.devices;

  // Отключить можно другое устройство, но не своё и не чужое.
  assert.equal((await call("DELETE", `/v1/profile/devices/${newDevice.id}`, { token: second.body.token })).body.error, "current_device");
  assert.equal((await call("DELETE", "/v1/profile/devices/не-uuid", { token: second.body.token })).status, 404);
  const stranger = (await call("POST", "/v1/profile", { body: { name: "Чужой" } })).body;
  assert.equal((await call("DELETE", `/v1/profile/devices/${oldDevice.id}`, { token: stranger.token })).status, 404);
  assert.equal((await call("DELETE", `/v1/profile/devices/${oldDevice.id}`, { token: second.body.token })).status, 200);
  assert.equal((await call("GET", "/v1/profile", { token: first.token })).body.error, "bad_token", "потерянный телефон отключён");
  assert.equal((await call("GET", "/v1/profile/devices", { token: second.body.token })).body.devices.length, 1);

  // Прежний вход по коду (/v1/restore) заменяет телефон, как и раньше, и отдаёт кубок.
  const again = (await call("POST", "/v1/profile/restore-code", { token: second.body.token })).body.code;
  const replaced = await call("POST", "/v1/restore", { body: { code: again } });
  assert.equal(replaced.status, 200);
  assert.equal(replaced.body.cup.id, cupB.cup.id);
  assert.equal((await call("GET", "/v1/me", { token: second.body.token })).status, 401);

  // Код, который админ кубка выдал за участника, телефон к чужому профилю тихо не добавляет:
  // он годится только для прежнего входа, который отключает телефоны владельца.
  const admin = (await call("POST", "/v1/cups", { body: { cupName: "Чужой код", name: "Админ" } })).body;
  const member = (await call("POST", "/v1/join", { body: { code: admin.cup.code, name: "Участник" } })).body;
  const byAdmin = (await call("POST", `/v1/participants/${member.me.id}/restore`, { token: admin.token })).body.code;
  assert.equal((await call("POST", "/v1/profile/restore", { body: { code: byAdmin } })).status, 404);
  assert.equal((await call("GET", "/v1/profile/devices", { token: member.token })).body.devices.length, 1);
  const taken = await call("POST", "/v1/restore", { body: { code: byAdmin } });
  assert.equal(taken.status, 200);
  assert.equal((await call("GET", "/v1/me", { token: member.token })).status, 401, "владелец это видит: его телефон отключён");
  // Свой код, выданный прежним запросом самому себе, второй телефон добавляет.
  const byOwner = (await call("POST", `/v1/participants/${member.me.id}/restore`, { token: taken.body.token })).body.code;
  assert.equal((await call("POST", "/v1/profile/restore", { body: { code: byOwner } })).status, 200);

  // Профилю без кубка прежний запрос ответить не может: код при этом не тратится.
  const code = (await call("POST", "/v1/profile/restore-code", { token: stranger.token })).body.code;
  assert.equal((await call("POST", "/v1/restore", { body: { code } })).status, 404);
  assert.equal((await call("POST", "/v1/profile/restore", { body: { code } })).status, 200);
});

test("имя профиля: меняется в кубках, где совпадало и свободно; прежнее переименование себя меняет и профиль", options, async () => {
  const pavel = (await call("POST", "/v1/profile", { body: { name: "Павел" } })).body;
  const own = (await call("POST", "/v1/profile/cups", { token: pavel.token, body: { cupName: "Свой" } })).body;
  const busy = (await call("POST", "/v1/cups", { body: { cupName: "Занятый", name: "Паша" } })).body;
  await call("POST", "/v1/profile/cups/join", { token: pavel.token, body: { code: busy.cup.code } });
  const nick = (await call("POST", "/v1/cups", { body: { cupName: "С прозвищем", name: "Кто-то" } })).body;
  await call("POST", "/v1/profile/cups/join", { token: pavel.token, body: { code: nick.cup.code, name: "Профессор" } });

  const renamed = await call("PATCH", "/v1/profile", { token: pavel.token, body: { name: "Паша" } });
  assert.equal(renamed.status, 200);
  assert.equal(renamed.body.profile.name, "Паша");
  assert.deepEqual(
    renamed.body.cups.map((item) => [item.cup.name, item.me.name]),
    [["Свой", "Паша"], ["Занятый", "Павел"], ["С прозвищем", "Профессор"]],
  );
  assert.equal((await call("PATCH", "/v1/profile", { token: pavel.token, body: { name: "" } })).status, 400);

  // Нынешнее приложение переименовывает участника: имя профиля идёт следом.
  await call("PUT", "/v1/profile/active-cup", { token: pavel.token, body: { cup: own.cup.id } });
  await call("PATCH", `/v1/participants/${own.me.id}`, { token: pavel.token, body: { name: "Павел П." } });
  assert.equal((await call("GET", "/v1/profile", { token: pavel.token })).body.profile.name, "Павел П.");
});

test("вход через Apple: новый профиль, возвращение на новом телефоне, привязка к имеющемуся ключу", options, async () => {
  const mark = asked.length;
  // Нового человека сервер без имени не создаёт; тот же токен с именем проходит.
  const first = await appleSignIn("apple-user-1", { claims: { email: "person@example.com" } });
  assert.equal(first.status, 409);
  assert.equal(first.body.error, "name_required");
  const created = await call("POST", "/v1/auth/apple", {
    body: { identityToken: first.identityToken, nonce: first.nonce, name: "Нина", device: "iPhone Нины" },
  });
  assert.equal(created.status, 201);
  assert.equal(created.body.result, "created");
  assert.equal(created.body.profile.name, "Нина", "имя ввёл человек");
  assert.deepEqual(created.body.cups, []);
  assert.equal((await call("GET", "/v1/profile", { token: created.body.token })).body.profile.id, created.body.profile.id);
  const stored = JSON.stringify([
    (await db.query("select provider, subject from rider_logins")).rows,
    (await db.query("select name from riders")).rows,
  ]);
  assert.ok(stored.includes("apple-user-1"));
  assert.ok(!stored.includes("example.com"), "почта не хранится");

  // Тот же Apple ID на новом телефоне: тот же профиль, новый ключ, прежний телефон работает.
  const cup = (await call("POST", "/v1/profile/cups", { token: created.body.token, body: { cupName: "Нинин" } })).body;
  const back = await appleSignIn("apple-user-1", { device: "Новый iPhone" });
  assert.equal(back.status, 200);
  assert.equal(back.body.result, "signed_in");
  assert.equal(back.body.profile.id, created.body.profile.id);
  assert.notEqual(back.body.token, created.body.token);
  assert.equal(back.body.activeCup, cup.cup.id);
  assert.equal((await call("GET", "/v1/me", { token: back.body.token })).body.me.id, cup.me.id);
  assert.equal((await call("GET", "/v1/me", { token: created.body.token })).status, 200);
  const devices = (await call("GET", "/v1/profile/devices", { token: back.body.token })).body;
  assert.deepEqual(devices.devices.map((device) => device.name), ["iPhone Нины", "Новый iPhone"]);
  assert.deepEqual(devices.logins.map((login) => login.provider), ["apple"]);

  // Нынешний участник (ключ из /v1/cups) привязывает Apple ID и сохраняет историю.
  const old = (await call("POST", "/v1/cups", { body: { cupName: "Давний кубок", name: "Глеб", startsOn: today() } })).body;
  const track = lap(Math.floor(Date.now() / 1000) - 1000, { peakSpeed: 17 });
  await call("POST", "/v1/tracks", { token: old.token, body: { points: track } });
  const linked = await appleSignIn("apple-user-2", { token: old.token, name: "Другое имя" });
  assert.equal(linked.status, 200);
  assert.equal(linked.body.result, "linked");
  assert.equal(linked.body.token, old.token, "ключ тот же");
  assert.equal(linked.body.profile.name, "Глеб");
  assert.equal(linked.body.activeCup, old.cup.id);
  // Потом он входит через Apple на новом телефоне и видит тот же кубок и тот же день.
  const moved = await appleSignIn("apple-user-2");
  assert.equal(moved.body.result, "signed_in");
  assert.equal((await call("GET", "/v1/me", { token: moved.body.token })).body.me.id, old.me.id);
  assert.equal((await call("GET", "/v1/day", { token: moved.body.token })).body.rows[0].runs, 1);
  // Повторная привязка того же Apple ID к тому же профилю безвредна.
  assert.equal((await appleSignIn("apple-user-2", { token: old.token })).body.result, "linked");
  assert.equal(await count("rider_logins", "subject = 'apple-user-2'"), 1);

  // Apple ID другого профиля к этому не привязывается и профиль молча не подменяет.
  const taken = await appleSignIn("apple-user-1", { token: old.token });
  assert.equal(taken.status, 409);
  assert.equal(taken.body.error, "apple_other_profile");
  // Тот же вход без ключа — осознанный переход в тот профиль.
  const chosen = await call("POST", "/v1/auth/apple", { body: { identityToken: taken.identityToken, nonce: taken.nonce } });
  assert.equal(chosen.body.profile.id, created.body.profile.id);
  // Второй Apple ID к профилю не добавить.
  assert.equal((await appleSignIn("apple-user-3", { token: old.token })).body.error, "apple_already_linked");
  // Негодный ключ в запросе входа — отказ, а не новый профиль.
  assert.equal((await appleSignIn("apple-user-4", { token: "not-a-key", name: "Никто" })).body.error, "bad_token");
  assert.equal(await count("rider_logins", "subject = 'apple-user-4'"), 0);

  // За все эти входы наружу ушёл один запрос: открытые ключи Apple. Дальше они лежат в кеше.
  assert.deepEqual(asked.slice(mark), [APPLE_KEYS_URL]);
});

test("вход через Apple: отказ при неверной подписи, чужом получателе, истёкшем сроке и повторном nonce", options, async () => {
  const riders = await count("riders");
  const logins = await count("rider_logins");
  const refused = async (reply, error) => {
    assert.equal(reply.status, 401, JSON.stringify(reply.body));
    assert.equal(reply.body.error, error);
  };
  const who = { name: "Самозванец" };

  // Подпись чужим ключом под тем же kid.
  await refused(await appleSignIn("apple-bad-1", { ...who, signing: { key: impostor.privateKey } }), "bad_apple_token");
  // Настоящая подпись, но содержимое подменено после подписи.
  const honest = (await call("POST", "/v1/auth/apple/nonce")).body;
  const [head, , signature] = appleToken({ sub: "apple-bad-2", nonce: honest.requestNonce }).split(".");
  const forged = part({
    iss: "https://appleid.apple.com",
    aud: AUDIENCE,
    exp: Math.floor(Date.now() / 1000) + 600,
    sub: "apple-user-1",
    nonce: honest.requestNonce,
  });
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: `${head}.${forged}.${signature}`, nonce: honest.nonce } }), "bad_apple_token");
  // Без подписи («alg: none»), симметричная подпись и незнакомый ключ.
  await refused(await appleSignIn("apple-bad-3", { ...who, signing: { header: { alg: "none" } } }), "bad_apple_token");
  await refused(await appleSignIn("apple-bad-3", { ...who, signing: { header: { alg: "HS256" } } }), "bad_apple_token");
  await refused(await appleSignIn("apple-bad-4", { ...who, signing: { header: { kid: "unknown" } } }), "bad_apple_token");
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: "не токен", nonce: honest.nonce } }), "bad_apple_token");
  await refused(await call("POST", "/v1/auth/apple", { body: { nonce: honest.nonce } }), "bad_apple_token");
  // Токен выдан другому приложению или не Apple.
  await refused(await appleSignIn("apple-bad-5", { ...who, claims: { aud: "com.example.other" } }), "bad_apple_token");
  await refused(await appleSignIn("apple-bad-6", { ...who, claims: { iss: "https://example.com" } }), "bad_apple_token");
  // Срок истёк.
  await refused(await appleSignIn("apple-bad-7", { ...who, claims: { exp: Math.floor(Date.now() / 1000) - 5 } }), "bad_apple_token");

  // nonce: чужой, не наш, отсутствующий, просроченный.
  const other = (await call("POST", "/v1/auth/apple/nonce")).body;
  const forOther = appleToken({ sub: "apple-bad-8", nonce: other.requestNonce });
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: forOther, nonce: honest.nonce, ...who } }), "bad_nonce");
  const selfMade = "nonce-who-nobody-issued";
  const selfToken = appleToken({ sub: "apple-bad-9", nonce: createHash("sha256").update(selfMade).digest("hex") });
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: selfToken, nonce: selfMade, ...who } }), "bad_nonce");
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: appleToken({ sub: "apple-bad-10" }), nonce: honest.nonce, ...who } }), "bad_nonce");
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: forOther, ...who } }), "bad_nonce");
  await db.query("update login_nonces set expires_at = now() - interval '1 second' where nonce_hash = $1", [other.requestNonce]);
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: forOther, nonce: other.nonce, ...who } }), "bad_nonce");

  assert.equal(await count("riders"), riders, "ни один отказ не создал профиль");
  assert.equal(await count("rider_logins"), logins);

  // Повторный nonce: первый вход проходит, тот же токен с тем же nonce второй раз — нет.
  const real = await appleSignIn("apple-user-5", { name: "Зоя" });
  assert.equal(real.status, 201);
  await refused(await call("POST", "/v1/auth/apple", { body: { identityToken: real.identityToken, nonce: real.nonce } }), "bad_nonce");
  assert.equal((await call("GET", "/v1/profile/devices", { token: real.body.token })).body.devices.length, 1, "повтор не выдал второй ключ");
  assert.equal(await count("login_nonces", "nonce_hash = $1", [createHash("sha256").update(real.nonce).digest("hex")]), 0);
});

test("вход через Apple: ключи Apple недоступны — отказ 503, профиль не создаётся", options, async () => {
  const offline = await startServer(db, {
    fetcher: async () => {
      throw new Error("нет связи");
    },
  });
  try {
    const issued = (await offline.call("POST", "/v1/auth/apple/nonce")).body;
    const reply = await offline.call("POST", "/v1/auth/apple", {
      body: { identityToken: appleToken({ sub: "apple-offline", nonce: issued.requestNonce }), nonce: issued.nonce, name: "Офлайн" },
    });
    assert.equal(reply.status, 503);
    assert.equal(reply.body.error, "apple_unavailable");
    assert.equal(await count("rider_logins", "subject = 'apple-offline'"), 0);
  } finally {
    offline.close();
  }
});

test("удаление профиля: владелец стирает профиль вместе с треками, ключами и входом через Apple", options, async () => {
  const lena = await appleSignIn("apple-user-6", { name: "Лена" });
  const token = lena.body.token;
  const riderId = lena.body.profile.id;
  const cup = (await call("POST", "/v1/profile/cups", { token, body: { cupName: "Ленин кубок", startsOn: today() } })).body;
  const guest = (await call("POST", "/v1/join", { body: { code: cup.cup.code, name: "Гость" } })).body;
  const track = lap(Math.floor(Date.now() / 1000) - 1000, { peakSpeed: 19 });
  await call("POST", "/v1/tracks", { token, body: { points: track } });
  await fetch(`${server.base}/v1/profile/avatar`, { method: "PUT", headers: { authorization: `Bearer ${token}`, "content-type": "image/png" }, body: tinyPng });
  assert.equal((await call("GET", "/v1/day", { token: guest.token })).body.rows[0].name, "Лена");
  // Сохранённые итоги события и викторины с её именем (сервер хранит их готовым JSON).
  const entry = (id, name) => ({ id, name, value: 12, goal: null, done: true });
  await db.query("insert into events (cup_id, day, kind, status, starts_at, results) values ($1, current_date, 'best', 'finished', now(), $2)", [
    cup.cup.id,
    JSON.stringify({ awards: [{ id: cup.me.id, points: 3 }], entries: [entry(cup.me.id, "Лена"), entry(guest.me.id, "Гость")] }),
  ]);
  await db.query(
    `insert into games (cup_id, day, kind, status, closes_at, delays, questions, results)
     values ($1, current_date, 'quiz', 'finished', now(), '[]', $2, $3)`,
    [
      cup.cup.id,
      JSON.stringify([
        { text: "Кто сегодня был быстрее всех?", options: ["Гость", "Лена"], correct: 1 },
        { text: "Сколько метров перепада сегодня у Лена?", options: ["200 м", "120 м"], correct: 0 },
      ]),
      JSON.stringify([{ id: cup.me.id, name: "Лена", place: 1, points: 6, score: 900 }, { id: guest.me.id, name: "Гость", place: 2, points: 4, score: 500 }]),
    ],
  );

  // Кубок с другими людьми не остаётся без админа.
  const blocked = await call("DELETE", "/v1/profile", { token });
  assert.equal(blocked.status, 409);
  assert.equal(blocked.body.error, "admin_first");
  assert.equal(await count("track_points", "rider_id = $1", [riderId]), track.length, "отказ ничего не стёр");
  assert.equal((await call("POST", `/v1/participants/${guest.me.id}/admin`, { token })).status, 200);

  assert.equal((await call("DELETE", "/v1/profile", { token })).status, 200);
  assert.equal((await call("GET", "/v1/profile", { token })).body.error, "bad_token");
  assert.equal((await call("GET", "/v1/me", { token })).status, 401);
  assert.equal(await count("track_points", "rider_id = $1", [riderId]), 0);
  assert.equal(await count("rider_keys", "rider_id = $1", [riderId]), 0);
  assert.equal(await count("rider_logins", "rider_id = $1", [riderId]), 0);
  const rider = (await db.query("select name, avatar, deleted_at from riders where id = $1", [riderId])).rows[0];
  assert.equal(rider.name, "Удалён");
  assert.equal(rider.avatar, null);
  assert.ok(rider.deleted_at);
  assert.equal(await count("participants", "rider_id = $1 and (removed_at is null or name = 'Лена')", [riderId]), 0);
  // Имя стёрто и из сохранённых итогов; очки, места и чужие имена остались.
  const saved = JSON.stringify([
    (await db.query("select results from events where cup_id = $1", [cup.cup.id])).rows,
    (await db.query("select results, questions from games where cup_id = $1", [cup.cup.id])).rows,
  ]);
  assert.ok(!saved.includes("Лена"), saved);
  assert.ok(saved.includes("Гость") && saved.includes('"points":6') && saved.includes("у Удалён?"));

  // Из кубка и зачёта она пропала, остальные продолжают.
  const rest = await call("GET", "/v1/me", { token: guest.token });
  assert.deepEqual(rest.body.participants.map((person) => person.name), ["Гость"]);
  assert.deepEqual((await call("GET", "/v1/day", { token: guest.token })).body.rows.map((row) => row.name), ["Гость"]);

  // Тот же Apple ID после удаления — новый, пустой профиль.
  const fresh = await appleSignIn("apple-user-6", { name: "Лена" });
  assert.equal(fresh.status, 201);
  assert.notEqual(fresh.body.profile.id, riderId);
  assert.deepEqual(fresh.body.cups, []);
  assert.equal((await call("GET", "/v1/tracks/last", { token: fresh.body.token })).body.last, null);

  // Одна в своём кубке: удаляется без передачи прав.
  const solo = (await call("POST", "/v1/cups", { body: { cupName: "Одиночный", name: "Соло" } })).body;
  assert.equal((await call("DELETE", "/v1/profile", { token: solo.token })).status, 200);
  assert.equal((await call("GET", "/v1/me", { token: solo.token })).body.error, "bad_token");
  // Опустевший кубок удалён: по его коду не войти, кубка без админа не остаётся.
  assert.equal((await call("POST", "/v1/join", { body: { code: solo.cup.code, name: "Поздний гость" } })).body.error, "no_cup");
  assert.equal(await count("cups", "id = $1", [solo.cup.id]), 0);
  assert.equal(await count("cups", "id = $1", [cup.cup.id]), 1, "кубок, где остались люди, на месте");
});

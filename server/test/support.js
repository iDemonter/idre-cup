// Общее для тестов профилей и миграции: своя схема в тестовой базе, сервер на свободном порту, трек у вершины.
// Файлы тестов идут одновременно, а game.test.js занимает схему public: поэтому у каждого файла своя схема.

import pg from "pg";
import { createApp } from "../src/app.js";

export const databaseUrl = process.env.TEST_DATABASE_URL;
export const options = { skip: databaseUrl ? false : "нет TEST_DATABASE_URL" };

/** Пустая схема с этим именем и пул соединений, который видит только её. */
export async function freshDb(schema) {
  const admin = new pg.Client({ connectionString: databaseUrl });
  await admin.connect();
  await admin.query(`drop schema if exists ${schema} cascade`);
  await admin.query(`create schema ${schema}`);
  await admin.end();
  return new pg.Pool({ connectionString: databaseUrl, max: 5, options: `-c search_path=${schema}` });
}

/** Сервер на свободном порту. Возвращает call(method, path, { token, body }) и close(). */
export async function startServer(db, extra = {}) {
  const app = createApp({ db, version: "test", attemptLimit: 100_000, autoEvents: false, ...extra });
  const server = await new Promise((resolve) => {
    const listening = app.listen(0, () => resolve(listening));
  });
  const base = `http://127.0.0.1:${server.address().port}`;
  async function call(method, path, { token, body } = {}) {
    const res = await fetch(base + path, {
      method,
      headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  }
  return { base, call, app, close: () => server.close() };
}

// Трек у вершины Idre Fjäll: подъём на 200 м и спуск с заданной скоростью, точка в секунду.
export function lap(startSeconds, { peakSpeed, east = 0 }) {
  const points = [];
  const lat0 = 61.8881;
  const lon0 = 12.8587 + east / 52_456;
  let t = startSeconds;
  let north = 0;
  for (let second = 0; second < 280; second += 1) {
    north += 5;
    points.push([t, lat0 + north / 111_320, lon0, 680 + (second / 280) * 200, 5, 5]);
    t += 1;
  }
  let alt = 880;
  while (alt > 680) {
    north -= peakSpeed;
    alt -= peakSpeed * 0.15;
    points.push([t, lat0 + north / 111_320, lon0, alt, peakSpeed, 5]);
    t += 1;
  }
  return points;
}

// Маленькая настоящая картинка PNG (1×1) для аватара.
export const tinyPng = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
  "base64",
);

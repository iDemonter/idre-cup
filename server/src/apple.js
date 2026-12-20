// Вход через Apple: проверка identityToken от Sign in with Apple.
// Токен — это JWT, подписанный Apple (RS256). Открытые ключи Apple лежат по адресу APPLE_KEYS_URL;
// кроме этого запроса сервер к Apple ни за чем не обращается и ничего о людях туда не отправляет.

import { createHash, createPublicKey, timingSafeEqual, verify } from "node:crypto";

export const APPLE_ISSUER = "https://appleid.apple.com";
export const APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys";

const KEYS_TTL_MS = 24 * 3600 * 1000; // ключи Apple меняет редко
const REFETCH_MIN_MS = 60 * 1000; // незнакомый kid: перечитываем ключи, но не чаще раза в минуту

/** Почему токен не принят. code: bad_apple_token (сам токен) или apple_unavailable (не получили ключи). */
export class AppleError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

export const sha256Hex = (text) => createHash("sha256").update(text).digest("hex");

/** Сравнение строк за постоянное время. */
export function sameText(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  return left.length === right.length && timingSafeEqual(left, right);
}

function decodePart(part) {
  try {
    return JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
  } catch {
    return null;
  }
}

/**
 * @param {{ fetcher: typeof fetch, audience: string | string[], now?: () => number }} options
 * audience — идентификатор приложения (bundle id), для которого Apple выдал токен.
 * @returns {(identityToken: unknown) => Promise<{ subject: string, nonce: string | null }>}
 */
export function appleVerifier({ fetcher, audience, now = Date.now }) {
  const audiences = (Array.isArray(audience) ? audience : String(audience ?? "").split(","))
    .map((item) => item.trim())
    .filter(Boolean);
  let keys = new Map();
  let loadedAt = 0;

  async function loadKeys() {
    let json;
    try {
      const response = await fetcher(APPLE_KEYS_URL, { headers: { accept: "application/json" }, signal: AbortSignal.timeout(10_000) });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      json = await response.json();
    } catch {
      // Ключи, которым меньше суток, остаются в силе: Apple мог не ответить на минуту.
      if (keys.size > 0 && now() - loadedAt < KEYS_TTL_MS) return;
      throw new AppleError("apple_unavailable", "Не удалось получить ключи Apple, попробуйте ещё раз");
    }
    const fresh = new Map();
    for (const jwk of Array.isArray(json?.keys) ? json.keys : []) {
      if (jwk?.kty !== "RSA" || typeof jwk.kid !== "string") continue;
      if (jwk.use && jwk.use !== "sig") continue;
      try {
        fresh.set(jwk.kid, createPublicKey({ key: jwk, format: "jwk" }));
      } catch {
        // ключ, который Node не понял, просто пропускаем
      }
    }
    if (fresh.size === 0) {
      if (keys.size > 0 && now() - loadedAt < KEYS_TTL_MS) return;
      throw new AppleError("apple_unavailable", "Не удалось получить ключи Apple, попробуйте ещё раз");
    }
    keys = fresh;
    loadedAt = now();
  }

  let lastAttempt = 0;
  async function keyFor(kid) {
    const expired = now() - loadedAt > KEYS_TTL_MS;
    if ((expired || !keys.has(kid)) && (keys.size === 0 || now() - lastAttempt > REFETCH_MIN_MS)) {
      lastAttempt = now();
      await loadKeys();
    }
    // Ключи старше суток, а новые получить не удалось: не входим, пока Apple не ответит.
    if (now() - loadedAt > KEYS_TTL_MS) throw new AppleError("apple_unavailable", "Не удалось получить ключи Apple, попробуйте ещё раз");
    return keys.get(kid) ?? null;
  }

  return async function verifyIdentityToken(identityToken) {
    const bad = (why) => new AppleError("bad_apple_token", `Apple ID не подтверждён: ${why}`);
    if (typeof identityToken !== "string" || identityToken.length > 8192) throw bad("нет токена");
    const parts = identityToken.split(".");
    if (parts.length !== 3) throw bad("токен не разобрать");
    const header = decodePart(parts[0]);
    const claims = decodePart(parts[1]);
    if (!header || !claims || typeof header !== "object" || typeof claims !== "object") throw bad("токен не разобрать");
    // Только RS256: так подписывает Apple. Алгоритм из токена на выбор проверки не влияет.
    if (header.alg !== "RS256" || typeof header.kid !== "string") throw bad("неизвестная подпись");

    const key = await keyFor(header.kid);
    if (!key) throw bad("неизвестный ключ подписи");
    let signed = false;
    try {
      signed = verify("RSA-SHA256", Buffer.from(`${parts[0]}.${parts[1]}`), key, Buffer.from(parts[2], "base64url"));
    } catch {
      signed = false;
    }
    if (!signed) throw bad("подпись не сошлась");

    if (claims.iss !== APPLE_ISSUER) throw bad("чужой издатель");
    const tokenAudiences = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
    if (audiences.length === 0 || !tokenAudiences.some((item) => typeof item === "string" && audiences.includes(item))) {
      throw bad("токен выдан другому приложению");
    }
    if (!Number.isFinite(claims.exp) || claims.exp * 1000 <= now()) throw bad("срок токена истёк");
    if (typeof claims.sub !== "string" || claims.sub.length < 1 || claims.sub.length > 255) throw bad("нет идентификатора");
    return { subject: claims.sub, nonce: typeof claims.nonce === "string" ? claims.nonce : null };
  };
}

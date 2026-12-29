/**
 * Checks an asset token at the edge, then streams the file or returns its signed URL.
 *
 * It uses only web standards (Request, Response, fetch, Web Crypto), so one file runs on Cloudflare
 * Workers, Deno, Vercel, Netlify, Supabase and Node. Every setting is read from `env`, and a missing
 * one refuses the request.
 *
 * @module priv/edge/asset_edge
 * @example
 * import { createAssetEdge } from "./asset_edge.js";
 * export default { fetch: (request, env) => createAssetEdge(env)(request) };
 */

const HEADER = "v4.public.";
const SIGNATURE_LENGTH = 64;
const FORWARDED = ["range", "if-match", "if-range"];
const RETURNED = ["content-type", "content-length", "content-range", "etag"];
const PASSED_ON = [200, 206, 403, 404, 412, 416];

const list = (value) =>
  (value ?? "")
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);

const refusal = (status) => ({ status });

/* ---------- Answers ---------- */

const corsHeaders = (request, { ALLOWED_ORIGINS }) => {
  const origin = request.headers.get("origin"),
    allowed = list(ALLOWED_ORIGINS);
  return origin && (allowed.includes(origin) || allowed.includes("*"))
    ? {
        "access-control-allow-origin": origin,
        "access-control-allow-methods": "GET",
        "access-control-allow-headers": ["authorization", ...FORWARDED].join(", "),
        "access-control-expose-headers": "ETag, Content-Range, Content-Length, Accept-Ranges",
        "access-control-max-age": "600",
        vary: "origin",
      }
    : { vary: "origin" };
};

/** no-transform keeps the host from compressing the file, which would break resuming */
const answer = (status, body, headers) =>
  new Response(body, {
    status,
    headers: { "cache-control": "private, no-store, no-transform", ...headers },
  });

/* ---------- Checking the token here ---------- */

const fromBase64Url = (text) =>
  Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (char) =>
    char.charCodeAt(0),
  );

const littleEndian64 = (number) => {
  const bytes = new Uint8Array(8);
  new DataView(bytes.buffer).setBigUint64(0, BigInt(number), true);
  return bytes;
};

const concat = (parts) => {
  const joined = new Uint8Array(parts.reduce((total, { length }) => total + length, 0));
  parts.reduce((offset, part) => {
    joined.set(part, offset);
    return offset + part.length;
  }, 0);
  return joined;
};

/** PASETO signs a count, then each piece with its length. The footer and assertion are empty */
const signedBytes = (message) => {
  const pieces = [new TextEncoder().encode(HEADER), message, new Uint8Array(), new Uint8Array()];
  return concat([
    littleEndian64(pieces.length),
    ...pieces.flatMap((piece) => [littleEndian64(piece.length), piece]),
  ]);
};

const isSignedBy = async (key, signature, bytes) => {
  const imported = await crypto.subtle.importKey(
    "raw",
    fromBase64Url(key),
    { name: "Ed25519" },
    false,
    ["verify"],
  );
  return crypto.subtle.verify({ name: "Ed25519" }, imported, signature, bytes);
};

const readClaims = async (token, keys) => {
  if (!token.startsWith(HEADER)) return undefined;
  const raw = fromBase64Url(token.slice(HEADER.length)),
    message = raw.slice(0, -SIGNATURE_LENGTH),
    signature = raw.slice(-SIGNATURE_LENGTH),
    bytes = signedBytes(message),
    checks = await Promise.all(keys.map((key) => isSignedBy(key, signature, bytes)));
  return checks.includes(true) ? JSON.parse(new TextDecoder().decode(message)) : undefined;
};

const isCurrent = ({ typ, exp }) => typ === "asset" && Date.parse(exp) > Date.now();

/** Quick, but a token works until it expires, even after its holder lost access */
const checkHere = async (token, { PASETO_PUBLIC_KEYS }) => {
  const keys = list(PASETO_PUBLIC_KEYS);
  if (keys.length === 0) return refusal(503);
  const claims = await readClaims(token, keys).catch(() => undefined);
  if (!claims || !isCurrent(claims)) return refusal(401);
  return { url: claims.url, key: claims.key, size: claims.size, type: undefined };
};

/* ---------- Asking the server ---------- */

const askServer = async (token, { AUTH_URL, EDGE_SECRET }) => {
  if (!AUTH_URL || !EDGE_SECRET) return refusal(503);
  const response = await fetch(AUTH_URL, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${EDGE_SECRET}` },
      body: JSON.stringify({ token }),
    }).catch(() => undefined),
    body = response?.ok ? await response.json().catch(() => undefined) : undefined;

  if (!body) return refusal(503);
  if (body.active !== true) return refusal(401);
  return { url: body.origin_url, size: body.size, type: body.content_type };
};

/* ---------- Sending the file ---------- */

const pick = (headers, names) =>
  Object.fromEntries(
    names.filter((name) => headers.has(name)).map((name) => [name, headers.get(name)]),
  );

const isKnownHost = (url, { ORIGIN_HOSTS }) =>
  URL.canParse(url) && list(ORIGIN_HOSTS).includes(new URL(url).host);

const fromUrl = async (request, { url, type }) => {
  const response = await fetch(url, {
    method: "GET",
    headers: { ...pick(request.headers, FORWARDED), "accept-encoding": "identity" },
    redirect: "manual",
    signal: request.signal,
  }).catch(() => undefined);

  if (!response || !PASSED_ON.includes(response.status)) return answer(502);
  return answer(response.status, response.ok ? response.body : null, {
    ...pick(response.headers, RETURNED),
    ...(type && { "content-type": type }),
    "accept-ranges": "bytes",
  });
};

const bucketHeaders = ({ httpEtag, httpMetadata, size, range }, ranged) => {
  const offset = range?.offset ?? 0,
    length = range?.length ?? size - offset;
  return {
    etag: httpEtag,
    "accept-ranges": "bytes",
    "content-length": String(ranged ? length : size),
    "content-type": httpMetadata?.contentType ?? "application/octet-stream",
    ...(ranged && { "content-range": `bytes ${offset}-${offset + length - 1}/${size}` }),
  };
};

/** Reads from a Cloudflare R2 bucket bound as BUCKET, so the edge needs no signed URL */
const fromBucket = async (request, { key, size }, { BUCKET }) => {
  const { headers } = request,
    ranged = /^bytes=\d+-\d*$/.test(headers.get("range") ?? ""),
    start = Number(/\d+/.exec(headers.get("range") ?? "")?.[0]);

  if (ranged && start >= size) return answer(416, null, { "content-range": `bytes */${size}` });
  const object = await BUCKET.get(key, { onlyIf: headers, ...(ranged && { range: headers }) });
  if (!object) return answer(404);
  if (!object.body) return answer(412);
  return answer(ranged ? 206 : 200, object.body, bucketHeaders(object, ranged));
};

const deliver = (request, file, env) => {
  if (env.BUCKET && file.key) return fromBucket(request, file, env);
  if (!isKnownHost(file.url, env)) return answer(502);
  if (env.DELIVER === "url")
    return answer(200, JSON.stringify({ url: file.url }), { "content-type": "application/json" });
  return fromUrl(request, file);
};

/* ---------- The function ---------- */

const respond = async (request, env) => {
  const [_all, token] = /^Bearer (.+)$/.exec(request.headers.get("authorization") ?? "") ?? [];

  if (request.method === "OPTIONS") return answer(204);
  if (request.method !== "GET") return answer(405);
  if (!token) return answer(401);

  const file = await (env.VERIFY === "local" ? checkHere : askServer)(token, env);
  return file.status ? answer(file.status) : deliver(request, file, env);
};

const createAssetEdge = (env) => async (request) => {
  const response = await respond(request, env);
  Object.entries(corsHeaders(request, env)).forEach(([name, value]) =>
    response.headers.set(name, value),
  );
  return response;
};

export { createAssetEdge };

/**
 * The edge function on every host, and the server's own streaming over HTTP/2.
 *
 * @module test/edge/edge_test
 * @example
 * // MOTO_SERVER=path/to/moto_server node --test test/edge/edge.test.mjs
 */
import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { connect } from "node:http2";
import { after, before, describe, it } from "node:test";
import { createAssetEdge } from "../../priv/edge/asset_edge.js";
import { publicKey, sign } from "./paseto.mjs";
import { startStack, url } from "./stack.mjs";
import { verify } from "./verify_paseto.js";

const { ports, stop } = await startStack();
const app = url(ports.app);
const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");
const unique = (name) => `${name}-${randomBytes(6).toString("hex")}`;
const slow = { hits: 0, open: () => {}, asked: [] };

/** An origin that sends 3 bytes, then waits */
const origin = createServer(async (request, response) => {
  slow.hits += 1;
  slow.asked.push(request.headers);
  response.writeHead(200, { "content-type": "text/plain" });
  response.write("abc");
  await new Promise((resolve) => (slow.open = resolve));
  response.end("def");
});

before(() => new Promise((resolve) => origin.listen(4900, "127.0.0.1", resolve)));
after(() => {
  origin.closeAllConnections();
  origin.close();
  stop();
});

const allow = (user, tags) =>
  fetch(`${app}/people/${user}`, {
    method: "PUT",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ tags }),
  });

/** Stores a file and gives a new user a grant for it */
const granted = async ({ bytes = Buffer.from("0123456789"), size, storage = "s3" } = {}) => {
  const [id, user] = [unique("asset"), unique("user")];
  if (size) await fetch(`${app}/random/${storage}/${id}/${size}`, { method: "PUT" });
  else await fetch(`${app}/files/${storage}/${id}`, { method: "PUT", body: bytes });
  await allow(user, ["reports"]);
  const response = await fetch(`${app}/${storage}/grants`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-user": user },
    body: JSON.stringify({ asset_id: id }),
  });
  assert.equal(response.status, 200);
  return { id, user, grant: await response.json() };
};

const ask = (address, token, headers = {}) =>
  fetch(address, { headers: { ...(token && { authorization: `Bearer ${token}` }), ...headers } });

const soon = (seconds = 60) => new Date(Date.now() + seconds * 1000).toISOString();
const claims = (fields) => ({ typ: "asset", exp: soon(), size: 6, ...fields });
const slowToken = (key = "asset key", fields = {}) =>
  sign(claims({ url: "http://127.0.0.1:4900/file", ...fields }), key);

for (const [host, asks, local] of [
  ["Cloudflare", ports.cloudflare, ports.cloudflareLocal],
  ["Deno", ports.deno, ports.denoLocal],
  ["Node", ports.node, ports.nodeLocal],
]) {
  describe(host, { concurrency: false }, () => {
    it("E1, E2, E6 streams a file, whole and in part", async () => {
      const bytes = randomBytes(700_000);
      const { grant } = await granted({ bytes });
      const whole = await ask(url(asks), grant.token);
      assert.equal(whole.status, 200);
      assert.match(whole.headers.get("cache-control"), /private, no-store, no-transform/);
      assert.equal(sha(Buffer.from(await whole.arrayBuffer())), sha(bytes));

      const part = await ask(url(asks), grant.token, { range: "bytes=699990-", "if-match": grant.etag });
      assert.deepEqual([part.status, part.headers.get("content-range")], [206, "bytes 699990-699999/700000"]);
      assert.deepEqual(Buffer.from(await part.arrayBuffer()), bytes.subarray(-10));

      const changed = await ask(url(asks), grant.token, { range: "bytes=5-", "if-match": '"other"' });
      assert.equal(changed.status, 412);
    });

    it("E3 asks the server, so removed access counts at once", async () => {
      const { user, grant } = await granted();
      assert.equal((await ask(url(asks), grant.token)).status, 200);
      await allow(user, []);
      assert.equal((await ask(url(asks), grant.token)).status, 401);
    });

    it("E4, E5 checks tokens by itself, with an old and a new key", async () => {
      const good = [slowToken("asset key"), slowToken("old key")];
      for (const token of good) {
        const response = await ask(url(local), token);
        slow.open();
        assert.deepEqual([response.status, await response.text()], [200, "abcdef"]);
      }

      const [head, body] = [good[0].slice(0, 10), Buffer.from(good[0].slice(10), "base64url")];
      body[5] ^= 1;
      const bad = [
        slowToken("unknown key"),
        slowToken("asset key", { exp: soon(-1) }),
        slowToken("asset key", { typ: "access" }),
        head + body.toString("base64url"),
        "v4.public.short",
        "v4.public.%%%",
        "nonsense",
      ];
      const hits = slow.hits;
      const refused = await Promise.all(bad.map((token) => ask(url(local), token)));
      assert.deepEqual(refused.map(({ status }) => status), bad.map(() => 401));
      assert.equal((await ask(url(local))).status, 401);
      assert.equal(slow.hits, hits);
    });

    it("E4 accepts a token signed by Elixir", async () => {
      const { grant } = await granted();
      // No URL in this token and no bucket here, so passing the check ends in 502, not 401
      assert.equal((await ask(url(local), grant.token)).status, 502);
    });

    it("E7 sends the first bytes before the origin has finished", async () => {
      const response = await ask(url(local), slowToken());
      const reader = response.body.getReader();
      const { value } = await reader.read();
      assert.equal(Buffer.from(value).toString(), "abc");
      slow.open();
      assert.equal(Buffer.from((await reader.read()).value).toString(), "def");
      assert.equal(slow.asked.at(-1).authorization, undefined);
    });

    it("E9 fetches only from known hosts", async () => {
      const token = slowToken("asset key", { url: `http://127.0.0.1:${ports.app}/people/x` });
      assert.equal((await ask(url(local), token)).status, 502);
      assert.equal((await ask(url(local), slowToken("asset key", { url: "file:///etc/passwd" }))).status, 502);
    });

    it("E11 answers preflight for allowed origins only", async () => {
      const preflight = (from) => fetch(url(asks), { method: "OPTIONS", headers: { origin: from } });
      const allowed = await preflight("http://allowed.test");
      assert.equal(allowed.headers.get("access-control-allow-origin"), "http://allowed.test");
      assert.match(allowed.headers.get("access-control-allow-headers"), /authorization.*range.*if-match/);
      assert.match(allowed.headers.get("access-control-expose-headers"), /ETag, Content-Range/);
      assert.equal((await preflight("http://other.test")).headers.get("access-control-allow-origin"), null);
    });
  });
}

describe("settings", () => {
  const call = (env, adapters) =>
    createAssetEdge(env, adapters)(new Request("http://edge", { headers: { authorization: `Bearer ${slowToken()}` } }));

  it("E10 refuses when the server is down or a setting is missing", async () => {
    const down = { AUTH_URL: "http://127.0.0.1:1", EDGE_SECRET: "x", ORIGIN_HOSTS: "127.0.0.1:4900" };
    const hits = slow.hits;
    assert.equal((await call(down)).status, 503);
    assert.equal((await call({})).status, 503);
    assert.equal((await call({}, { verify })).status, 503);
    assert.equal((await call({ PASETO_PUBLIC_KEYS: publicKey("asset key") }, { verify })).status, 502);
    assert.equal((await call({ AUTH_URL: `${app}/s3/verify`, EDGE_SECRET: "wrong" })).status, 503);
    assert.equal(slow.hits, hits);
  });

  it("E12 returns the signed URL only after the check", async () => {
    const { user, grant } = await granted();
    const response = await ask(url(ports.cloudflareUrl), grant.token);
    const { url: signed } = await response.json();
    assert.equal(await (await fetch(signed)).text(), "0123456789");
    await allow(user, []);
    const refused = await ask(url(ports.cloudflareUrl), grant.token);
    assert.deepEqual([refused.status, await refused.text()], [401, ""]);
  });

  it("reads from an R2 bucket without a signed URL", async () => {
    const token = sign(claims({ key: "r2/file.txt", size: 10 }), "asset key");
    const get = (headers) => ask(url(ports.cloudflareBucket), token, headers);
    const whole = await get();
    const etag = whole.headers.get("etag");
    assert.deepEqual([whole.status, await whole.text()], [200, "0123456789"]);
    const part = await get({ range: "bytes=4-", "if-match": etag });
    assert.deepEqual(
      [part.status, part.headers.get("content-range"), await part.text()],
      [206, "bytes 4-9/10", "456789"],
    );
    assert.equal((await get({ range: "bytes=4-", "if-match": '"other"' })).status, 412);
    assert.equal((await get({ range: "bytes=10-" })).status, 416);
    const missing = sign(claims({ key: "r2/none.txt", size: 10 }), "asset key");
    assert.equal((await ask(url(ports.cloudflareBucket), missing)).status, 404);
  });
});

describe("the server over HTTP/2", () => {
  const open = () => connect(`https://127.0.0.1:${ports.appTls}`, { rejectUnauthorized: false });

  const get = (session, storage, token, headers = {}) =>
    new Promise((resolve, reject) => {
      const stream = session.request({ ":path": `/${storage}/stream`, authorization: `Bearer ${token}`, ...headers });
      const hash = createHash("sha256");
      const seen = { size: 0 };
      stream.on("response", (got) => (seen.headers = got));
      stream.on("data", (data) => {
        hash.update(data);
        seen.size += data.length;
      });
      stream.on("end", () => resolve({ ...seen, sha: hash.digest("hex") }));
      stream.on("error", reject);
    });

  for (const storage of ["local", "s3"]) {
    it(`S1, S8 streams a ${storage} file uncompressed`, async () => {
      const bytes = Buffer.alloc(3_000_000, "text that would compress well ");
      const { grant } = await granted({ bytes, storage });
      const session = open();
      const all = await get(session, storage, grant.token, { "accept-encoding": "gzip" });
      const part = await get(session, storage, grant.token, { range: "bytes=2999990-", "if-match": grant.etag });
      assert.equal(session.alpnProtocol, "h2");
      assert.deepEqual([all.headers[":status"], all.sha, all.headers["content-encoding"]], [200, sha(bytes), undefined]);
      assert.deepEqual([part.headers[":status"], part.sha], [206, sha(bytes.subarray(-10))]);
      session.close();
    });

    it(`S5, S7 keeps memory flat for ten ${storage} downloads, and cleans up`, async () => {
      const size = Number(process.env.STREAM_MB ?? 50) * 1_000_000;
      const { grant } = await granted({ size, storage });
      const memory = async (query = "") => (await fetch(`${app}/memory${query}`)).json();
      const { token } = grant;
      const idle = await memory("?settle");
      const session = open();
      const seen = { peak: 0 };
      const timer = setInterval(async () => (seen.peak = Math.max(seen.peak, (await memory()).total)), 100);
      const all = await Promise.all(Array.from({ length: 10 }, () => get(session, storage, token)));
      clearInterval(timer);
      assert.ok(all.every((one) => one.size === size));
      const grown = (seen.peak - idle.total) / 1e6;
      console.log(`${storage}: 10 x ${size / 1e6} MB raised memory by ${grown.toFixed(0)} MB`);
      assert.ok(grown < 100, `grew ${grown} MB`);

      const quitter = session.request({ ":path": `/${storage}/stream`, authorization: `Bearer ${token}` });
      await new Promise((resolve) => quitter.once("data", resolve));
      quitter.close();
      session.destroy();
      await new Promise((resolve) => setTimeout(resolve, 1500));
      const left = (await memory()).processes - idle.processes;
      assert.ok(left <= 5, `${left} processes left`);
    });
  }
});

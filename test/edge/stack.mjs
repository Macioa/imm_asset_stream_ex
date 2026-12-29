/**
 * Starts everything the edge and browser tests talk to: a local S3 server, the test app, and the edge
 * function on Cloudflare's runtime, Deno and Node. No Docker.
 *
 * MOTO_SERVER names the moto_server program (pip install "moto[server]==5.1.22").
 *
 * @module test/edge/stack
 * @example
 * // Prints "ready" and runs until it is stopped
 * // node test/edge/stack.mjs
 */
import { execFileSync, spawn } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { publicKey } from "./paseto.mjs";

const HERE = fileURLToPath(new URL(".", import.meta.url));
const ROOT = resolve(HERE, "../..");
const WINDOWS = process.platform === "win32";

const PORTS = {
  s3: 5566, app: 4700, appTls: 4743,
  cloudflare: 4801, cloudflareUrl: 4802, cloudflareLocal: 4803, cloudflareBucket: 4804,
  deno: 4811, denoLocal: 4812, node: 4821, nodeLocal: 4822,
};

const url = (port) => `http://127.0.0.1:${port}`;

/** The test's own slow origin listens on 4900 */
const SHARED = {
  AUTH_URL: `${url(PORTS.app)}/s3/verify`,
  EDGE_SECRET: "edge secret",
  ORIGIN_HOSTS: `127.0.0.1:${PORTS.s3},127.0.0.1:4900`,
  ALLOWED_ORIGINS: "http://allowed.test,*".split(",")[0],
  PASETO_PUBLIC_KEYS: [publicKey("old key"), publicKey("asset key")].join(","),
};

const isOpen = (port) =>
  new Promise((done) => {
    const socket = connect(port, "127.0.0.1");
    socket.once("connect", () => (socket.destroy(), done(true)));
    socket.once("error", () => done(false));
  });

const waitFor = async (port, name, until = Date.now() + 40_000) => {
  if (await isOpen(port)) return;
  if (Date.now() > until) throw new Error(`${name} did not start`);
  await new Promise((done) => setTimeout(done, 200));
  return waitFor(port, name, until);
};

const startStack = async ({ origins = SHARED.ALLOWED_ORIGINS, log = process.env.STACK_LOG } = {}) => {
  const children = [];
  const dir = mkdtempSync(join(tmpdir(), "asset-edge-"));
  const shared = { ...SHARED, ALLOWED_ORIGINS: origins };

  const run = (command, args, options = {}) => {
    const child = spawn(command, args, { cwd: ROOT, stdio: ["pipe", log ? "inherit" : "ignore", log ? "inherit" : "ignore"], ...options });
    child.on("error", (error) => console.error(command, error.message));
    children.push(child);
  };

  const stop = () => {
    children.forEach(({ pid }) => {
      try {
        if (WINDOWS) execFileSync("taskkill", ["/PID", String(pid), "/T", "/F"], { stdio: "ignore" });
        else process.kill(pid);
      } catch {
        // Already gone
      }
    });
    rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  };

  /** Passes the verify adapter, as the docs tell an app to */
  const addVerify = (target) => {
    const index = join(target, "index.js");
    const code = readFileSync(index, "utf8").replace(
      /createAssetEdge\(((?:[\w.]|\(\))+)\)/,
      "createAssetEdge($1, { verify })",
    );
    cpSync(join(HERE, "verify_paseto.js"), join(target, "verify_paseto.js"));
    writeFileSync(index, `import { verify } from "./verify_paseto.js";\n${code}`);
  };

  /** The same files `mix imm_asset_stream.gen.edge` writes */
  const edgeFiles = (host, name, local) => {
    const target = join(dir, name);
    cpSync(join(ROOT, "priv/edge/hosts", host), target, { recursive: true });
    cpSync(join(ROOT, "priv/edge/asset_edge.js"), join(target, "asset_edge.js"));
    writeFileSync(join(target, "package.json"), '{ "type": "module" }');
    if (local) addVerify(target);
    return target;
  };

  const wrangler = join(HERE, "node_modules/wrangler/bin/wrangler.js");
  const cloudflare = (port, vars, { bucket = false, local = bucket } = {}) => {
    const cwd = edgeFiles("cloudflare", `cloudflare-${port}`, local);
    const lines = Object.entries({ ...shared, ...vars }).map(([name, value]) => `${name} = "${value}"`);
    const binding = bucket ? '[[r2_buckets]]\nbinding = "BUCKET"\nbucket_name = "test-assets"\n' : "";
    writeFileSync(
      join(cwd, "wrangler.toml"),
      `name = "edge-${port}"\nmain = "index.js"\ncompatibility_date = "2026-01-01"\n${binding}[vars]\n${lines.join("\n")}\n`,
    );
    if (bucket) {
      writeFileSync(join(cwd, "file.txt"), "0123456789");
      execFileSync(
        process.execPath,
        [wrangler, "r2", "object", "put", "test-assets/r2/file.txt", "--file", "file.txt", "--content-type", "text/plain", "--local"],
        { cwd, stdio: log ? "inherit" : "ignore" },
      );
    }
    run(process.execPath, [wrangler, "dev", "--port", String(port), "--ip", "127.0.0.1", "--inspector-port", String(port + 1000)], { cwd });
  };

  const plain = (host, port, { local = false } = {}) => {
    const cwd = edgeFiles(host, `${host}-${port}`, local);
    const env = { ...process.env, ...shared, PORT: String(port) };
    if (host === "node") return run(process.execPath, ["index.js"], { cwd, env });
    return run(process.execPath, [join(HERE, "node_modules/deno/bin.cjs"), "run", "-A", "index.js"], { cwd, env });
  };

  try {
    run(process.env.MOTO_SERVER ?? "moto_server", ["-H", "127.0.0.1", "-p", String(PORTS.s3)]);
    execFileSync(
      "openssl",
      ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=localhost",
        "-keyout", join(dir, "key.pem"), "-out", join(dir, "cert.pem")],
      { stdio: "ignore" },
    );
    await waitFor(PORTS.s3, "S3");
    run("mix", ["run", "test/support/serve.exs"], {
      shell: WINDOWS,
      env: { ...process.env, MIX_ENV: "test", TLS_DIR: dir, APP_PORT: String(PORTS.app), TLS_PORT: String(PORTS.appTls) },
    });
    cloudflare(PORTS.cloudflare, {});
    cloudflare(PORTS.cloudflareUrl, { DELIVER: "url" });
    cloudflare(PORTS.cloudflareLocal, {}, { local: true });
    cloudflare(PORTS.cloudflareBucket, {}, { bucket: true });
    plain("deno", PORTS.deno);
    plain("deno", PORTS.denoLocal, { local: true });
    plain("node", PORTS.node);
    plain("node", PORTS.nodeLocal, { local: true });
    await Promise.all(Object.entries(PORTS).map(([name, port]) => waitFor(port, name)));
  } catch (error) {
    stop();
    throw error;
  }

  return { ports: PORTS, url, stop };
};

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { stop } = await startStack({ origins: process.env.STACK_ORIGINS });
  process.on("SIGINT", () => (stop(), process.exit()));
  process.on("SIGTERM", () => (stop(), process.exit()));
  process.on("disconnect", () => (stop(), process.exit()));
  process.on("message", () => (stop(), process.exit()));
  console.log("ready");
  process.send?.("ready");
}

export { startStack, url };

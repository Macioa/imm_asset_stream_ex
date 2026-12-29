/**
 * Signs tokens with the same keys as the Elixir test app, so a test can put anything in one.
 *
 * @module test/edge/paseto
 * @example
 * import { publicKey, sign } from "./paseto.mjs";
 * sign({ typ: "asset", exp: "2030-01-01T00:00:00Z", url: "http://127.0.0.1:4900/file" }, "asset key");
 */
import { createHash, createPrivateKey, createPublicKey, sign as signBytes } from "node:crypto";

const HEADER = "v4.public.";
/** What comes before a raw Ed25519 seed in the format Node reads */
const PKCS8 = Buffer.from("302e020100300506032b657004220420", "hex");

const privateKey = (name) =>
  createPrivateKey({
    key: Buffer.concat([PKCS8, createHash("sha256").update(name).digest()]),
    format: "der",
    type: "pkcs8",
  });

const publicKey = (name) => createPublicKey(privateKey(name)).export({ format: "jwk" }).x;

const length = (number) => {
  const bytes = Buffer.alloc(8);
  bytes.writeBigUInt64LE(BigInt(number));
  return bytes;
};

const sign = (claims, name) => {
  const message = Buffer.from(JSON.stringify(claims));
  const pieces = [Buffer.from(HEADER), message, Buffer.alloc(0), Buffer.alloc(0)];
  const bytes = Buffer.concat([length(4), ...pieces.flatMap((piece) => [length(piece.length), piece])]);
  return HEADER + Buffer.concat([message, signBytes(null, bytes, privateKey(name))]).toString("base64url");
};

export { publicKey, sign };

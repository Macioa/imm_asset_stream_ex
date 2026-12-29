/**
 * A verify adapter for the tests: checks PASETO v4.public tokens with the keys in PASETO_PUBLIC_KEYS.
 * An app brings its own.
 *
 * @module test/edge/verify_paseto
 * @example
 * import { verify } from "./verify_paseto.js";
 * createAssetEdge(env, { verify });
 */
const HEADER = "v4.public.";
const SIGNATURE_LENGTH = 64;

const fromBase64Url = (text) =>
  Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (char) => char.charCodeAt(0));

const littleEndian64 = (number) => {
  const bytes = new Uint8Array(8);
  new DataView(bytes.buffer).setBigUint64(0, BigInt(number), true);
  return [...bytes];
};

/** PASETO signs a count, then each piece with its length. The footer and assertion are empty */
const signedBytes = (message) => {
  const pieces = [new TextEncoder().encode(HEADER), message, [], []];
  return Uint8Array.from([
    ...littleEndian64(pieces.length),
    ...pieces.flatMap((piece) => [...littleEndian64(piece.length), ...piece]),
  ]);
};

const isSignedBy = async (key, signature, bytes) => {
  const algorithm = { name: "Ed25519" };
  const imported = await crypto.subtle.importKey("raw", fromBase64Url(key), algorithm, false, ["verify"]);
  return crypto.subtle.verify(algorithm, imported, signature, bytes);
};

const readClaims = async (token, keys) => {
  if (!token.startsWith(HEADER)) return undefined;
  const raw = fromBase64Url(token.slice(HEADER.length));
  const message = raw.slice(0, -SIGNATURE_LENGTH);
  const bytes = signedBytes(message);
  const checks = await Promise.all(keys.map((key) => isSignedBy(key, raw.slice(-SIGNATURE_LENGTH), bytes)));
  return checks.includes(true) ? JSON.parse(new TextDecoder().decode(message)) : undefined;
};

const verify = async (token, { PASETO_PUBLIC_KEYS }) => {
  if (!PASETO_PUBLIC_KEYS) throw new Error("PASETO_PUBLIC_KEYS is missing");
  const claims = await readClaims(token, PASETO_PUBLIC_KEYS.split(",")).catch(() => undefined);
  return claims?.typ === "asset" && Date.parse(claims.exp) > Date.now() ? claims : undefined;
};

export { verify };

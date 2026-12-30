import { assertEquals, assert, assertStringIncludes } from "jsr:@std/assert@1";
import {
  normalizeKey, digestInput, formatKey, maskKey, validateKeyFormat, keyEntropyBits, hmacDigest,
  randomFromAlphabet, signSnapshot, verifySnapshot, base64UrlEncode, DEFAULT_KEY_FORMAT,
} from "../_shared/paidkit.ts";

Deno.test("normalizeKey canonicalizes case, whitespace and separators", () => {
  assertEquals(normalizeKey("  lstn-plus-abcd-efgh-ijkl-mnop "), "LSTN-PLUS-ABCD-EFGH-IJKL-MNOP");
  assertEquals(normalizeKey("LSTN—PLUS–ABCD  EFGH"), "LSTN-PLUS-ABCD-EFGH");
  assertEquals(digestInput(normalizeKey("LSTN-PLUS-ABCD")), "LSTNPLUSABCD");
});

Deno.test("key format validation enforces entropy and alphabet", () => {
  assertEquals(validateKeyFormat(DEFAULT_KEY_FORMAT), null);
  assert(keyEntropyBits(DEFAULT_KEY_FORMAT) >= 80);
  assert(validateKeyFormat({ ...DEFAULT_KEY_FORMAT, segmentCount: 2, segmentLength: 4 }) !== null);
  assert(validateKeyFormat({ ...DEFAULT_KEY_FORMAT, charset: "abc" }) !== null);
  assert(validateKeyFormat({ ...DEFAULT_KEY_FORMAT, charset: "AAAA" }) !== null);
  assert(validateKeyFormat({ ...DEFAULT_KEY_FORMAT, prefix: "bad prefix" }) !== null);
});

Deno.test("generated keys use configured format and pass validation", () => {
  const key = formatKey(DEFAULT_KEY_FORMAT, "plus");
  assert(/^LSTN-PLUS(-[A-HJ-NP-Z2-9]{4}){4}$/.test(key), key);
  const masked = maskKey(key);
  assertStringIncludes(masked, "••••");
  assert(!masked.includes(key.split("-").slice(-4).join("-")), "mask must not expose the body");
  assertEquals(normalizeKey(key.toLowerCase()), key);
});

Deno.test("random sampling is within the alphabet and deterministic length", () => {
  const value = randomFromAlphabet(DEFAULT_KEY_FORMAT.charset, 64);
  assertEquals(value.length, 64);
  for (const ch of value) assert(DEFAULT_KEY_FORMAT.charset.includes(ch));
});

Deno.test("HMAC digest is keyed, stable and separator-insensitive", async () => {
  const a = await hmacDigest("pepper-a", "LSTN-PLUS-AAAA-BBBB");
  const b = await hmacDigest("pepper-a", "LSTN-PLUS-AAAA-BBBB");
  const c = await hmacDigest("pepper-b", "LSTN-PLUS-AAAA-BBBB");
  const d = await hmacDigest("pepper-a", "lstnplusaaaabbbb");
  assertEquals(a, b);
  assertEquals(a, d);
  assert(a !== c);
  assertEquals(a.length, 64);
});

Deno.test("Ed25519 snapshot signing verifies and rejects tampering", async () => {
  const pub = "MCowBQYDK2VwAyEATAPEpaLdunzfZBbtGeOHMp/MXqwXR/1lbhExQ7JAw+I=";
  const priv = "MC4CAQAwBQYDK2VwBCIEIGEdJCYfcKgvqyGSCPa5Et+rEIjwLbgaN5ZPZ5Dt7RRi";
  const input = {
    accountId: "auth0|abc", planId: "pro", planName: "Listenify Pro", planIcon: "sparkles", planColor: "#BF5AF2",
    features: ["stylekit", "sing"], issuedAt: 100, expiresAt: 200, isLifetime: false, offlineValidUntil: 150, version: 1,
  };
  const signed = await signSnapshot(input, priv);
  assert(await verifySnapshot(signed.payload, signed.signature, pub));
  const tampered = base64UrlEncode(new TextEncoder().encode(
    JSON.stringify({ ...JSON.parse(new TextDecoder().decode(base64UrlDecodeSafe(signed.payload))), plan_id: "unlimited" }),
  ));
  assertEquals(await verifySnapshot(tampered, signed.signature, pub), false);
  assertEquals(await verifySnapshot(signed.payload, base64UrlEncode(new Uint8Array(64)), pub), false);
});

function base64UrlDecodeSafe(value: string): Uint8Array {
  const pad = value.length % 4 === 0 ? "" : "=".repeat(4 - (value.length % 4));
  const bin = atob(value.replace(/-/g, "+").replace(/_/g, "/") + pad);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

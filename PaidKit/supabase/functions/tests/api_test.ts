import { assert, assertEquals, assertNotEquals, assertStringIncludes } from "jsr:@std/assert@1";
import {
  API_PREFIX, apiRelativePath, claimCorsHeaders, constantTimeEqual, credentialVerifier, generateCredentialKeyId,
  generateGenerationSecret, isStepUpFresh, jwtIssuedAt, parseAllowedOrigins, parsePagination, parsePublicKeyBytes,
  planRank, routeSegments, sanitizeText,
} from "../_shared/api_pure.ts";

Deno.test("apiRelativePath resolves function URL prefixes and version segment", () => {
  assertEquals(API_PREFIX, "/pk-api/v1");
  assertEquals(apiRelativePath("/functions/v1/pk-api/v1/health"), "/health");
  assertEquals(apiRelativePath("/functions/v1/pk-api/v1/keys/abc/revoke/"), "/keys/abc/revoke");
  assertEquals(apiRelativePath("/pk-api/v1/me"), "/me");
  assertEquals(apiRelativePath("/pk-api"), "/");
  assertEquals(routeSegments("/admin/keys/abc/revoke"), ["admin", "keys", "abc", "revoke"]);
});

Deno.test("generation credentials have high entropy, a prefix and distinct ids", () => {
  const a = generateGenerationSecret();
  const b = generateGenerationSecret();
  assert(a.startsWith("pkgen_"));
  assert(a.length >= 48);
  assertNotEquals(a, b);
  const id = generateCredentialKeyId();
  assert(id.startsWith("pkcred_"));
  assertNotEquals(id, generateCredentialKeyId());
});

Deno.test("credential verifier is keyed HMAC-SHA256 and constant-time comparable", async () => {
  const secret = generateGenerationSecret();
  const a = await credentialVerifier("pepper-a", secret);
  const b = await credentialVerifier("pepper-a", secret);
  const c = await credentialVerifier("pepper-b", secret);
  const d = await credentialVerifier("pepper-a", generateGenerationSecret());
  assertEquals(a, b);
  assertEquals(a.length, 64);
  assertNotEquals(a, c);
  assertNotEquals(a, d);
  assert(constantTimeEqual(a, b));
  assert(!constantTimeEqual(a, c));
  assert(!constantTimeEqual(a, a.slice(1)));
});

Deno.test("claim CORS is exact-origin only and never wildcard", () => {
  const allowed = ["https://dylans2010.github.io"];
  const ok = claimCorsHeaders("https://dylans2010.github.io", allowed);
  assertEquals(ok["Access-Control-Allow-Origin"], "https://dylans2010.github.io");
  assertStringIncludes(ok["Access-Control-Allow-Headers"], "authorization");
  assert(!ok["Access-Control-Allow-Headers"].toLowerCase().includes("x-pk-generation-key"));
  assertEquals(ok["Access-Control-Allow-Headers"].includes("*"), false);
  const denied = claimCorsHeaders("https://evil.example", allowed);
  assertEquals(denied["Access-Control-Allow-Origin"], undefined);
  assertEquals(denied["Access-Control-Allow-Methods"], "POST, OPTIONS");
  const missing = claimCorsHeaders(null, allowed);
  assertEquals(missing["Access-Control-Allow-Origin"], undefined);
  assertEquals(parseAllowedOrigins("https://a.example/, https://b.example"), ["https://a.example", "https://b.example"]);
});

Deno.test("step-up freshness checks token age", () => {
  const now = 1_800_000_000_000;
  assert(isStepUpFresh(Math.floor(now / 1000) - 60, now));
  assert(!isStepUpFresh(Math.floor(now / 1000) - 601, now));
  assert(!isStepUpFresh(Math.floor(now / 1000) + 60, now));
  assert(!isStepUpFresh(undefined, now));
});

Deno.test("jwtIssuedAt decodes payload iat without verification", () => {
  const header = btoa(JSON.stringify({ alg: "HS256", typ: "JWT" })).replace(/=+$/, "");
  const payload = btoa(JSON.stringify({ sub: "admin", iat: 12345 })).replace(/=+$/, "");
  assertEquals(jwtIssuedAt(`${header}.${payload}.sig`), 12345);
  assertEquals(jwtIssuedAt("bad"), null);
});

Deno.test("input helpers trim, bound and paginate", () => {
  assertEquals(sanitizeText("  hello\u0000world  ", 20), "hello world");
  assertEquals(sanitizeText("", 20), null);
  assertEquals(parsePagination({ limit: 999, offset: -3 }), { limit: 200, offset: 0 });
  assertEquals(parsePagination({}), { limit: 50, offset: 0 });
  const bytes = parsePublicKeyBytes("AQID");
  assertEquals([...bytes], [1, 2, 3]);
});

Deno.test("plan ranking never depends on price strings", () => {
  assertEquals(planRank("free"), 0);
  assert(planRank("plus") < planRank("pro"));
  assert(planRank("pro") < planRank("premium"));
  assert(planRank("premium") < planRank("unlimited"));
  assert(planRank("unlimited") < planRank("one"));
  assertEquals(planRank("unknown"), 0);
});

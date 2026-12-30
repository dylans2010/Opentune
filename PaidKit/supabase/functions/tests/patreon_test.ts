import { assertEquals, assert, assertStringIncludes, assertNotEquals } from "jsr:@std/assert@1";
import {
  md5Hex, hmacMd5Hex, constantTimeEqual, verifyPatreonWebhookSignature,
  generateOpaqueState, sha256Hex, encryptTokenBlob, decryptTokenBlob,
  readPatreonEnv, patreonEnvPresence, validatePatreonConfig, validateCreatorUrl,
  buildPatreonAuthorizeURL, parseIdentityMemberships, resolveMappedPlan,
  evaluatePatreonMembership, parseWebhookPayload, webhookDedupeKey, nextPageUrl,
  type PatreonTierMapping,
} from "../_shared/patreon_pure.ts";

// All fixtures below are synthetic. No live Patreon credentials or API calls.

Deno.test("MD5 and HMAC-MD5 match known vectors", () => {
  assertEquals(md5Hex(""), "d41d8cd98f00b204e9800998ecf8427e");
  assertEquals(md5Hex("abc"), "900150983cd24fb0d6963f7d28e17f72");
  assertEquals(hmacMd5Hex("key", "The quick brown fox jumps over the lazy dog"), "80070713463e7749b90c2dc24911e275");
  assert(constantTimeEqual("abcd", "abcd"));
  assertEquals(constantTimeEqual("abcd", "abce"), false);
  assertEquals(constantTimeEqual("abcd", "abc"), false);
});

Deno.test("webhook signature verification uses exact raw bytes and constant-time compare", () => {
  const secret = "fixture-webhook-secret";
  const body = new TextEncoder().encode('{"data":{"id":"member-1","type":"member"}}');
  const good = hmacMd5Hex(secret, body);
  assert(verifyPatreonWebhookSignature(secret, body, good));
  assert(verifyPatreonWebhookSignature(secret, body, good.toUpperCase()));
  assert(verifyPatreonWebhookSignature(secret, body, `md5=${good}`));
  assertEquals(verifyPatreonWebhookSignature(secret, body, "0".repeat(32)), false);
  assertEquals(verifyPatreonWebhookSignature("other-secret", body, good), false);
  // Whitespace changes invalidate the signature because the raw body changed.
  const reordered = new TextEncoder().encode('{ "data": {"id":"member-1","type":"member"} }');
  assertEquals(verifyPatreonWebhookSignature(secret, reordered, good), false);
  assertEquals(verifyPatreonWebhookSignature(secret, body, ""), false);
  assertEquals(verifyPatreonWebhookSignature(secret, body, "not-hex"), false);
  assertEquals(verifyPatreonWebhookSignature("", body, good), false);
});

Deno.test("hardcoded Patreon secret is never needed for fixture tests", () => {
  // Fixtures are obviously fake values.
  assert(verifyPatreonWebhookSignature("patreon-test-secret", new Uint8Array([123, 125]), hmacMd5Hex("patreon-test-secret", new Uint8Array([123, 125]))));
});

Deno.test("OAuth state is unpredictable, opaque and hashed before storage", async () => {
  const a = generateOpaqueState(32);
  const b = generateOpaqueState(32);
  assertNotEquals(a, b);
  assert(/^[A-Za-z0-9_-]{43}$/.test(a), a);
  const hashA = await sha256Hex(a);
  const hashB = await sha256Hex(b);
  assertEquals(hashA.length, 64);
  assertNotEquals(hashA, hashB);
  assert(!hashA.includes(a));
});

Deno.test("tokens encrypt with AES-GCM and never contain plaintext", async () => {
  const secret = "fixture-client-secret";
  const blob = {
    access_token: "fixture-access-token-value",
    refresh_token: "fixture-refresh-token-value",
    expires_at: 2000000000,
    scopes: ["identity", "identity.memberships"],
  };
  const encrypted = await encryptTokenBlob(secret, blob);
  assert(!encrypted.includes("fixture-access-token-value"));
  assert(!encrypted.includes("fixture-refresh-token-value"));
  const parsed = JSON.parse(encrypted) as { v: number; iv: string; ciphertext: string };
  assertEquals(parsed.v, 1);
  assertEquals(await decryptTokenBlob(secret, encrypted), blob);
  let failed = false;
  try {
    await decryptTokenBlob("wrong-secret", encrypted);
  } catch {
    failed = true;
  }
  assert(failed, "decryption with a different secret must fail");
  const encryptedAgain = await encryptTokenBlob(secret, blob);
  assertNotEquals(encryptedAgain, encrypted, "fresh IV per encryption");
});

Deno.test("environment helpers report presence only", () => {
  const empty: Record<string, string> = {};
  const full: Record<string, string> = {
    PATREON_CLIENT_ID: "fixture-client-id",
    PATREON_CLIENT_SECRET: "fixture-secret",
    PATREON_REDIRECT_URI: "https://example.supabase.co/functions/v1/pk-patreon-callback",
    PATREON_WEBHOOK_SECRET: "fixture-webhook-secret",
  };
  assertEquals(readPatreonEnv((k) => empty[k]), null);
  assertEquals(patreonEnvPresence((k) => empty[k]), { client_id: false, client_secret: false, redirect_uri: false, webhook_secret: false });
  assertEquals(readPatreonEnv((k) => full[k])?.clientId, "fixture-client-id");
  assertEquals(patreonEnvPresence((k) => ({ ...full, PATREON_CLIENT_SECRET: "" })[k]), {
    client_id: true, client_secret: false, redirect_uri: true, webhook_secret: true,
  });
});

Deno.test("authorization URL requests only identity scopes and exact redirect/state", () => {
  const url = new URL(buildPatreonAuthorizeURL({
    clientId: "fixture-client-id",
    redirectUri: "https://example.supabase.co/functions/v1/pk-patreon-callback",
    state: "fixture-state",
  }));
  assertEquals(url.origin + url.pathname, "https://www.patreon.com/oauth2/authorize");
  assertEquals(url.searchParams.get("response_type"), "code");
  assertEquals(url.searchParams.get("client_id"), "fixture-client-id");
  assertEquals(url.searchParams.get("redirect_uri"), "https://example.supabase.co/functions/v1/pk-patreon-callback");
  assertEquals(url.searchParams.get("scope"), "identity identity.memberships");
  assertEquals(url.searchParams.get("state"), "fixture-state");
});

Deno.test("configuration validation accepts valid values and rejects unsafe input", () => {
  const mappings: PatreonTierMapping[] = [
    { tier_id: "tier-1", plan_id: "plus", precedence: 10, is_enabled: true },
  ];
  const valid = { campaign_id: "123456", creator_url: "https://www.patreon.com/listenify" };
  assertEquals(validatePatreonConfig(valid, mappings), null);
  assert(validatePatreonConfig({ ...valid, campaign_id: "bad id!" }, mappings) !== null);
  assert(validatePatreonConfig({ ...valid, creator_url: "http://www.patreon.com/listenify" }, mappings) !== null);
  assert(validatePatreonConfig({ ...valid, creator_url: "https://evil.example/listenify" }, mappings) !== null);
  assert(validatePatreonConfig({ ...valid, creator_url: "https://www.patreon.com/" }, mappings) !== null);
  assert(validatePatreonConfig({ ...valid, creator_url: "https://user:pass@www.patreon.com/listenify" }, mappings) !== null);
  assert(validatePatreonConfig(valid, [...mappings, { ...mappings[0], plan_id: "pro" }]) !== null);
  assert(validatePatreonConfig(valid, [{ ...mappings[0], plan_id: "BAD PLAN" }]) !== null);
  assert(validatePatreonConfig(valid, [{ ...mappings[0], precedence: -1 }]) !== null);
  assert(validateCreatorUrl("https://patreon.com/listenify") === null);
});

function identityDoc(members: Array<Record<string, unknown>>, tiers: Array<Record<string, unknown>> = []) {
  return {
    data: {
      id: "user-1",
      type: "user",
      relationships: { memberships: { data: members.map((m) => ({ id: m.id, type: "member" })) } },
    },
    included: [
      ...members.map((m) => ({ type: "member", ...m })),
      ...tiers.map((t) => ({ type: "tier", ...t })),
    ],
  };
}

Deno.test("identity parsing filters by user and verified campaign and extracts entitled tiers", () => {
  const doc = identityDoc([
    {
      id: "member-1",
      attributes: { patron_status: "active_patron", last_charge_status: "Paid", next_charge_date: "2027-01-30T00:00:00.000+00:00" },
      relationships: {
        user: { data: { id: "user-1", type: "user" } },
        campaign: { data: { id: "campaign-1", type: "campaign" } },
        currently_entitled_tiers: { data: [{ id: "tier-2", type: "tier" }, { id: "tier-1", type: "tier" }] },
      },
    },
    {
      id: "member-other-campaign",
      attributes: { patron_status: "active_patron" },
      relationships: {
        user: { data: { id: "user-1", type: "user" } },
        campaign: { data: { id: "campaign-2", type: "campaign" } },
        currently_entitled_tiers: { data: [{ id: "tier-1", type: "tier" }] },
      },
    },
    {
      id: "member-other-user",
      attributes: { patron_status: "active_patron" },
      relationships: {
        user: { data: { id: "user-2", type: "user" } },
        campaign: { data: { id: "campaign-1", type: "campaign" } },
      },
    },
    {
      id: "member-missing-campaign",
      attributes: { patron_status: "active_patron" },
      relationships: {
        user: { data: { id: "user-1", type: "user" } },
        currently_entitled_tiers: { data: [{ id: "tier-1", type: "tier" }] },
      },
    },
  ]);
  const members = parseIdentityMemberships(doc, "user-1", "campaign-1");
  assertEquals(members.length, 1);
  assertEquals(members[0].memberId, "member-1");
  assertEquals(members[0].patronStatus, "active_patron");
  assertEquals(members[0].entitledTierIds, ["tier-1", "tier-2"]);
  assertEquals(members[0].campaignId, "campaign-1");
});

Deno.test("identity parsing tolerates missing relationships", () => {
  const doc = {
    data: { id: "user-1", type: "user" },
    included: [{ type: "member", id: "member-1", attributes: {} }],
  };
  assertEquals(parseIdentityMemberships(doc, "user-1", "campaign-1"), []);
  assertEquals(parseIdentityMemberships({ data: { id: "user-1" } }, "user-1", "campaign-1"), []);
  const noCampaign = identityDoc([{
    id: "member-1",
    attributes: { patron_status: "active_patron" },
    relationships: {
      user: { data: { id: "user-1", type: "user" } },
      currently_entitled_tiers: { data: [{ id: "tier-1", type: "tier" }] },
    },
  }]);
  assertEquals(parseIdentityMemberships(noCampaign, "user-1", "campaign-1"), []);
  assertEquals(parseIdentityMemberships(noCampaign, "user-1", ""), []);
});

const baseMappings: PatreonTierMapping[] = [
  { tier_id: "tier-plus", plan_id: "plus", precedence: 20, is_enabled: true },
  { tier_id: "tier-pro", plan_id: "pro", precedence: 10, is_enabled: true },
  { tier_id: "tier-disabled", plan_id: "unlimited", precedence: 1, is_enabled: false },
  { tier_id: "tier-tie-a", plan_id: "premium", precedence: 30, is_enabled: true },
  { tier_id: "tier-tie-b", plan_id: "one", precedence: 30, is_enabled: true },
];

Deno.test("tier mapping uses enabled mappings, precedence, then plan id", () => {
  assertEquals(resolveMappedPlan(baseMappings, "campaign-1", ["tier-plus", "tier-pro"]).planId, "pro");
  assertEquals(resolveMappedPlan(baseMappings, "campaign-1", ["tier-plus"]).planId, "plus");
  assertEquals(resolveMappedPlan(baseMappings, "campaign-1", ["tier-disabled"]).planId, null);
  assertEquals(resolveMappedPlan(baseMappings, "campaign-1", ["tier-plus", "tier-disabled"]).planId, "plus");
  assertEquals(resolveMappedPlan(baseMappings, "campaign-1", ["tier-tie-b", "tier-tie-a"]).planId, "one");
  assertEquals(resolveMappedPlan(baseMappings, "campaign-1", []).planId, null);
});

function member(attrs: Record<string, unknown>, tiers: string[]): Parameters<typeof evaluatePatreonMembership>[0][number] {
  return {
    memberId: "member-1",
    patronStatus: typeof attrs.patron_status === "string" ? attrs.patron_status : null,
    lastChargeStatus: null,
    lastChargeDate: null,
    nextChargeDate: null,
    willPayAmountCents: null,
    currentlyEntitledAmountCents: null,
    entitledTierIds: tiers,
    campaignId: "campaign-1",
  };
}

Deno.test("verified membership requires active_patron and an enabled mapped tier", () => {
  const verified = evaluatePatreonMembership([member({ patron_status: "active_patron" }, ["tier-pro"])], baseMappings, "campaign-1");
  assertEquals(verified.status, "verified");
  assertEquals(verified.planId, "pro");

  const unknown = evaluatePatreonMembership([member({ patron_status: "active_patron" }, ["tier-unmapped"])], baseMappings, "campaign-1");
  assertEquals(unknown.status, "unknown_tier");
  assertEquals(unknown.planId, null);

  const disabled = evaluatePatreonMembership([member({ patron_status: "active_patron" }, ["tier-disabled"])], baseMappings, "campaign-1");
  assertEquals(disabled.status, "unknown_tier");

  const noTiers = evaluatePatreonMembership([member({ patron_status: "active_patron" }, [])], baseMappings, "campaign-1");
  assertEquals(noTiers.status, "unknown_tier");
});

Deno.test("non-active memberships never grant a plan even with a mapped tier", () => {
  const cancelled = evaluatePatreonMembership([member({ patron_status: "former_patron" }, ["tier-pro"])], baseMappings, "campaign-1");
  assertEquals(cancelled.status, "cancelled");
  assertEquals(cancelled.planId, null);

  const declined = evaluatePatreonMembership([member({ patron_status: "declined_patron" }, ["tier-pro"])], baseMappings, "campaign-1");
  assertEquals(declined.status, "declined");
  assertEquals(declined.planId, null);

  const free = evaluatePatreonMembership([member({ patron_status: "active_patron" }, ["tier-pro"]), member({ patron_status: "free_trial" }, [])].slice(1), baseMappings, "campaign-1");
  assertEquals(free.status, "free_member");
  assertEquals(free.planId, null);

  const none = evaluatePatreonMembership([], baseMappings, "campaign-1");
  assertEquals(none.status, "no_membership");
  assertEquals(none.planId, null);
});

Deno.test("webhook payload parsing and dedupe keys", () => {
  const payload = {
    data: {
      id: "member-1",
      type: "member",
      relationships: {
        user: { data: { id: "user-1", type: "user" } },
        campaign: { data: { id: "campaign-1", type: "campaign" } },
      },
    },
  };
  assertEquals(parseWebhookPayload(payload), { memberId: "member-1", patreonUserId: "user-1", campaignId: "campaign-1" });
  assertEquals(parseWebhookPayload({}), { memberId: null, patreonUserId: null, campaignId: null });

  const body = new TextEncoder().encode(JSON.stringify(payload));
  const withDelivery = webhookDedupeKey("delivery-1", "members:pledge:create", body);
  assertEquals(withDelivery, "delivery:delivery-1");
  assertEquals(webhookDedupeKey("delivery-1", "members:pledge:update", body), "delivery:delivery-1");
  const fingerprintA = webhookDedupeKey(null, "members:pledge:create", body);
  const fingerprintB = webhookDedupeKey(null, "members:pledge:delete", body);
  assertStringIncludes(fingerprintA, "fingerprint:");
  assertNotEquals(fingerprintA, fingerprintB);
  assertEquals(webhookDedupeKey("", "members:pledge:create", body), fingerprintA);
});

Deno.test("pagination links must stay on Patreon API v2", () => {
  assertEquals(nextPageUrl({}), null);
  assertEquals(nextPageUrl({ links: { next: "https://evil.example/steal" } }), null);
  assertEquals(nextPageUrl({ links: { next: "http://www.patreon.com/api/oauth2/v2/identity?page=2" } }), null);
  assertEquals(
    nextPageUrl({ links: { next: "https://www.patreon.com/api/oauth2/v2/identity?page%5Bcursor%5D=abc" } }),
    "https://www.patreon.com/api/oauth2/v2/identity?page%5Bcursor%5D=abc",
  );
});

// PaidKit versioned API v1. One Supabase Edge Function router with shared
// authentication, validation, idempotency and route-specific CORS.
// CORS is granted ONLY to POST/OPTIONS /pk-api/v1/me/fulfillment/claim.

import { buildEntitlementState, planFeatures } from "../_shared/entitlements.ts";
import { hmacDigest, maskKey, normalizeKey } from "../_shared/paidkit.ts";
import {
  buildAuthorizeURL, buildPatreonStatus, getPatreonConfig, getPatreonLinkByAccount,
  getPatreonTierMappings, reconcilePatreonLink, requirePatreonEnv,
} from "../_shared/patreon.ts";
import { generateOpaqueState, patreonEnvPresence, sha256Hex } from "../_shared/patreon_pure.ts";
import {
  apiError, apiJson, apiPreflight, allowedOrigins, clientIp, consumeDeviceChallenge, getConfig, idempotency,
  issueKeys, limitApi, parsePagination, readApiBody, recordSecurityEvent, requestId, requireCredentialManager,
  requireUser, sanitizeText, serviceClient, verifyDeviceProof, verifyGenerationCredential, writeAudit,
} from "../_shared/api.ts";
import {
  API_VERSION, PRODUCTION_CREDENTIAL_NAME, apiRelativePath, credentialVerifier, generateCredentialKeyId,
  generateGenerationSecret, planRank, routeSegments,
} from "../_shared/api_pure.ts";
import {
  FEATURE_FLAGS_CONFIG_KEY, FEATURE_FLAGS_FILE_NAME, diffFeatureFlags, parseFeatureFlagsPlist,
  storedPlistFromConfigValue, type ParsedFeatureFlags,
} from "../_shared/feature_flags.ts";
import { broadcastEntitlementChange, requireAdmin, type AdminIdentity, type Auth0Identity } from "../_shared/server.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

const RPC_ERRORS: Record<string, { code: string; message: string; status: number }> = {
  INVALID_KEY: { code: "INVALID_KEY", message: "This activation key is not valid.", status: 404 },
  KEY_REVOKED: { code: "KEY_REVOKED", message: "This activation key has been revoked.", status: 410 },
  KEY_DISABLED: { code: "KEY_DISABLED", message: "This activation key is disabled.", status: 410 },
  KEY_EXPIRED: { code: "KEY_EXPIRED", message: "This activation key has expired.", status: 410 },
  ACCOUNT_RESTRICTED: { code: "ACCOUNT_RESTRICTED", message: "This key cannot be used by this account.", status: 403 },
  DEVICE_LIMIT_REACHED: { code: "DEVICE_LIMIT_REACHED", message: "This plan already uses all its device slots. Remove a device first.", status: 409 },
  DEVICE_PROOF_REQUIRED: { code: "DEVICE_PROOF_REQUIRED", message: "Register this device and send a valid device proof.", status: 403 },
  REPLACEMENT_REQUIRED: { code: "REPLACEMENT_REQUIRED", message: "A different plan is active. Preview and confirm replacement first.", status: 409 },
  LOWER_PLAN_NOT_ALLOWED: { code: "LOWER_PLAN_NOT_ALLOWED", message: "A lower plan cannot replace the active higher plan.", status: 409 },
  STALE_CONFIRMATION: { code: "STALE_CONFIRMATION", message: "The active plan changed. Request a new preview.", status: 409 },
  PLAN_UNAVAILABLE: { code: "PLAN_UNAVAILABLE", message: "The plan for this key is not available.", status: 409 },
  CONFLICTING_MEMBERSHIP: { code: "CONFLICTING_MEMBERSHIP", message: "The account already has a conflicting membership.", status: 409 },
  CREDENTIAL_ACTIVE_EXISTS: { code: "CREDENTIAL_ACTIVE_EXISTS", message: "An active production credential already exists.", status: 409 },
  CREDENTIAL_NOT_FOUND: { code: "CREDENTIAL_NOT_FOUND", message: "No active credential exists.", status: 404 },
  NOT_FOUND: { code: "NOT_FOUND", message: "The requested record was not found.", status: 404 },
  INVALID_REQUEST: { code: "INVALID_REQUEST", message: "The request is not valid.", status: 400 },
};

function rpcError(error: { message?: string } | null, path: string, req: Request, rid: string): Response | null {
  if (!error) return null;
  const message = String(error.message ?? "");
  for (const key of Object.keys(RPC_ERRORS)) {
    if (message.includes(key)) {
      const mapped = RPC_ERRORS[key];
      return apiError(mapped.code, mapped.message, mapped.status, path, req, rid);
    }
  }
  return apiError("BACKEND_UNAVAILABLE", "The service is temporarily unavailable. Try again.", 503, path, req, rid);
}

/** Remove any wildcard CORS headers from inner helpers; only the claim route keeps CORS. */
async function finalize(response: Response, path: string, req: Request, rid: string): Promise<Response> {
  if (path === "/me/fulfillment/claim" && req.method === "OPTIONS") return response;
  const headers = new Headers();
  const contentType = response.headers.get("content-type");
  if (contentType) headers.set("Content-Type", contentType);
  headers.set("Cache-Control", "no-store");
  headers.set("X-Request-Id", rid);
  if (path === "/me/fulfillment/claim") {
    const cors = apiPreflight(path, req)?.headers ?? null;
    if (cors) cors.forEach((value, key) => headers.set(key, value));
    else {
      const corsHeaders = (await import("../_shared/api_pure.ts")).claimCorsHeaders(req.headers.get("origin"), allowedOrigins());
      for (const [key, value] of Object.entries(corsHeaders)) headers.set(key, value);
    }
  }
  if (response.status === 204) return new Response(null, { status: 204, headers });
  return new Response(await response.text(), { status: response.status, headers });
}

function bearerOnlyAdmin(admin: AdminIdentity): AdminIdentity {
  return admin;
}

function devicePolicyFor(plan: Record<string, unknown>) {
  const isFree = plan.is_free === true || Number(plan.max_devices ?? 0) === 0;
  const limit = isFree ? null : Number(plan.max_devices ?? 0);
  return {
    max_active_redeemed_devices: limit,
    unit: "activated_personal_devices",
    requires_key_redemption: !isFree,
    display: isFree ? "No paid key required" : `${limit} activated device${limit === 1 ? "" : "s"}`,
  };
}

async function publicPlans(client: SupabaseClient) {
  const { data, error } = await client.from("pk_plans").select("*")
    .eq("is_public", true).eq("is_enabled", true).order("display_priority", { ascending: true });
  if (error) throw new Error("BACKEND_UNAVAILABLE");
  const plans = [];
  for (const plan of data ?? []) {
    plans.push({
      ...plan,
      device_policy: devicePolicyFor(plan as Record<string, unknown>),
      features: await planFeatures(client, String(plan.id)),
    });
  }
  return plans;
}

async function entitlementWithDevices(client: SupabaseClient, accountId: string) {
  const state = await buildEntitlementState(accountId, client);
  const { data: bindings } = await client.schema("pk_private").from("pk_device_bindings")
    .select("id, license_key_id, device_id, device_name, platform, status, activated_at, last_verified_at, removed_at, removal_reason")
    .eq("account_id", accountId).order("activated_at", { ascending: false }).limit(100);
  const active = (bindings ?? []).filter((b) => b.status === "active");
  const currentPlanId = (state.current?.plan?.id as string | undefined) ?? null;
  let deviceLimit = 0;
  if (currentPlanId) {
    const { data: plan } = await client.from("pk_plans").select("max_devices").eq("id", currentPlanId).maybeSingle();
    deviceLimit = Number(plan?.max_devices ?? 0);
  }
  return { ...state, devices: bindings ?? [], active_devices: active, device_limit: deviceLimit, devices_used: active.length };
}

async function requireActiveAccount(client: SupabaseClient, accountId: string): Promise<{ restricted: boolean; restriction?: Record<string, unknown> }> {
  const { data } = await client.schema("pk_private").from("pk_account_restrictions")
    .select("*").eq("account_id", accountId).eq("status", "active").maybeSingle();
  return data ? { restricted: true, restriction: data } : { restricted: false };
}

async function listOwnKeys(client: SupabaseClient, accountId: string) {
  const { data: redemptions } = await client.schema("pk_private").from("pk_redemptions")
    .select("license_key_id, masked_key, plan_id, redeemed_at").eq("account_id", accountId);
  const ids = [...new Set((redemptions ?? []).map((r) => String(r.license_key_id)))];
  const { data: assigned } = await client.schema("pk_private").from("pk_license_keys")
    .select("id").eq("assigned_account", accountId);
  for (const row of assigned ?? []) ids.push(String(row.id));
  if (ids.length === 0) return [];
  const { data: keys } = await client.schema("pk_private").from("pk_license_keys")
    .select("id, masked_key, plan_id, status, max_redemptions, redemption_count, redeem_by, is_lifetime, duration_days, created_at, revoked_at, revocation_reason, device_limit")
    .in("id", [...new Set(ids)]).order("created_at", { ascending: false });
  const { data: bindings } = await client.schema("pk_private").from("pk_device_bindings")
    .select("id, license_key_id, device_id, device_name, platform, status, activated_at, last_verified_at")
    .in("license_key_id", [...new Set(ids)]);
  return (keys ?? []).map((key) => ({
    ...key,
    active_devices: (bindings ?? []).filter((b) => b.license_key_id === key.id && b.status === "active"),
  }));
}

function parseFormat(body: Record<string, unknown>) {
  const raw = (body.format && typeof body.format === "object" ? body.format : {}) as Record<string, unknown>;
  return {
    prefix: typeof raw.prefix === "string" ? raw.prefix : typeof body.prefix === "string" ? body.prefix : undefined,
    segmentLength: raw.segmentLength !== undefined ? Number(raw.segmentLength) : body.segmentLength !== undefined ? Number(body.segmentLength) : undefined,
    segmentCount: raw.segmentCount !== undefined ? Number(raw.segmentCount) : body.segmentCount !== undefined ? Number(body.segmentCount) : undefined,
    charset: typeof raw.charset === "string" ? raw.charset : typeof body.charset === "string" ? body.charset : undefined,
  };
}

async function buildGenerationCredentialPayload(client: SupabaseClient) {
  const { data } = await client.schema("pk_private").from("pk_api_credentials")
    .select("id, name, key_id, version, verifier_algorithm, scopes, environment, status, created_at, rotated_from, revoked_at, revoked_reason, last_used_at, metadata")
    .eq("name", PRODUCTION_CREDENTIAL_NAME).eq("environment", "production")
    .order("version", { ascending: false }).limit(10);
  const rows = data ?? [];
  const active = rows.find((r) => r.status === "active") ?? null;
  return {
    name: PRODUCTION_CREDENTIAL_NAME,
    active: active
      ? {
        id: active.id, key_id: active.key_id, version: active.version, status: active.status,
        scopes: active.scopes, environment: active.environment, created_at: active.created_at,
        last_used_at: active.last_used_at,
      }
      : null,
    history: rows.map((r) => ({
      id: r.id, key_id: r.key_id, version: r.version, status: r.status, created_at: r.created_at,
      rotated_from: r.rotated_from, revoked_at: r.revoked_at, revoked_reason: r.revoked_reason, last_used_at: r.last_used_at,
    })),
    configured: Boolean(active),
  };
}

async function createCredentialSecret(client: SupabaseClient) {
  const pepper = Deno.env.get("PK_GENERATION_PEPPER");
  if (!pepper) throw new Error("GENERATION_PEPPER_MISSING");
  const secret = generateGenerationSecret();
  const keyId = generateCredentialKeyId();
  const verifier = await credentialVerifier(pepper, secret);
  await client; // pepper check only; the caller writes the record atomically
  return { secret, keyId, verifier };
}

async function claimOrGenerateFulfillment(
  client: SupabaseClient,
  accountId: string,
  req: Request,
  path: string,
  rid: string,
  admin: AdminIdentity | null,
) {
  const body = await readApiBody(req);
  const idem = await idempotency(client, "fulfillment.generate", accountId, req, body, path);
  if (idem.replay) return idem.replay;

  const { data: membership } = await client.schema("pk_private").from("pk_patreon_memberships")
    .select("account_id, patreon_user_id, campaign_id, patron_status, mapped_plan_id, verification_status, verified_at")
    .eq("account_id", accountId).eq("verification_status", "verified").maybeSingle();
  if (!membership || !membership.mapped_plan_id) {
    return apiError("MEMBERSHIP_NOT_ELIGIBLE", "No verified paid Patreon membership is active for this account.", 409, path, req, rid);
  }
  const planId = String(membership.mapped_plan_id);
  const { data: plan } = await client.from("pk_plans").select("id, is_enabled, max_devices").eq("id", planId).maybeSingle();
  if (!plan || plan.is_enabled === false) {
    return apiError("PLAN_UNAVAILABLE", "The mapped plan is not available.", 409, path, req, rid);
  }

  const sourceRef = `${membership.campaign_id}:${membership.patreon_user_id}:${membership.patron_status ?? "member"}`;
  const { data: existing } = await client.schema("pk_private").from("pk_fulfillments")
    .select("*").eq("account_id", accountId).eq("source", "patreon").eq("status", "issued")
    .order("issued_at", { ascending: false }).limit(1).maybeSingle();
  if (existing?.license_key_id) {
    const result = apiJson({
      ok: true, already_issued: true, fulfillment_id: existing.id,
      plan_id: existing.plan_id, masked_key: null,
      message: "A key was already issued for this membership. The full key cannot be shown again. Use recovery or replacement if it is lost.",
    }, 200, path, req, rid);
    await idem.complete(result, null);
    return result;
  }

  const { data: fulfillmentRow } = await client.schema("pk_private").from("pk_fulfillments")
    .upsert({
      account_id: accountId, source: "patreon", source_ref: sourceRef, plan_id: planId,
      status: "eligible", updated_at: new Date().toISOString(),
    }, { onConflict: "account_id,source,source_ref" }).select("id").single();
  if (!fulfillmentRow?.id) {
    return apiError("BACKEND_UNAVAILABLE", "Could not record fulfillment.", 503, path, req, rid);
  }
  const fulfillmentId = String(fulfillmentRow.id);

  let issued;
  try {
    issued = await issueKeys(client, admin, {
      planId, quantity: 1, assignedAccount: accountId, creationSource: "patreon_fulfillment",
      batchName: `Patreon fulfillment ${accountId.slice(0, 12)}`,
      metadata: { fulfillment_id: fulfillmentId, source: "patreon", source_ref: sourceRef },
    });
  } catch (error) {
    const code = error instanceof Error ? error.message : "BACKEND_UNAVAILABLE";
    await client.schema("pk_private").from("pk_fulfillments").update({ status: "failed", last_error_code: code }).eq("id", fulfillmentId);
    await recordSecurityEvent(client, { accountId, eventType: "fulfillment.failed", severity: "low", details: { code } });
    return apiError("BACKEND_UNAVAILABLE", "Could not issue the activation key. Try again.", 503, path, req, rid);
  }
  const key = issued.keys[0];
  await client.schema("pk_private").from("pk_fulfillments").update({
    status: "issued", license_key_id: key.id, issued_at: new Date().toISOString(), updated_at: new Date().toISOString(),
    metadata: { batch_id: issued.batchId },
  }).eq("id", fulfillmentId);
  await writeAudit(client, admin, "fulfillment.issued", "fulfillment", fulfillmentId, {
    account_id: accountId, plan_id: planId, key_id: key.id, masked_key: key.masked_key,
  });
  const result = apiJson({
    ok: true, fulfillment_id: fulfillmentId, plan_id: planId,
    key: { id: key.id, key: key.key, masked_key: key.masked_key },
    device_limit: Number(plan.max_devices ?? 1),
    warning: "Copy this key now. The full key is never stored and cannot be shown again.",
  }, 200, path, req, rid);
  await idem.complete(result, null);
  return result;
}

async function handle(req: Request): Promise<Response> {
  const rid = requestId(req);
  const url = new URL(req.url);
  const path = apiRelativePath(url.pathname);
  const seg = routeSegments(path);
  const pre = apiPreflight(path, req);
  if (pre) return pre;
  const client = serviceClient();
  const ip = clientIp(req);
  const method = req.method;

  // -------------------------------------------------------------------------
  // Public: health and plans
  // -------------------------------------------------------------------------
  if (path === "/health" && method === "GET") {
    return apiJson({ ok: true, api: API_VERSION, service: "paidkit", time: new Date().toISOString() }, 200, path, req, rid);
  }
  if (path === "/plans" && method === "GET") {
    if (!await limitApi(client, "api:public:ip", ip, 120, 60)) {
      return apiError("RATE_LIMITED", "Too many requests. Try again shortly.", 429, path, req, rid);
    }
    return apiJson({ ok: true, api_version: API_VERSION, plans: await publicPlans(client) }, 200, path, req, rid);
  }
  if (seg[0] === "plans" && seg[1] && seg.length === 2 && method === "GET") {
    const { data } = await client.from("pk_plans").select("*")
      .eq("id", seg[1]).eq("is_public", true).eq("is_enabled", true).maybeSingle();
    if (!data) return apiError("NOT_FOUND", "Plan not found.", 404, path, req, rid);
    return apiJson({
      ok: true,
      plan: {
        ...data,
        device_policy: devicePolicyFor(data as Record<string, unknown>),
        features: await planFeatures(client, String(data.id)),
      },
    }, 200, path, req, rid);
  }
  if (path === "/feature-flags" && method === "GET") {
    if (!await limitApi(client, "api:public:flags:ip", ip, 120, 60)) {
      return apiError("RATE_LIMITED", "Too many requests. Try again shortly.", 429, path, req, rid);
    }
    const { data, error } = await client.schema("pk_private").from("pk_configuration")
      .select("value, updated_at").eq("key", FEATURE_FLAGS_CONFIG_KEY).maybeSingle();
    if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load feature flags.", 503, path, req, rid);
    const plist = storedPlistFromConfigValue(data?.value);
    if (!plist) return apiError("FEATURE_FLAGS_UNAVAILABLE", "Feature flags are not configured.", 404, path, req, rid);
    const version = String(data?.updated_at ?? "");
    const etag = `"${version}"`;
    if (req.headers.get("if-none-match") === etag) {
      return new Response(null, {
        status: 304,
        headers: { "ETag": etag, "Cache-Control": "no-store", "X-Request-Id": rid },
      });
    }
    return apiJson({
      ok: true, name: FEATURE_FLAGS_FILE_NAME, key: FEATURE_FLAGS_CONFIG_KEY,
      plist, updated_at: data?.updated_at ?? null,
    }, 200, path, req, rid, { "ETag": etag });
  }

  // -------------------------------------------------------------------------
  // Service-only generation credential verification / fulfillment
  // -------------------------------------------------------------------------
  if (path === "/service/generation-credential/status" && method === "GET") {
    const credential = await verifyGenerationCredential(client, req);
    if (credential instanceof Response) return credential;
    return apiJson({ ok: true, valid: true, name: PRODUCTION_CREDENTIAL_NAME, key_id: credential.keyId, version: credential.version }, 200, path, req, rid);
  }
  if (path === "/service/fulfillment/generate" && method === "POST") {
    const credential = await verifyGenerationCredential(client, req);
    if (credential instanceof Response) return credential;
    const ok = await limitApi(client, "api:generation:credential", credential.credentialId, 30, 60) &&
      await limitApi(client, "api:generation:ip", ip, 120, 60);
    if (!ok) return apiError("RATE_LIMITED", "Too many generation requests. Try again shortly.", 429, path, req, rid);
    const user = await requireUser(req);
    if (user instanceof Response) return user;
    // Account comes only from the server-verified user token, never from JSON.
    return await claimOrGenerateFulfillment(client, user.accountId, req, path, rid, null);
  }

  // -------------------------------------------------------------------------
  // Customer / native account API (/me)
  // -------------------------------------------------------------------------
  if (seg[0] === "me") {
    if (method === "OPTIONS") return new Response(null, { status: 204 });
    const user: Auth0Identity | Response = await requireUser(req);
    if (user instanceof Response) return user;
    const accountId = user.accountId;
    const rateOk = await limitApi(client, "api:me:account", accountId, 180, 60) &&
      await limitApi(client, "api:me:ip", ip, 300, 60);
    if (!rateOk) return apiError("RATE_LIMITED", "Too many requests. Try again shortly.", 429, path, req, rid);

    if (path === "/me" && method === "GET") {
      const restriction = await requireActiveAccount(client, accountId);
      const state = await buildEntitlementState(accountId, client);
      const { data: link } = await client.schema("pk_private").from("pk_patreon_links")
        .select("connection_status, linked_at, last_verified_at, last_verification_status").eq("account_id", accountId).maybeSingle();
      return apiJson({
        ok: true, account_id: accountId, restricted: restriction.restricted,
        plan_id: state.current?.plan?.id ?? "free", is_free: state.is_free,
        patreon: link ?? null, server_time: state.server_time,
      }, 200, path, req, rid);
    }
    if (path === "/me/entitlements" && method === "GET") {
      return apiJson({ ...(await entitlementWithDevices(client, accountId)) }, 200, path, req, rid);
    }
    if (path === "/me/membership" && method === "GET") {
      const status = await buildPatreonStatus(client, accountId);
      return apiJson(status, 200, path, req, rid);
    }
    if (path === "/me/membership/refresh" && method === "POST") {
      const ok = await limitApi(client, "api:membership_refresh:account", accountId, 12, 300) &&
        await limitApi(client, "api:membership_refresh:ip", ip, 60, 300);
      if (!ok) return apiError("RATE_LIMITED", "Too many refresh attempts. Wait a few minutes.", 429, path, req, rid);
      const link = await getPatreonLinkByAccount(client, accountId);
      if (!link) return apiError("NOT_LINKED", "No Patreon account is linked.", 404, path, req, rid);
      const reconcile = await reconcilePatreonLink(client, link, { forceRefresh: false });
      if (reconcile.entitlement_action) await broadcastEntitlementChange(accountId);
      return apiJson({
        ...(await buildPatreonStatus(client, accountId)),
        reconcile: { status: reconcile.status, entitlement_action: reconcile.entitlement_action, transient: reconcile.transient, error_code: reconcile.error_code },
      }, 200, path, req, rid);
    }
    if (path === "/me/patreon/link" && method === "POST") {
      const existing = await getPatreonLinkByAccount(client, accountId);
      const body = await readApiBody(req);
      if (existing) {
        return apiJson({
          ok: true, already_linked: true, patreon_user_id: existing.patreon_user_id,
          connection_status: existing.connection_status,
        }, 200, path, req, rid);
      }
      let env;
      try { env = requirePatreonEnv(); } catch {
        return apiError("BACKEND_UNAVAILABLE", "Patreon linking is not configured.", 503, path, req, rid);
      }
      const config = await getPatreonConfig(client);
      if (!config.campaign_id) return apiError("BACKEND_UNAVAILABLE", "Patreon campaign is not configured.", 503, path, req, rid);
      const state = generateOpaqueState(32);
      const expiresAt = new Date(Date.now() + 600_000).toISOString();
      const { error } = await client.schema("pk_private").from("pk_patreon_oauth_states").insert({
        state_hash: await sha256Hex(state), account_id: accountId, expires_at: expiresAt,
      });
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not start Patreon linking.", 503, path, req, rid);
      const callback = (Deno.env.get("PATREON_REDIRECT_URI") ?? "").replace(/\/+$/, "");
      void body;
      return apiJson({ ok: true, authorize_url: buildAuthorizeURL(env, state), expires_at: expiresAt, callback_url: callback || null }, 200, path, req, rid);
    }
    if (path === "/me/patreon/unlink" && method === "POST") {
      const link = await getPatreonLinkByAccount(client, accountId);
      if (link) {
        await client.schema("pk_private").rpc("pk_revoke_patreon_entitlement", {
          p_account_id: accountId, p_reason: "patreon_disconnected",
        });
        const { error } = await client.schema("pk_private").from("pk_patreon_links").delete().eq("id", link.id);
        if (error) return apiError("BACKEND_UNAVAILABLE", "Could not disconnect Patreon. Try again.", 503, path, req, rid);
        await broadcastEntitlementChange(accountId);
        await recordSecurityEvent(client, { accountId, eventType: "patreon.unlinked", actor: accountId });
      }
      return apiJson(await buildPatreonStatus(client, accountId), 200, path, req, rid);
    }
    if (path === "/me/fulfillment" && method === "GET") {
      const { data: rows } = await client.schema("pk_private").from("pk_fulfillments")
        .select("id, source, source_ref, plan_id, status, issued_at, license_key_id, last_error_code, created_at, updated_at")
        .eq("account_id", accountId).order("created_at", { ascending: false }).limit(20);
      const { data: membership } = await client.schema("pk_private").from("pk_patreon_memberships")
        .select("verification_status, mapped_plan_id, verified_at").eq("account_id", accountId).maybeSingle();
      return apiJson({ ok: true, eligibility: membership ?? null, fulfillments: rows ?? [] }, 200, path, req, rid);
    }
    if (path === "/me/fulfillment/claim" && method === "POST") {
      const ok = await limitApi(client, "api:claim:account", accountId, 10, 300) &&
        await limitApi(client, "api:claim:ip", ip, 40, 300);
      if (!ok) return apiError("RATE_LIMITED", "Too many claim attempts. Wait a few minutes.", 429, path, req, rid);
      return await claimOrGenerateFulfillment(client, accountId, req, path, rid, null);
    }
    if (path === "/me/keys" && method === "GET") {
      return apiJson({ ok: true, keys: await listOwnKeys(client, accountId) }, 200, path, req, rid);
    }
    if (seg[1] === "keys" && seg[2] && seg.length === 3 && method === "GET") {
      const keyId = seg[2];
      const keys = await listOwnKeys(client, accountId);
      const own = keys.find((k) => k.id === keyId);
      if (!own) return apiError("NOT_FOUND", "Activation key not found.", 404, path, req, rid);
      return apiJson({ ok: true, key: own }, 200, path, req, rid);
    }
    if (path === "/me/keys/redeem" && method === "POST") {
      const body = await readApiBody(req);
      const idem = await idempotency(client, "key.redeem", accountId, req, body, path);
      if (idem.replay) return idem.replay;
      const ok = await limitApi(client, "api:redeem:account", accountId, 10, 900) &&
        await limitApi(client, "api:redeem:ip", ip, 40, 900);
      if (!ok) return apiError("RATE_LIMITED", "Too many attempts. Wait a few minutes and try again.", 429, path, req, rid);
      const restriction = await requireActiveAccount(client, accountId);
      if (restriction.restricted) {
        return apiError("ACCOUNT_RESTRICTED", "This account is under review. Contact support.", 403, path, req, rid);
      }
      const pepper = Deno.env.get("PK_KEY_PEPPER");
      if (!pepper) return apiError("BACKEND_UNAVAILABLE", "Paid Plans are temporarily unavailable.", 503, path, req, rid);
      const rawKey = typeof body.key === "string" ? body.key : "";
      const normalized = normalizeKey(rawKey);
      if (normalized.length < 16 || normalized.length > 128) {
        return apiError("INVALID_KEY", "This activation key is not valid.", 404, path, req, rid);
      }
      const deviceId = sanitizeText(body.deviceId, 128);
      const deviceName = sanitizeText(body.deviceName, 120);
      const platform = sanitizeText(body.platform, 32) ?? "unknown";
      const proof = body.proof && typeof body.proof === "object" ? body.proof as Record<string, unknown> : {};
      const challengeId = typeof proof.challengeId === "string" ? proof.challengeId.trim() : "";
      const signature = typeof proof.signature === "string" ? proof.signature.trim() : "";
      if (!deviceId || !challengeId || !signature) {
        return apiError("DEVICE_PROOF_REQUIRED", "Register this device and send a signed device challenge.", 403, path, req, rid);
      }
      const digest = await hmacDigest(pepper, normalized);
      const masked = maskKey(normalized);

      // Validate key for preview/commit without consuming it.
      const { data: newKey } = await client.schema("pk_private").from("pk_license_keys")
        .select("id, plan_id, status, assigned_account, redeem_by, device_limit, masked_key").eq("key_digest", digest).maybeSingle();
      if (!newKey) return apiError("INVALID_KEY", "This activation key is not valid.", 404, path, req, rid);
      if (newKey.assigned_account && newKey.assigned_account !== accountId) {
        await recordSecurityEvent(client, { accountId, eventType: "key.wrong_account", severity: "medium", deviceId, details: { key_id: newKey.id } });
        return apiError("ACCOUNT_RESTRICTED", "This key cannot be redeemed by this account.", 403, path, req, rid);
      }
      const { data: newPlan } = await client.from("pk_plans").select("id, display_priority, max_devices, name").eq("id", newKey.plan_id).maybeSingle();
      const { data: activeEnt } = await client.schema("pk_private").from("pk_user_entitlements")
        .select("id, plan_id, license_key_id, activated_at")
        .eq("account_id", accountId).eq("source", "license").is("revoked_at", null)
        .order("activated_at", { ascending: false }).limit(1).maybeSingle();
      let replacementRequired = false;
      let oldKeyId: string | null = null;
      let oldEntitlementId: string | null = null;
      if (activeEnt?.license_key_id && activeEnt.license_key_id !== newKey.id) {
        const { data: oldPlan } = await client.from("pk_plans").select("id, display_priority, name").eq("id", activeEnt.plan_id).maybeSingle();
        if (planRank(String(oldPlan?.id ?? "")) > planRank(String(newPlan?.id ?? ""))) {
          return apiError("LOWER_PLAN_NOT_ALLOWED", "A lower plan cannot replace the active higher plan.", 409, path, req, rid);
        }
        replacementRequired = true;
        oldKeyId = String(activeEnt.license_key_id);
        oldEntitlementId = String(activeEnt.id);
      }
      const replacementToken = typeof body.confirmation_token === "string" ? body.confirmation_token.trim() : "";
      if (replacementRequired && !replacementToken) {
        const token = generateOpaqueState(32);
        const ttl = Math.max(30, Math.min(600, Number(await getConfig<number>(client, "replacement_challenge_ttl_seconds", 120)) || 120));
        const expiresAt = new Date(Date.now() + ttl * 1000).toISOString();
        const { error } = await client.schema("pk_private").from("pk_replacement_challenges").insert({
          account_id: accountId, device_id: deviceId, new_key_digest: digest, old_key_id: oldKeyId,
          old_entitlement_id: oldEntitlementId, old_version: 1, token_hash: await sha256Hex(token), expires_at: expiresAt,
        });
        if (error) return apiError("BACKEND_UNAVAILABLE", "Could not prepare replacement confirmation.", 503, path, req, rid);
        const preview = apiJson({
          ok: false, status: "replacement_required",
          error: {
            code: "REPLACEMENT_REQUIRED",
            message: "Activating this key will replace the current activation and revoke the old key.",
          },
          preview: {
            new_plan: newPlan?.name ?? newPlan?.id ?? null,
            current_plan: activeEnt?.plan_id ?? null,
            affected_old_device_count: await client.schema("pk_private").from("pk_device_bindings")
              .select("id", { count: "exact", head: true }).eq("license_key_id", oldKeyId).eq("status", "active")
              .then((r) => r.count ?? 0),
            confirmation_token: token, expires_at: expiresAt,
          },
        }, 409, path, req, rid);
        await idem.complete(preview, null);
        return preview;
      }

      const purpose: "redeem" | "replace" = replacementRequired ? "replace" : "redeem";
      const proofOk = await verifyDeviceProof(client, accountId, { deviceId, challengeId, signature }, purpose);
      if (!proofOk) {
        await recordSecurityEvent(client, { accountId, eventType: "device.proof_failed", severity: "medium", deviceId });
        return apiError("DEVICE_PROOF_REJECTED", "The device proof is invalid or expired.", 403, path, req, rid);
      }

      let result: Response;
      if (replacementRequired) {
        const { data: challenge } = await client.schema("pk_private").from("pk_replacement_challenges")
          .select("*").eq("token_hash", await sha256Hex(replacementToken)).maybeSingle();
        if (!challenge || challenge.consumed_at || Date.parse(String(challenge.expires_at)) <= Date.now() ||
          challenge.account_id !== accountId || challenge.device_id !== deviceId || challenge.new_key_digest !== digest ||
          challenge.old_key_id !== oldKeyId) {
          return apiError("STALE_CONFIRMATION", "The replacement confirmation is stale or invalid. Preview again.", 409, path, req, rid);
        }
        const { data: consumed, error: consumeError } = await client.schema("pk_private").from("pk_replacement_challenges")
          .update({ consumed_at: new Date().toISOString() }).eq("id", challenge.id).is("consumed_at", null).select("id").maybeSingle();
        if (consumeError || !consumed || !consumed.id) {
          return apiError("STALE_CONFIRMATION", "The replacement confirmation was already used.", 409, path, req, rid);
        }
        const idempotencyKey = (req.headers.get("x-idempotency-key") ?? "").trim() ||
          (typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim().slice(0, 128) : "") || null;
        const { data, error } = await client.schema("pk_private").rpc("pk_replace_selected_activation", {
          p_account_id: accountId, p_device_id: deviceId, p_old_key_id: challenge.old_key_id,
          p_old_entitlement_id: challenge.old_entitlement_id, p_new_key_digest: digest,
          p_masked_key: masked, p_idempotency_key: idempotencyKey,
          p_now: new Date().toISOString(), p_request_id: rid,
        });
        const mapped = rpcError(error, path, req, rid);
        if (mapped) { await idem.complete(mapped, null); return mapped; }
        await client.schema("pk_private").from("pk_license_keys").update({ replacement_of_key_id: challenge.old_key_id }).eq("id", newKey.id);
        result = apiJson({ ok: true, replaced: true, ...(data as Record<string, unknown>), state: await buildEntitlementState(accountId, client) }, 200, path, req, rid);
      } else {
        const idempotencyKey = (req.headers.get("x-idempotency-key") ?? "").trim() ||
          (typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim().slice(0, 128) : "") || null;
        const { data, error } = await client.schema("pk_private").rpc("pk_activate_device_key", {
          p_account_id: accountId, p_key_digest: digest, p_masked_key: masked,
          p_device_id: deviceId, p_device_name: deviceName, p_platform: platform,
          p_idempotency_key: idempotencyKey, p_now: new Date().toISOString(), p_request_id: rid,
        });
        const mapped = rpcError(error, path, req, rid);
        if (mapped) { await idem.complete(mapped, null); return mapped; }
        result = apiJson({ ok: true, ...(data as Record<string, unknown>), state: await buildEntitlementState(accountId, client) }, 200, path, req, rid);
      }
      await consumeDeviceChallenge(client, { challengeId, accountId, deviceId, purpose });
      if (!replacementRequired) await broadcastEntitlementChange(accountId);
      await idem.complete(result, null);
      return result;
    }
    if (path === "/me/devices" && method === "GET") {
      const { data } = await client.schema("pk_private").from("pk_device_bindings")
        .select("id, license_key_id, entitlement_id, device_id, device_name, platform, status, activated_at, last_verified_at, removed_at, removal_reason")
        .eq("account_id", accountId).order("activated_at", { ascending: false }).limit(100);
      return apiJson({ ok: true, devices: data ?? [] }, 200, path, req, rid);
    }
    if (path === "/me/devices/register" && method === "POST") {
      const body = await readApiBody(req);
      const deviceId = sanitizeText(body.deviceId, 128);
      const platform = sanitizeText(body.platform, 32) ?? "unknown";
      const deviceName = sanitizeText(body.deviceName, 120);
      const publicKey = typeof body.installationPublicKey === "string" ? body.installationPublicKey.trim().slice(0, 2000) : "";
      const purpose = body.purpose === "replace" || body.purpose === "remove" ? body.purpose : "redeem";
      if (!deviceId || !publicKey) return apiError("INVALID_REQUEST", "deviceId and installationPublicKey are required.", 400, path, req, rid);
      const { data: existing } = await client.schema("pk_private").from("pk_device_registrations")
        .select("device_id, account_id, status").eq("device_id", deviceId).maybeSingle();
      if (existing && existing.account_id !== accountId) {
        await recordSecurityEvent(client, { accountId, eventType: "device.identity_conflict", severity: "high", deviceId });
        return apiError("DEVICE_CONFLICT", "This device identity is registered to another account.", 409, path, req, rid);
      }
      const now = new Date().toISOString();
      const { error } = await client.schema("pk_private").from("pk_device_registrations").upsert({
        device_id: deviceId, account_id: accountId, platform, device_name: deviceName,
        installation_public_key: publicKey, status: "active", last_seen_at: now,
      }, { onConflict: "device_id" });
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not register this device.", 503, path, req, rid);
      const nonce = generateOpaqueState(32);
      const expiresAt = new Date(Date.now() + 300_000).toISOString();
      const { data: challenge, error: challengeError } = await client.schema("pk_private").from("pk_device_challenges")
        .insert({ account_id: accountId, device_id: deviceId, purpose, nonce, expires_at: expiresAt })
        .select("id, purpose, expires_at").single();
      if (challengeError || !challenge) return apiError("BACKEND_UNAVAILABLE", "Could not create a device challenge.", 503, path, req, rid);
      return apiJson({
        ok: true, device_id: deviceId, challenge: { id: challenge.id, purpose: challenge.purpose, nonce, expires_at: challenge.expires_at },
      }, 200, path, req, rid);
    }
    if (seg[1] === "devices" && seg[2] && seg[3] === "remove" && seg.length === 4 && method === "POST") {
      const bindingRef = seg[2];
      const body = await readApiBody(req);
      const { data: binding } = await client.schema("pk_private").from("pk_device_bindings")
        .select("id, device_id, account_id, status").eq("account_id", accountId)
        .or(`id.eq.${bindingRef},device_id.eq.${bindingRef}`).maybeSingle();
      if (!binding) return apiError("NOT_FOUND", "Device not found.", 404, path, req, rid);
      const proof = body.proof && typeof body.proof === "object" ? body.proof as Record<string, unknown> : null;
      if (!proof || typeof proof.challengeId !== "string" || typeof proof.signature !== "string") {
        return apiError("DEVICE_PROOF_REQUIRED", "Send a signed device proof to remove this device.", 403, path, req, rid);
      }
      const proofOk = await verifyDeviceProof(client, accountId, {
        deviceId: String(binding.device_id), challengeId: proof.challengeId, signature: proof.signature,
      }, "remove");
      if (!proofOk) return apiError("DEVICE_PROOF_REJECTED", "The device proof is invalid or expired.", 403, path, req, rid);
      const { data, error } = await client.schema("pk_private").rpc("pk_remove_device_binding", {
        p_binding_id: binding.id, p_account_id: accountId, p_reason: sanitizeText(body.reason, 200) ?? "removed_by_owner",
        p_actor: accountId, p_actor_user_id: null, p_now: new Date().toISOString(),
      });
      const mapped = rpcError(error, path, req, rid);
      if (mapped) return mapped;
      await consumeDeviceChallenge(client, { challengeId: proof.challengeId, accountId, deviceId: String(binding.device_id), purpose: "remove" });
      await broadcastEntitlementChange(accountId);
      return apiJson({ ok: true, ...(data as Record<string, unknown>) }, 200, path, req, rid);
    }
    if (path === "/me/protection" && method === "GET") {
      const restriction = await requireActiveAccount(client, accountId);
      const state = await buildEntitlementState(accountId, client);
      const { data: bindings } = await client.schema("pk_private").from("pk_device_bindings")
        .select("id, license_key_id, device_id, status, activated_at").eq("account_id", accountId).eq("status", "active");
      return apiJson({
        ok: true, restricted: restriction.restricted, restriction: restriction.restriction ?? null,
        plan_id: state.current?.plan?.id ?? "free", active_devices: bindings ?? [],
        recovery: restriction.restricted ? "Contact support to review this restriction." : null,
      }, 200, path, req, rid);
    }
    if (path === "/me/sessions/acquire" && method === "POST") {
      const body = await readApiBody(req);
      const deviceId = sanitizeText(body.deviceId, 128);
      if (!deviceId) return apiError("INVALID_REQUEST", "deviceId is required.", 400, path, req, rid);
      const state = await buildEntitlementState(accountId, client);
      if (!state.current) return apiError("ENTITLEMENT_REQUIRED", "An active paid membership is required.", 403, path, req, rid);
      const { data: binding } = await client.schema("pk_private").from("pk_device_bindings")
        .select("id, entitlement_id").eq("account_id", accountId).eq("device_id", deviceId).eq("status", "active").maybeSingle();
      if (!binding) return apiError("ACTIVATION_REQUIRED", "This device is not activated.", 403, path, req, rid);
      const ttl = Math.max(60, Math.min(3600, Number(await getConfig<number>(client, "playback_lease_ttl_seconds", 300)) || 300));
      const token = generateOpaqueState(32);
      const now = new Date();
      const { data: session, error } = await client.schema("pk_private").from("pk_playback_sessions").insert({
        account_id: accountId, device_id: deviceId, entitlement_id: binding.entitlement_id,
        lease_token_hash: await sha256Hex(token), expires_at: new Date(now.getTime() + ttl * 1000).toISOString(),
      }).select("id, acquired_at, expires_at").single();
      if (error || !session) return apiError("BACKEND_UNAVAILABLE", "Could not acquire a playback session.", 503, path, req, rid);
      return apiJson({ ok: true, session_id: session.id, lease_token: token, acquired_at: session.acquired_at, expires_at: session.expires_at }, 200, path, req, rid);
    }
    if (seg[1] === "sessions" && seg[2] && seg[3] === "refresh" && seg[4] === undefined && method === "POST") {
      const ttl = Math.max(60, Math.min(3600, Number(await getConfig<number>(client, "playback_lease_ttl_seconds", 300)) || 300));
      const now = new Date();
      const { data, error } = await client.schema("pk_private").from("pk_playback_sessions")
        .update({ refreshed_at: now.toISOString(), expires_at: new Date(now.getTime() + ttl * 1000).toISOString() })
        .eq("id", seg[2]).eq("account_id", accountId).eq("status", "active").gt("expires_at", now.toISOString())
        .select("id, expires_at").maybeSingle();
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not refresh the session.", 503, path, req, rid);
      if (!data) return apiError("SESSION_INVALID", "The playback session is not active.", 401, path, req, rid);
      return apiJson({ ok: true, session_id: data.id, expires_at: data.expires_at }, 200, path, req, rid);
    }
    if (seg[1] === "sessions" && seg[2] && seg[3] === "release" && seg[4] === undefined && method === "POST") {
      const { error } = await client.schema("pk_private").from("pk_playback_sessions")
        .update({ status: "released", released_at: new Date().toISOString() })
        .eq("id", seg[2]).eq("account_id", accountId).in("status", ["active", "expired"]);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not release the session.", 503, path, req, rid);
      return apiJson({ ok: true, session_id: seg[2], status: "released" }, 200, path, req, rid);
    }
    return apiError("NOT_FOUND", "Unknown account route.", 404, path, req, rid);
  }

  // -------------------------------------------------------------------------
  // Administration API (/admin) — Management app and authorized console
  // -------------------------------------------------------------------------
  if (seg[0] === "admin") {
    if (method === "OPTIONS") return new Response(null, { status: 204 });
    const minRole = seg[1] === "generation-credentials" ? "owner" : method === "GET" ? "viewer" : "admin";
    const admin: AdminIdentity | Response = await requireAdmin(req, minRole);
    if (admin instanceof Response) return admin;
    bearerOnlyAdmin(admin);
    const rateOk = await limitApi(client, "api:admin:user", admin.userId, 300, 60) &&
      await limitApi(client, "api:admin:ip", ip, 600, 60);
    if (!rateOk) return apiError("RATE_LIMITED", "Too many requests. Try again shortly.", 429, path, req, rid);
    const body = method === "GET" ? {} : await readApiBody(req);

    // --- Production generation credential management (PRODUCTION_GENERATION_KEY) ---
    if (seg[1] === "generation-credentials" && seg[2] === "production") {
      const action = seg[3] ?? "";
      if (!action && method === "GET") {
        return apiJson({ ok: true, ...(await buildGenerationCredentialPayload(client)) }, 200, path, req, rid);
      }
      if (["create", "rotate", "revoke"].includes(action) && method === "POST") {
        const manager = await requireCredentialManager(req);
        if (manager instanceof Response) return manager;
        if (action === "revoke") {
          const reason = sanitizeText(body.reason, 300) ?? "revoked_by_operator";
          const idem = await idempotency(client, `credential.${action}`, admin.userId, req, body, path);
          if (idem.replay) return idem.replay;
          const { data, error } = await client.schema("pk_private").rpc("pk_revoke_api_credential", {
            p_name: PRODUCTION_CREDENTIAL_NAME, p_actor: admin.userId, p_reason: reason, p_environment: "production",
          });
          const mapped = rpcError(error, path, req, rid);
          if (mapped) return mapped;
          await writeAudit(client, admin, "generation_credential.revoked", "api_credential", PRODUCTION_CREDENTIAL_NAME, {
            key_id: (data as Record<string, unknown>)?.key_id ?? null, reason, environment: "production",
          });
          const response = apiJson({ ok: true, ...(data as Record<string, unknown>), secret: null,
            note: "Future service generation is blocked. Existing activation keys and device bindings are not revoked." }, 200, path, req, rid);
          await idem.complete(response, null);
          return response;
        }
        const reason = sanitizeText(body.reason, 300) ?? (action === "create" ? "initial_provisioning" : "scheduled_rotation");
        const idem = await idempotency(client, `credential.${action}`, admin.userId, req, body, path);
        if (idem.replay) return idem.replay;
        let material;
        try { material = await createCredentialSecret(client); } catch {
          return apiError("BACKEND_UNAVAILABLE", "PK_GENERATION_PEPPER is not configured.", 503, path, req, rid);
        }
        const { data, error } = await client.schema("pk_private").rpc("pk_rotate_api_credential", {
          p_name: PRODUCTION_CREDENTIAL_NAME, p_key_id: material.keyId, p_secret_verifier: material.verifier,
          p_actor: admin.userId, p_reason: reason, p_action: action, p_environment: "production", p_pepper_id: "v1",
        });
        const mapped = rpcError(error, path, req, rid);
        if (mapped) {
          if ((mapped.headers.get("content-type") ?? "").includes("json")) {
            // Map active-exists to a clear response; no secret is returned.
          }
          await idem.complete(mapped, null);
          return mapped;
        }
        await writeAudit(client, admin, `generation_credential.${action === "create" ? "created" : "rotated"}`, "api_credential", PRODUCTION_CREDENTIAL_NAME, {
          key_id: material.keyId, version: (data as Record<string, unknown>)?.version ?? null, reason, environment: "production",
        });
        const response = apiJson({
          ok: true, credential: data as Record<string, unknown>, secret: material.secret,
          warning: "Copy this secret once into the website server secret manager. It is never shown again. Do not store it in the Management app.",
        }, action === "create" ? 201 : 200, path, req, rid,
        { "X-PK-Provisioning": "one-time", "Clear-Site-Data": "\"cache\"" });
        await idem.complete(response, null);
        return response;
      }
      return apiError("NOT_FOUND", "Unknown credential route.", 404, path, req, rid);
    }

    // --- Global feature flags (FeatureFlags.plist in pk_configuration) ---
    if (path === "/admin/feature-flags" && method === "GET") {
      const { data, error } = await client.schema("pk_private").from("pk_configuration")
        .select("value, updated_at, updated_by").eq("key", FEATURE_FLAGS_CONFIG_KEY).maybeSingle();
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load feature flags.", 503, path, req, rid);
      const plist = storedPlistFromConfigValue(data?.value);
      return apiJson({
        ok: true, name: FEATURE_FLAGS_FILE_NAME, key: FEATURE_FLAGS_CONFIG_KEY,
        configured: Boolean(plist), plist: plist ?? null,
        updated_at: data?.updated_at ?? null, updated_by: data?.updated_by ?? null,
      }, 200, path, req, rid);
    }
    if (path === "/admin/feature-flags" && method === "POST") {
      const plist = typeof body.plist === "string" ? body.plist : "";
      const validation = parseFeatureFlagsPlist(plist);
      if (!validation.ok || !validation.data) {
        return apiError("INVALID_FEATURE_FLAGS_PLIST", validation.message ?? "FeatureFlags.plist is not valid.", 400, path, req, rid);
      }
      const next = validation.data;
      const reason = sanitizeText(body.reason, 300) ?? "updated_via_management";
      const idem = await idempotency(client, "feature_flags.update", admin.userId, req, body, path);
      if (idem.replay) return idem.replay;
      const { data: current, error: readError } = await client.schema("pk_private").from("pk_configuration")
        .select("value, updated_at").eq("key", FEATURE_FLAGS_CONFIG_KEY).maybeSingle();
      if (readError) {
        const failed = apiError("BACKEND_UNAVAILABLE", "Could not read the current feature flags.", 503, path, req, rid);
        await idem.complete(failed, null);
        return failed;
      }
      const base = sanitizeText(body.base_updated_at, 64);
      if (base && current?.updated_at && String(current.updated_at) !== base) {
        const conflict = apiError("FEATURE_FLAGS_CONFLICT", "Feature flags changed since this view loaded. Refresh before saving.", 409, path, req, rid);
        await idem.complete(conflict, null);
        return conflict;
      }
      let previous: ParsedFeatureFlags | null = null;
      const previousPlist = storedPlistFromConfigValue(current?.value);
      if (previousPlist) {
        const parsedPrevious = parseFeatureFlagsPlist(previousPlist);
        if (parsedPrevious.ok && parsedPrevious.data) previous = parsedPrevious.data;
      }
      const summary = diffFeatureFlags(previous, next);
      const now = new Date().toISOString();
      const { data: saved, error: saveError } = await client.schema("pk_private").from("pk_configuration").upsert({
        key: FEATURE_FLAGS_CONFIG_KEY,
        value: { name: FEATURE_FLAGS_FILE_NAME, format: "plist-xml", plist },
        updated_at: now,
        updated_by: admin.userId,
      }, { onConflict: "key" }).select("updated_at, updated_by").single();
      if (saveError) {
        const failed = apiError("BACKEND_UNAVAILABLE", "Could not save feature flags.", 503, path, req, rid);
        await idem.complete(failed, null);
        return failed;
      }
      await writeAudit(client, admin, "feature_flags.updated", "feature_flags", FEATURE_FLAGS_CONFIG_KEY, {
        reason,
        flags_count: summary.flags_count,
        enabled_count: summary.enabled_count,
        config_count: summary.config_count,
        added_flags: summary.added_flags,
        removed_flags: summary.removed_flags,
        changed_flags: summary.changed_flags,
        added_config: summary.added_config,
        removed_config: summary.removed_config,
        changed_config: summary.changed_config,
      });
      const response = apiJson({
        ok: true, name: FEATURE_FLAGS_FILE_NAME, key: FEATURE_FLAGS_CONFIG_KEY,
        configured: true, plist,
        updated_at: saved?.updated_at ?? now, updated_by: saved?.updated_by ?? admin.userId,
        summary,
      }, 200, path, req, rid);
      await idem.complete(response, null);
      return response;
    }
    if (path === "/admin/overview" && method === "GET") {
      const { data: keys } = await client.schema("pk_private").from("pk_license_keys")
        .select("status, plan_id, redemption_count, max_redemptions, redeem_by").limit(100000);
      const now = Date.now();
      let total = 0, available = 0, redeemed = 0, revoked = 0, expired = 0, disabled = 0;
      for (const k of keys ?? []) {
        total += 1;
        let status = String(k.status);
        if (status === "available" && k.redeem_by && Date.parse(String(k.redeem_by)) < now) status = "expired";
        if (status === "available") available += 1;
        else if (status === "redeemed") redeemed += 1;
        else if (status === "revoked") revoked += 1;
        else if (status === "expired") expired += 1;
        else if (status === "disabled") disabled += 1;
      }
      const { count: activeDevices } = await client.schema("pk_private").from("pk_device_bindings")
        .select("id", { count: "exact", head: true }).eq("status", "active");
      const { count: activeMemberships } = await client.schema("pk_private").from("pk_user_entitlements")
        .select("id", { count: "exact", head: true }).is("revoked_at", null).gt("expires_at", new Date().toISOString());
      return apiJson({
        ok: true, actor_role: admin.role, stats: {
          total, available, redeemed, revoked, expired, disabled,
          active_devices: activeDevices ?? 0, active_memberships: activeMemberships ?? 0,
        },
      }, 200, path, req, rid);
    }
    if (path === "/admin/device-limits" && method === "GET") {
      const { data: plans } = await client.from("pk_plans")
        .select("id, name, is_enabled, is_public, is_free, display_priority, max_devices, metadata")
        .order("display_priority", { ascending: true });
      const { data: bindings } = await client.schema("pk_private").from("pk_device_bindings")
        .select("license_key_id").eq("status", "active").limit(100000);
      const keyIds = [...new Set((bindings ?? []).map((b) => String(b.license_key_id)))];
      const keyPlanById = new Map<string, string>();
      for (let i = 0; i < keyIds.length; i += 200) {
        const { data: keys } = await client.schema("pk_private").from("pk_license_keys")
          .select("id, plan_id").in("id", keyIds.slice(i, i + 200));
        for (const key of keys ?? []) keyPlanById.set(String(key.id), String(key.plan_id));
      }
      const usage = new Map<string, number>();
      for (const binding of bindings ?? []) {
        const planId = keyPlanById.get(String(binding.license_key_id));
        if (planId) usage.set(planId, (usage.get(planId) ?? 0) + 1);
      }
      return apiJson({
        ok: true,
        plans: (plans ?? []).map((plan) => ({
          ...plan,
          device_policy: devicePolicyFor(plan as Record<string, unknown>),
          active_bindings: usage.get(String(plan.id)) ?? 0,
        })),
        config: await client.schema("pk_private").from("pk_configuration")
          .select("key, value").in("key", ["replacement_challenge_ttl_seconds", "playback_lease_ttl_seconds"])
          .then((r) => r.data ?? []),
      }, 200, path, req, rid);
    }
    if (path === "/admin/idempotency" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const scope = url.searchParams.get("scope");
      const status = url.searchParams.get("status");
      let query = client.schema("pk_private").from("pk_api_idempotency")
        .select("scope, actor_key, idempotency_key, request_hash, status, status_code, created_at, expires_at", { count: "exact" });
      if (scope) query = query.eq("scope", scope);
      if (status) query = query.eq("status", status);
      const { data, count, error } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load idempotency records.", 503, path, req, rid);
      return apiJson({ ok: true, records: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (path === "/admin/devices" && method === "GET") {
      const limit = Math.min(200, Math.max(1, Number(url.searchParams.get("limit") ?? 100)));
      const accountId = url.searchParams.get("account_id");
      const status = url.searchParams.get("status");
      let regQuery = client.schema("pk_private").from("pk_device_registrations")
        .select("device_id, account_id, platform, device_name, installation_public_key, status, registered_at, last_seen_at", { count: "exact" });
      let challengeQuery = client.schema("pk_private").from("pk_device_challenges")
        .select("id, account_id, device_id, purpose, expires_at, consumed_at, created_at", { count: "exact" });
      let bindingQuery = client.schema("pk_private").from("pk_device_bindings")
        .select("id, account_id, license_key_id, entitlement_id, device_id, device_name, platform, status, activated_at, last_verified_at, removed_at, removal_reason", { count: "exact" });
      if (accountId) {
        regQuery = regQuery.eq("account_id", accountId);
        challengeQuery = challengeQuery.eq("account_id", accountId);
        bindingQuery = bindingQuery.eq("account_id", accountId);
      }
      if (status) {
        regQuery = regQuery.eq("status", status);
        bindingQuery = bindingQuery.eq("status", status);
      }
      const [regs, challenges, bindings] = await Promise.all([
        regQuery.order("registered_at", { ascending: false }).limit(limit),
        challengeQuery.order("created_at", { ascending: false }).limit(limit),
        bindingQuery.order("activated_at", { ascending: false }).limit(limit),
      ]);
      if (regs.error || challenges.error || bindings.error) {
        return apiError("BACKEND_UNAVAILABLE", "Could not load device records.", 503, path, req, rid);
      }
      return apiJson({
        ok: true,
        registrations: regs.data ?? [], registrations_total: regs.count ?? 0,
        challenges: challenges.data ?? [], challenges_total: challenges.count ?? 0,
        bindings: bindings.data ?? [], bindings_total: bindings.count ?? 0,
      }, 200, path, req, rid);
    }
    if (path === "/admin/replacement-challenges" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const accountId = url.searchParams.get("account_id");
      let query = client.schema("pk_private").from("pk_replacement_challenges")
        .select("id, account_id, device_id, old_key_id, old_entitlement_id, old_version, expires_at, consumed_at, created_at", { count: "exact" });
      if (accountId) query = query.eq("account_id", accountId);
      const { data, count, error } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load replacement challenges.", 503, path, req, rid);
      return apiJson({ ok: true, challenges: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    // --- Activation keys: create more keys, list, inspect, revoke current key, replace ---
    if (path === "/admin/keys" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      let query = client.schema("pk_private").from("pk_license_keys")
        .select("id, masked_key, plan_id, batch_id, created_at, redeem_by, duration_days, is_lifetime, max_redemptions, redemption_count, device_limit, status, assigned_account, notes, creation_source, revoked_at, revocation_reason, disabled_at, replaced_by_key_id, replacement_of_key_id", { count: "exact" });
      const status = url.searchParams.get("status");
      const planId = url.searchParams.get("plan_id");
      const search = (url.searchParams.get("search") ?? "").trim().replace(/[%_]/g, "");
      if (status) query = query.eq("status", status);
      if (planId) query = query.eq("plan_id", planId);
      if (search) query = query.ilike("masked_key", `%${search}%`);
      const { data, count, error } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load license records.", 503, path, req, rid);
      return apiJson({ ok: true, keys: data ?? [], total: count ?? 0, limit, offset }, 200, path, req, rid);
    }
    if (path === "/admin/keys" && method === "POST") {
      if (admin.role === "viewer" || admin.role === "support") {
        return apiError("ADMIN_FORBIDDEN", "Your role cannot create activation keys.", 403, path, req, rid);
      }
      const idem = await idempotency(client, "admin.keys.create", admin.userId, req, body, path);
      if (idem.replay) return idem.replay;
      const planId = sanitizeText(body.planId, 64);
      const quantity = Number(body.quantity ?? 1);
      if (!planId) return apiError("INVALID_REQUEST", "Choose a plan.", 400, path, req, rid);
      if (!Number.isInteger(quantity) || quantity < 1 || quantity > 1) {
        return apiError("INVALID_REQUEST", "Single-key creation accepts quantity 1. Use /admin/keys/batch for batches.", 400, path, req, rid);
      }
      let redeemBy: string | null = null;
      if (typeof body.redeemBy === "string" && body.redeemBy.trim()) {
        const parsed = Date.parse(body.redeemBy);
        if (Number.isNaN(parsed)) return apiError("INVALID_REQUEST", "Invalid redemption deadline.", 400, path, req, rid);
        redeemBy = new Date(parsed).toISOString();
      }
      let durationDays: number | null = null;
      if (body.durationDays !== undefined && body.durationDays !== null && body.durationDays !== "") {
        durationDays = Number(body.durationDays);
        if (!Number.isInteger(durationDays) || durationDays < 1 || durationDays > 36500) {
          return apiError("INVALID_REQUEST", "Duration must be between 1 and 36500 days.", 400, path, req, rid);
        }
      }
      let issued;
      try {
        issued = await issueKeys(client, admin, {
          planId, quantity: 1, format: parseFormat(body), redeemBy, durationDays,
          lifetime: body.lifetime === true,
          maxRedemptions: body.maxRedemptions === undefined ? undefined : Number(body.maxRedemptions),
          assignedAccount: sanitizeText(body.assignedAccount, 200),
          notes: sanitizeText(body.notes, 2000),
          batchName: sanitizeText(body.batchName, 160) ?? undefined,
          allowRepeatAccount: body.allowRepeatAccount === true,
        });
      } catch (error) {
        const code = error instanceof Error ? error.message : "";
        if (code === "UNKNOWN_PLAN") return apiError("INVALID_REQUEST", "Unknown plan.", 400, path, req, rid);
        if (code === "INVALID_QUANTITY") return apiError("INVALID_REQUEST", "Invalid key quantity.", 400, path, req, rid);
        if (code.length > 0 && !["BACKEND_UNAVAILABLE", "KEY_GENERATION_NOT_CONFIGURED"].includes(code)) {
          return apiError("INVALID_KEY_FORMAT", code, 400, path, req, rid);
        }
        return apiError("BACKEND_UNAVAILABLE", "Could not generate keys.", 503, path, req, rid);
      }
      await writeAudit(client, admin, "keys.generated", "batch", issued.batchId, {
        plan_id: planId, quantity: 1, assigned_account: sanitizeText(body.assignedAccount, 200),
        lifetime: body.lifetime === true, duration_days: durationDays, redeem_by: redeemBy,
      });
      const response = apiJson({
        ok: true, batch_id: issued.batchId, plan_id: planId, keys: issued.keys,
        warning: "Copy this key now. The full key is never stored and cannot be shown again.",
      }, 201, path, req, rid);
      await idem.complete(response, null);
      return response;
    }
    if (path === "/admin/keys/batch" && method === "POST") {
      if (admin.role === "viewer" || admin.role === "support") {
        return apiError("ADMIN_FORBIDDEN", "Your role cannot create activation keys.", 403, path, req, rid);
      }
      const idem = await idempotency(client, "admin.keys.batch", admin.userId, req, body, path);
      if (idem.replay) return idem.replay;
      const maxBatch = Math.max(1, Math.min(5000, Number(await getConfig<number>(client, "max_batch_quantity", 500)) || 500));
      const planId = sanitizeText(body.planId, 64);
      const quantity = Number(body.quantity ?? 1);
      if (!planId) return apiError("INVALID_REQUEST", "Choose a plan.", 400, path, req, rid);
      if (!Number.isInteger(quantity) || quantity < 1 || quantity > maxBatch) {
        return apiError("INVALID_REQUEST", `Quantity must be between 1 and ${maxBatch}.`, 400, path, req, rid);
      }
      let redeemBy: string | null = null;
      if (typeof body.redeemBy === "string" && body.redeemBy.trim()) {
        const parsed = Date.parse(body.redeemBy);
        if (Number.isNaN(parsed)) return apiError("INVALID_REQUEST", "Invalid redemption deadline.", 400, path, req, rid);
        redeemBy = new Date(parsed).toISOString();
      }
      let durationDays: number | null = null;
      if (body.durationDays !== undefined && body.durationDays !== null && body.durationDays !== "") {
        durationDays = Number(body.durationDays);
        if (!Number.isInteger(durationDays) || durationDays < 1 || durationDays > 36500) {
          return apiError("INVALID_REQUEST", "Duration must be between 1 and 36500 days.", 400, path, req, rid);
        }
      }
      let issued;
      try {
        issued = await issueKeys(client, admin, {
          planId, quantity, format: parseFormat(body), redeemBy, durationDays,
          lifetime: body.lifetime === true,
          maxRedemptions: body.maxRedemptions === undefined ? undefined : Number(body.maxRedemptions),
          assignedAccount: sanitizeText(body.assignedAccount, 200),
          notes: sanitizeText(body.notes, 2000),
          batchName: sanitizeText(body.batchName, 160) ?? undefined,
          allowRepeatAccount: body.allowRepeatAccount === true,
        });
      } catch (error) {
        const code = error instanceof Error ? error.message : "";
        if (["UNKNOWN_PLAN", "INVALID_QUANTITY"].includes(code)) return apiError("INVALID_REQUEST", "Invalid plan or quantity.", 400, path, req, rid);
        if (code.length > 0 && !["BACKEND_UNAVAILABLE", "KEY_GENERATION_NOT_CONFIGURED"].includes(code)) {
          return apiError("INVALID_KEY_FORMAT", code, 400, path, req, rid);
        }
        return apiError("BACKEND_UNAVAILABLE", "Could not generate keys.", 503, path, req, rid);
      }
      const { data: job } = await client.schema("pk_private").from("pk_admin_jobs").insert({
        actor_user_id: admin.userId, action: "keys.batch", status: "completed", total: quantity, completed: quantity,
        results: issued.keys.map((k) => ({ id: k.id, masked_key: k.masked_key, outcome: "created" })),
      }).select("id").single();
      await writeAudit(client, admin, "keys.generated", "batch", issued.batchId, {
        plan_id: planId, quantity, job_id: job?.id ?? null, lifetime: body.lifetime === true, redeem_by: redeemBy,
      });
      const response = apiJson({
        ok: true, batch_id: issued.batchId, job_id: job?.id ?? null, plan_id: planId, keys: issued.keys,
        warning: "Copy these keys now. The full keys are never stored and cannot be shown again.",
      }, 201, path, req, rid);
      await idem.complete(response, null);
      return response;
    }
    if (seg[1] === "keys" && seg[2] && seg.length >= 3) {
      const keyId = seg[2];
      if (seg.length === 3 && method === "GET") {
        const { data: key } = await client.schema("pk_private").from("pk_license_keys")
          .select("id, masked_key, plan_id, batch_id, created_at, redeem_by, duration_days, is_lifetime, max_redemptions, redemption_count, device_limit, status, assigned_account, notes, creation_source, revoked_at, revocation_reason, disabled_at, replaced_by_key_id, replacement_of_key_id, metadata")
          .eq("id", keyId).maybeSingle();
        if (!key) return apiError("NOT_FOUND", "Activation key not found.", 404, path, req, rid);
        const { data: bindings } = await client.schema("pk_private").from("pk_device_bindings")
          .select("id, account_id, device_id, device_name, platform, status, activated_at, last_verified_at, removed_at, removal_reason")
          .eq("license_key_id", keyId).order("activated_at", { ascending: false });
        return apiJson({ ok: true, key, devices: bindings ?? [], active_devices: (bindings ?? []).filter((b) => b.status === "active") }, 200, path, req, rid);
      }
      if (seg[3] === "redemptions" && method === "GET") {
        const { data } = await client.schema("pk_private").from("pk_redemptions")
          .select("id, account_id, plan_id, entitlement_id, masked_key, redeemed_at, metadata")
          .eq("license_key_id", keyId).order("redeemed_at", { ascending: false }).limit(200);
        return apiJson({ ok: true, redemptions: data ?? [] }, 200, path, req, rid);
      }
      if (seg[3] === "devices" && method === "GET") {
        const { data } = await client.schema("pk_private").from("pk_device_bindings")
          .select("id, account_id, device_id, device_name, platform, status, activated_at, last_verified_at, removed_at, removal_reason")
          .eq("license_key_id", keyId).order("activated_at", { ascending: false }).limit(500);
        return apiJson({ ok: true, devices: data ?? [] }, 200, path, req, rid);
      }
      if (seg[3] === "revoke" && method === "POST") {
        if (admin.role !== "admin" && admin.role !== "owner") {
          return apiError("ADMIN_FORBIDDEN", "Your role cannot revoke keys.", 403, path, req, rid);
        }
        const reason = sanitizeText(body.reason, 500) ?? "revoked_by_admin";
        const idem = await idempotency(client, "admin.key.revoke", admin.userId, req, body, path);
        if (idem.replay) return idem.replay;
        const { data: key } = await client.schema("pk_private").from("pk_license_keys")
          .select("id, status, masked_key, plan_id, redemption_count").eq("id", keyId).maybeSingle();
        if (!key) return apiError("NOT_FOUND", "Activation key not found.", 404, path, req, rid);
        const { data, error } = await client.schema("pk_private").rpc("pk_revoke_key_cascade", {
          p_key_id: keyId, p_actor_user_id: admin.userId, p_reason: reason, p_now: new Date().toISOString(),
        });
        const mapped = rpcError(error, path, req, rid);
        if (mapped) return mapped;
        const { data: affected } = await client.schema("pk_private").from("pk_device_bindings")
          .select("account_id").eq("license_key_id", keyId);
        for (const accountId of [...new Set((affected ?? []).map((a) => String(a.account_id)))]) {
          await broadcastEntitlementChange(accountId);
        }
        await writeAudit(client, admin, "key.revoked", "license_key", keyId, {
          masked_key: key.masked_key, plan_id: key.plan_id, redemption_count: key.redemption_count, reason,
          result: data,
        });
        const response = apiJson({ ok: true, key_id: keyId, status: "revoked", ...(data as Record<string, unknown>) }, 200, path, req, rid);
        await idem.complete(response, null);
        return response;
      }
      if (seg[3] === "replace" && method === "POST") {
        if (admin.role !== "admin" && admin.role !== "owner") {
          return apiError("ADMIN_FORBIDDEN", "Your role cannot replace keys.", 403, path, req, rid);
        }
        const { data: oldKey } = await client.schema("pk_private").from("pk_license_keys")
          .select("id, plan_id, masked_key, status, assigned_account").eq("id", keyId).maybeSingle();
        if (!oldKey) return apiError("NOT_FOUND", "Activation key not found.", 404, path, req, rid);
        if (oldKey.status === "revoked") return apiError("KEY_REVOKED", "A revoked key cannot be replaced again. Create a new key.", 409, path, req, rid);
        const idem = await idempotency(client, "admin.key.replace", admin.userId, req, body, path);
        if (idem.replay) return idem.replay;
        const reason = sanitizeText(body.reason, 500) ?? "replaced_by_admin";
        let issued;
        try {
          issued = await issueKeys(client, admin, {
            planId: String(oldKey.plan_id), quantity: 1, assignedAccount: oldKey.assigned_account,
            notes: `Replacement for ${oldKey.masked_key}`, creationSource: "admin_replacement",
          });
        } catch {
          return apiError("BACKEND_UNAVAILABLE", "Could not create the replacement key.", 503, path, req, rid);
        }
        const replacement = issued.keys[0];
        const { error: cascadeError } = await client.schema("pk_private").rpc("pk_revoke_key_cascade", {
          p_key_id: keyId, p_actor_user_id: admin.userId, p_reason: reason, p_now: new Date().toISOString(),
        });
        if (cascadeError) {
          await client.schema("pk_private").from("pk_license_keys").delete().eq("batch_id", issued.batchId);
          await client.schema("pk_private").from("pk_license_batches").delete().eq("id", issued.batchId);
          return apiError("BACKEND_UNAVAILABLE", "Could not replace the key.", 503, path, req, rid);
        }
        await client.schema("pk_private").from("pk_license_keys").update({ replacement_of_key_id: keyId }).eq("id", replacement.id);
        await client.schema("pk_private").from("pk_license_keys").update({ replaced_by_key_id: replacement.id }).eq("id", keyId);
        await writeAudit(client, admin, "key.replaced", "license_key", keyId, {
          old_masked_key: oldKey.masked_key, new_key_id: replacement.id, new_masked_key: replacement.masked_key, reason,
        });
        const response = apiJson({
          ok: true, replaced_key_id: keyId, key: replacement,
          warning: "Copy the new key now. The old key is permanently revoked. The full key cannot be shown again.",
        }, 200, path, req, rid);
        await idem.complete(response, null);
        return response;
      }
    }
    if (path === "/admin/keys/bulk-revoke" && method === "POST") {
      if (admin.role !== "admin" && admin.role !== "owner") {
        return apiError("ADMIN_FORBIDDEN", "Your role cannot revoke keys.", 403, path, req, rid);
      }
      const ids = Array.isArray(body.keyIds) ? body.keyIds.map(String).filter(Boolean).slice(0, 100) : [];
      if (ids.length === 0) return apiError("INVALID_REQUEST", "Provide up to 100 keyIds.", 400, path, req, rid);
      const reason = sanitizeText(body.reason, 500) ?? "bulk_revoked_by_admin";
      const results: Array<Record<string, unknown>> = [];
      for (const keyId of ids) {
        const { data, error } = await client.schema("pk_private").rpc("pk_revoke_key_cascade", {
          p_key_id: keyId, p_actor_user_id: admin.userId, p_reason: reason, p_now: new Date().toISOString(),
        });
        results.push(error ? { key_id: keyId, ok: false, error: "failed" } : { key_id: keyId, ok: true, result: data });
      }
      await writeAudit(client, admin, "keys.bulk_revoked", "license_key", null, { key_ids: ids, reason, results });
      return apiJson({ ok: true, results }, 200, path, req, rid);
    }
    if (path === "/admin/members" && method === "GET") {
      const search = (url.searchParams.get("search") ?? "").trim().slice(0, 200);
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      if (!search) return apiJson({ ok: true, members: [], limit, offset }, 200, path, req, rid);
      const { data: entitlements } = await client.schema("pk_private").from("pk_user_entitlements")
        .select("account_id, plan_id, source, activated_at, expires_at, is_lifetime, revoked_at")
        .ilike("account_id", `%${search.replace(/[%_]/g, "")}%`).order("activated_at", { ascending: false }).range(offset, offset + limit - 1);
      return apiJson({ ok: true, members: entitlements ?? [], limit, offset }, 200, path, req, rid);
    }
    if (seg[1] === "members" && seg[2]) {
      const accountId = seg[2];
      if (seg.length === 3 && method === "GET") {
        const state = await entitlementWithDevices(client, accountId);
        const { data: link } = await client.schema("pk_private").from("pk_patreon_links")
          .select("connection_status, linked_at, last_verified_at, last_verification_status").eq("account_id", accountId).maybeSingle();
        return apiJson({ ok: true, account_id: accountId, entitlements: state.entitlements, devices: state.devices, patreon: link ?? null }, 200, path, req, rid);
      }
      if (seg[3] === "entitlements" && method === "GET") {
        const state = await entitlementWithDevices(client, accountId);
        return apiJson({ ok: true, account_id: accountId, entitlements: state.entitlements, current: state.current }, 200, path, req, rid);
      }
      if (seg[3] === "devices" && method === "GET" && seg.length === 4) {
        const { data } = await client.schema("pk_private").from("pk_device_bindings")
          .select("id, license_key_id, device_id, device_name, platform, status, activated_at, last_verified_at, removed_at, removal_reason")
          .eq("account_id", accountId).order("activated_at", { ascending: false }).limit(500);
        return apiJson({ ok: true, devices: data ?? [] }, 200, path, req, rid);
      }
      if (seg[3] === "devices" && seg[4] && seg[5] === "remove" && method === "POST") {
        if (admin.role !== "admin" && admin.role !== "owner" && admin.role !== "support") {
          return apiError("ADMIN_FORBIDDEN", "Your role cannot remove devices.", 403, path, req, rid);
        }
        const { data: binding } = await client.schema("pk_private").from("pk_device_bindings")
          .select("id, account_id, device_id").eq("account_id", accountId)
          .or(`id.eq.${seg[4]},device_id.eq.${seg[4]}`).maybeSingle();
        if (!binding) return apiError("NOT_FOUND", "Device not found.", 404, path, req, rid);
        const reason = sanitizeText(body.reason, 300) ?? "removed_by_admin";
        const { data, error } = await client.schema("pk_private").rpc("pk_remove_device_binding", {
          p_binding_id: binding.id, p_account_id: accountId, p_reason: reason,
          p_actor: admin.email ?? admin.userId, p_actor_user_id: admin.userId, p_now: new Date().toISOString(),
        });
        const mapped = rpcError(error, path, req, rid);
        if (mapped) return mapped;
        await writeAudit(client, admin, "device.removed", "device_binding", String(binding.id), { account_id: accountId, reason });
        await broadcastEntitlementChange(accountId);
        return apiJson({ ok: true, ...(data as Record<string, unknown>) }, 200, path, req, rid);
      }
    }
    if (path === "/admin/credentials" && method === "GET") {
      if (admin.role !== "owner") {
        return apiError("ADMIN_FORBIDDEN", "Only the owner can view production credential metadata.", 403, path, req, rid);
      }
      return apiJson({ ok: true, ...(await buildGenerationCredentialPayload(client)) }, 200, path, req, rid);
    }
    if (path === "/admin/security/restrictions" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const accountId = url.searchParams.get("account_id");
      const status = url.searchParams.get("status");
      let query = client.schema("pk_private").from("pk_account_restrictions")
        .select("id, account_id, restriction_type, reason, status, created_at, restored_at, restore_reason", { count: "exact" });
      if (accountId) query = query.eq("account_id", accountId);
      if (status) query = query.eq("status", status);
      const { data, count, error } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load account restrictions.", 503, path, req, rid);
      return apiJson({ ok: true, restrictions: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (path === "/admin/security/sessions" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const accountId = url.searchParams.get("account_id");
      const status = url.searchParams.get("status");
      let query = client.schema("pk_private").from("pk_playback_sessions")
        .select("id, account_id, device_id, entitlement_id, status, acquired_at, refreshed_at, expires_at, released_at, metadata", { count: "exact" });
      if (accountId) query = query.eq("account_id", accountId);
      if (status) query = query.eq("status", status);
      const { data, count, error } = await query.order("acquired_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not load playback sessions.", 503, path, req, rid);
      return apiJson({ ok: true, sessions: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (path === "/admin/fulfillments" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const { data, count } = await client.schema("pk_private").from("pk_fulfillments")
        .select("id, account_id, source, source_ref, plan_id, status, license_key_id, issued_at, last_error_code, created_at, updated_at", { count: "exact" })
        .order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      return apiJson({ ok: true, fulfillments: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (seg[1] === "fulfillments" && seg[2]) {
      const fulfillmentId = seg[2];
      if (seg.length === 3 && method === "GET") {
        const { data: fulfillment } = await client.schema("pk_private").from("pk_fulfillments")
          .select("*").eq("id", fulfillmentId).maybeSingle();
        if (!fulfillment) return apiError("NOT_FOUND", "Fulfillment not found.", 404, path, req, rid);
        const { data: bindings } = fulfillment.license_key_id
          ? await client.schema("pk_private").from("pk_device_bindings")
            .select("id, device_id, device_name, platform, status, activated_at, removed_at").eq("license_key_id", fulfillment.license_key_id)
          : { data: [] };
        return apiJson({ ok: true, fulfillment, device_bindings: bindings ?? [] }, 200, path, req, rid);
      }
      if (seg[3] === "reconcile" && method === "POST") {
        const { data: fulfillment } = await client.schema("pk_private").from("pk_fulfillments")
          .select("*").eq("id", fulfillmentId).maybeSingle();
        if (!fulfillment) return apiError("NOT_FOUND", "Fulfillment not found.", 404, path, req, rid);
        const link = await getPatreonLinkByAccount(client, String(fulfillment.account_id));
        if (!link) return apiError("NOT_LINKED", "This account has no linked Patreon membership.", 404, path, req, rid);
        const reconcile = await reconcilePatreonLink(client, link, { forceRefresh: false });
        await writeAudit(client, admin, "fulfillment.reconciled", "fulfillment", fulfillmentId, {
          account_id: fulfillment.account_id, status: reconcile.status, entitlement_action: reconcile.entitlement_action,
        });
        if (reconcile.entitlement_action) await broadcastEntitlementChange(String(fulfillment.account_id));
        return apiJson({ ok: true, reconcile: { status: reconcile.status, entitlement_action: reconcile.entitlement_action, transient: reconcile.transient, error_code: reconcile.error_code } }, 200, path, req, rid);
      }
      if (seg[3] === "retry" && method === "POST") {
        const { data: fulfillment } = await client.schema("pk_private").from("pk_fulfillments")
          .select("*").eq("id", fulfillmentId).maybeSingle();
        if (!fulfillment) return apiError("NOT_FOUND", "Fulfillment not found.", 404, path, req, rid);
        if (fulfillment.status === "issued") {
          return apiJson({ ok: true, already_issued: true, status: "issued", license_key_id: fulfillment.license_key_id }, 200, path, req, rid);
        }
        const result = await claimOrGenerateFulfillment(client, String(fulfillment.account_id), req, path, rid, admin);
        await writeAudit(client, admin, "fulfillment.retried", "fulfillment", fulfillmentId, { account_id: fulfillment.account_id });
        return result;
      }
    }
    if (path === "/admin/patreon/status" && method === "GET") {
      const config = await getPatreonConfig(client);
      const env = patreonEnvPresence();
      const mappings = config.campaign_id ? await getPatreonTierMappings(client, config.campaign_id) : [];
      const { count: linkCount } = await client.schema("pk_private").from("pk_patreon_links").select("id", { count: "exact", head: true });
      const { count: pendingWebhooks } = await client.schema("pk_private").from("pk_patreon_webhook_events")
        .select("id", { count: "exact", head: true }).in("processing_status", ["pending", "failed"]);
      return apiJson({
        ok: true, config, environment: env,
        configuration_ready: Object.values(env).every(Boolean) && Boolean(config.campaign_id) && mappings.length > 0,
        health: { links: linkCount ?? 0, pending_or_failed_webhooks: pendingWebhooks ?? 0 },
      }, 200, path, req, rid);
    }
    if (path === "/admin/patreon/tiers" && method === "GET") {
      const config = await getPatreonConfig(client);
      const mappings = config.campaign_id ? await getPatreonTierMappings(client, config.campaign_id) : [];
      const { data: plans } = await client.from("pk_plans").select("id, name, is_enabled, max_devices, metadata").order("display_priority", { ascending: true });
      return apiJson({ ok: true, campaign_id: config.campaign_id || null, tier_mappings: mappings, plans: plans ?? [] }, 200, path, req, rid);
    }
    if (path === "/admin/patreon/events" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const { data } = await client.schema("pk_private").from("pk_patreon_webhook_events")
        .select("id, event_type, campaign_id, patreon_user_id, processing_status, attempts, last_error_code, received_at, processed_at")
        .order("received_at", { ascending: false }).range(offset, offset + limit - 1);
      return apiJson({ ok: true, events: data ?? [] }, 200, path, req, rid);
    }
    if (seg[1] === "patreon" && seg[2] === "events" && seg[3] && seg[4] === "reconcile" && method === "POST") {
      const { data: event } = await client.schema("pk_private").from("pk_patreon_webhook_events")
        .select("id, patreon_user_id, processing_status").eq("id", seg[3]).maybeSingle();
      if (!event) return apiError("NOT_FOUND", "Patreon event not found.", 404, path, req, rid);
      if (!event.patreon_user_id) return apiError("INVALID_REQUEST", "The event has no linked Patreon user.", 409, path, req, rid);
      const { data: link } = await client.schema("pk_private").from("pk_patreon_links")
        .select("*").eq("patreon_user_id", event.patreon_user_id).maybeSingle();
      if (!link) return apiError("NOT_LINKED", "No linked Listenify account for this Patreon user.", 404, path, req, rid);
      const reconcile = await reconcilePatreonLink(client, link, { forceRefresh: false });
      await writeAudit(client, admin, "patreon.event_reconciled", "patreon_event", seg[3], {
        status: reconcile.status, entitlement_action: reconcile.entitlement_action,
      });
      return apiJson({ ok: true, reconcile: { status: reconcile.status, entitlement_action: reconcile.entitlement_action } }, 200, path, req, rid);
    }
    if (path === "/admin/security/events" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const severity = url.searchParams.get("severity");
      const accountId = url.searchParams.get("account_id");
      let query = client.schema("pk_private").from("pk_security_events")
        .select("id, account_id, event_type, severity, device_id, license_key_id, actor, details, review_status, policy_version, created_at", { count: "exact" });
      if (severity) query = query.eq("severity", severity);
      if (accountId) query = query.eq("account_id", accountId);
      const { data, count } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      return apiJson({ ok: true, events: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (seg[1] === "security" && seg[2] === "events" && seg[3] && seg[4] === "review" && method === "POST") {
      if (admin.role !== "admin" && admin.role !== "owner") {
        return apiError("ADMIN_FORBIDDEN", "Only administrators can review security events.", 403, path, req, rid);
      }
      const reviewStatus = sanitizeText(body.reviewStatus, 32);
      if (reviewStatus !== "reviewed" && reviewStatus !== "dismissed" && reviewStatus !== "open") {
        return apiError("INVALID_REQUEST", "reviewStatus must be reviewed, dismissed or open.", 400, path, req, rid);
      }
      const { data, error } = await client.schema("pk_private").from("pk_security_events")
        .update({ review_status: reviewStatus }).eq("id", seg[3])
        .select("id, account_id, event_type, severity, device_id, license_key_id, actor, details, review_status, policy_version, created_at")
        .maybeSingle();
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not update the security event.", 503, path, req, rid);
      if (!data) return apiError("NOT_FOUND", "Security event not found.", 404, path, req, rid);
      await writeAudit(client, admin, "security_event.reviewed", "security_event", seg[3], { review_status: reviewStatus });
      return apiJson({ ok: true, event: data }, 200, path, req, rid);
    }
    if (seg[1] === "security" && seg[2] === "sessions" && seg[3] && seg[4] === "revoke" && method === "POST") {
      if (admin.role !== "admin" && admin.role !== "owner" && admin.role !== "support") {
        return apiError("ADMIN_FORBIDDEN", "Your role cannot revoke sessions.", 403, path, req, rid);
      }
      const reason = sanitizeText(body.reason, 300) ?? "revoked_by_admin";
      const { data: session } = await client.schema("pk_private").from("pk_playback_sessions")
        .select("id, account_id").eq("id", seg[3]).maybeSingle();
      if (!session) return apiError("NOT_FOUND", "Session not found.", 404, path, req, rid);
      const { error } = await client.schema("pk_private").from("pk_playback_sessions")
        .update({ status: "revoked", released_at: new Date().toISOString() }).eq("id", seg[3]);
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not revoke the session.", 503, path, req, rid);
      await writeAudit(client, admin, "session.revoked", "playback_session", seg[3], { account_id: session.account_id, reason });
      return apiJson({ ok: true, session_id: seg[3], status: "revoked" }, 200, path, req, rid);
    }
    if (seg[1] === "security" && seg[2] === "accounts" && seg[3] && (seg[4] === "restrict" || seg[4] === "restore") && method === "POST") {
      if (admin.role !== "admin" && admin.role !== "owner") {
        return apiError("ADMIN_FORBIDDEN", "Only administrators can restrict or restore accounts.", 403, path, req, rid);
      }
      const accountId = seg[3];
      const reason = sanitizeText(body.reason, 500);
      if (!reason) return apiError("INVALID_REQUEST", "A reason is required.", 400, path, req, rid);
      if (seg[4] === "restrict") {
        const { data, error } = await client.schema("pk_private").from("pk_account_restrictions").insert({
          account_id: accountId, restriction_type: sanitizeText(body.restrictionType, 64) ?? "manual_review",
          reason, created_by: admin.userId,
        }).select("id, account_id, status, created_at").single();
        if (error) return apiError("BACKEND_UNAVAILABLE", "Could not restrict the account.", 503, path, req, rid);
        await writeAudit(client, admin, "account.restricted", "account", accountId, { reason, restriction_type: body.restrictionType ?? "manual_review" });
        return apiJson({ ok: true, restriction: data }, 200, path, req, rid);
      }
      const { data, error } = await client.schema("pk_private").from("pk_account_restrictions")
        .update({ status: "restored", restored_at: new Date().toISOString(), restored_by: admin.userId, restore_reason: reason })
        .eq("account_id", accountId).eq("status", "active").select("id, account_id, status, restored_at").maybeSingle();
      if (error) return apiError("BACKEND_UNAVAILABLE", "Could not restore the account.", 503, path, req, rid);
      await writeAudit(client, admin, "account.restored", "account", accountId, { reason });
      return apiJson({ ok: true, restriction: data }, 200, path, req, rid);
    }
    if (path === "/admin/audit" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const { data, count } = await client.schema("pk_private").from("pk_admin_audit_logs")
        .select("id, admin_user_id, admin_email, action, target_type, target_id, details, created_at", { count: "exact" })
        .order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      return apiJson({ ok: true, entries: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (path === "/admin/policies" && method === "GET") {
      const { data: plans } = await client.from("pk_plans").select("id, name, is_enabled, max_devices, display_priority, metadata").order("display_priority", { ascending: true });
      const { data: configRows } = await client.schema("pk_private").from("pk_configuration")
        .select("key, value").in("key", ["existing_membership_policy", "offline_validity_hours", "default_duration_days", "max_batch_quantity", "replacement_challenge_ttl_seconds", "playback_lease_ttl_seconds"]);
      return apiJson({ ok: true, plans: plans ?? [], policy: configRows ?? [] }, 200, path, req, rid);
    }
    if (path === "/admin/diagnostics" && method === "GET") {
      const credential = await buildGenerationCredentialPayload(client);
      const { count: failedEvents } = await client.schema("pk_private").from("pk_patreon_webhook_events")
        .select("id", { count: "exact", head: true }).in("processing_status", ["failed", "exhausted"]);
      const { count: failedJobs } = await client.schema("pk_private").from("pk_admin_jobs")
        .select("id", { count: "exact", head: true }).in("status", ["failed", "partial"]);
      return apiJson({
        ok: true, api_version: API_VERSION, server_time: new Date().toISOString(),
        generation_credential_configured: credential.configured,
        failed_patreon_events: failedEvents ?? 0, failed_admin_jobs: failedJobs ?? 0,
      }, 200, path, req, rid);
    }
    if (path === "/admin/jobs" && method === "GET") {
      const { limit, offset } = parsePagination(Object.fromEntries(url.searchParams.entries()));
      const status = url.searchParams.get("status");
      let query = client.schema("pk_private").from("pk_admin_jobs")
        .select("id, actor_user_id, action, status, total, completed, results, created_at, updated_at", { count: "exact" });
      if (status) query = query.eq("status", status);
      const { data, count } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      return apiJson({ ok: true, jobs: data ?? [], total: count ?? 0 }, 200, path, req, rid);
    }
    if (seg[1] === "jobs" && seg[2] && seg.length === 3 && method === "GET") {
      const { data } = await client.schema("pk_private").from("pk_admin_jobs")
        .select("id, actor_user_id, action, status, total, completed, results, created_at, updated_at").eq("id", seg[2]).maybeSingle();
      if (!data) return apiError("NOT_FOUND", "Job not found.", 404, path, req, rid);
      return apiJson({ ok: true, job: data }, 200, path, req, rid);
    }
    return apiError("NOT_FOUND", "Unknown administration route.", 404, path, req, rid);
  }

  // Legacy-compatible aliases are intentionally not exposed here. Existing
  // pk-* functions stay separate and remain the compatibility surface.
  return apiError("NOT_FOUND", "Unknown API route.", 404, path, req, rid);
}

Deno.serve(async (req) => {
  const rid = requestId(req);
  const path = apiRelativePath(new URL(req.url).pathname);
  try {
    const response = await handle(req);
    return await finalize(response, path, req, rid);
  } catch (error) {
    const code = error instanceof Error ? error.message : "";
    if (code.includes("Missing Supabase service configuration")) {
      return await finalize(apiError("BACKEND_UNAVAILABLE", "Service configuration is missing.", 503, path, req, rid), path, req, rid);
    }
    return await finalize(apiError("BACKEND_UNAVAILABLE", "The service is temporarily unavailable.", 503, path, req, rid), path, req, rid);
  }
});

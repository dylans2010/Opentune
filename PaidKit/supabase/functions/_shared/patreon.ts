import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  PATREON_API_BASE,
  PATREON_TOKEN_URL,
  buildPatreonAuthorizeURL,
  decryptTokenBlob,
  encryptTokenBlob,
  evaluatePatreonMembership,
  nextPageUrl,
  parseIdentityMemberships,
  readPatreonEnv,
  type PatreonConfig,
  type PatreonEnvConfig,
  type PatreonEvaluation,
  type PatreonMemberState,
  type PatreonTierMapping,
  type PatreonTokenBlob,
} from "./patreon_pure.ts";
import { getConfig } from "./server.ts";

export class PatreonApiError extends Error {
  kind: "invalid_grant" | "unauthorized" | "rate_limited" | "transient" | "api_error" | "not_configured";
  status: number;
  retryAfterSeconds: number | null;
  constructor(kind: PatreonApiError["kind"], message: string, status = 0, retryAfterSeconds: number | null = null) {
    super(message);
    this.kind = kind;
    this.status = status;
    this.retryAfterSeconds = retryAfterSeconds;
  }
}

export function requirePatreonEnv(): PatreonEnvConfig {
  const env = readPatreonEnv();
  if (!env) throw new PatreonApiError("not_configured", "Patreon is not configured on this server.");
  return env;
}

export async function getPatreonConfig(client: SupabaseClient): Promise<PatreonConfig> {
  const raw = await getConfig<Record<string, unknown>>(client, "patreon_config", {});
  return {
    campaign_id: typeof raw?.campaign_id === "string" ? raw.campaign_id.trim() : "",
    creator_url: typeof raw?.creator_url === "string" ? raw.creator_url.trim() : "",
  };
}

export async function getPatreonTierMappings(client: SupabaseClient, campaignId: string): Promise<PatreonTierMapping[]> {
  const { data } = await client
    .schema("pk_private")
    .from("pk_patreon_tier_mappings")
    .select("tier_id, plan_id, precedence, is_enabled")
    .eq("campaign_id", campaignId)
    .order("precedence", { ascending: true });
  return ((data ?? []) as Array<Record<string, unknown>>).map((row) => ({
    tier_id: String(row.tier_id),
    plan_id: String(row.plan_id),
    precedence: Number(row.precedence ?? 100),
    is_enabled: row.is_enabled !== false,
  }));
}

export function buildAuthorizeURL(env: PatreonEnvConfig, state: string): string {
  return buildPatreonAuthorizeURL({ clientId: env.clientId, redirectUri: env.redirectUri, state });
}

async function patreonTokenRequest(params: Record<string, string>): Promise<Record<string, unknown>> {
  let response: Response;
  try {
    response = await fetch(PATREON_TOKEN_URL, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
      body: new URLSearchParams(params).toString(),
      signal: AbortSignal.timeout(15000),
    });
  } catch {
    throw new PatreonApiError("transient", "Patreon token endpoint is unreachable.");
  }
  const text = await response.text();
  let json: Record<string, unknown> = {};
  try {
    json = JSON.parse(text) as Record<string, unknown>;
  } catch {
    json = {};
  }
  if (response.ok) return json;
  const errorCode = typeof json.error === "string" ? json.error : "";
  if (response.status === 429) {
    const retryAfter = Number(response.headers.get("retry-after") ?? "");
    throw new PatreonApiError("rate_limited", "Patreon rate limit reached.", 429, Number.isFinite(retryAfter) ? retryAfter : null);
  }
  if (response.status >= 500) throw new PatreonApiError("transient", "Patreon is temporarily unavailable.", response.status);
  if (errorCode === "invalid_grant" || response.status === 400 || response.status === 401) {
    throw new PatreonApiError("invalid_grant", "Patreon authorization is no longer valid.", response.status);
  }
  throw new PatreonApiError("api_error", "Patreon token exchange failed.", response.status);
}

function tokenBlobFromResponse(json: Record<string, unknown>, previous?: PatreonTokenBlob): PatreonTokenBlob {
  const accessToken = typeof json.access_token === "string" ? json.access_token : "";
  if (!accessToken) throw new PatreonApiError("api_error", "Patreon returned no access token.");
  const expiresIn = Number(json.expires_in);
  const expiresAt = Number.isFinite(expiresIn) && expiresIn > 0 ? Math.floor(Date.now() / 1000) + Math.floor(expiresIn) : undefined;
  const refreshToken = typeof json.refresh_token === "string" && json.refresh_token
    ? json.refresh_token
    : previous?.refresh_token;
  const scope = typeof json.scope === "string" ? json.scope.split(/\s+/).filter(Boolean) : (previous?.scopes ?? []);
  return {
    access_token: accessToken,
    refresh_token: refreshToken,
    expires_at: expiresAt,
    scopes: scope,
    token_type: typeof json.token_type === "string" ? json.token_type : previous?.token_type,
  };
}

export async function exchangeAuthorizationCode(env: PatreonEnvConfig, code: string): Promise<PatreonTokenBlob> {
  const json = await patreonTokenRequest({
    grant_type: "authorization_code",
    code,
    client_id: env.clientId,
    client_secret: env.clientSecret,
    redirect_uri: env.redirectUri,
  });
  return tokenBlobFromResponse(json);
}

export async function refreshPatreonToken(env: PatreonEnvConfig, previous: PatreonTokenBlob): Promise<PatreonTokenBlob> {
  if (!previous.refresh_token) throw new PatreonApiError("invalid_grant", "Patreon issued no refresh token.");
  const json = await patreonTokenRequest({
    grant_type: "refresh_token",
    refresh_token: previous.refresh_token,
    client_id: env.clientId,
    client_secret: env.clientSecret,
  });
  return tokenBlobFromResponse(json, previous);
}

async function patreonGet(url: string, accessToken: string): Promise<Record<string, unknown>> {
  let response: Response;
  try {
    response = await fetch(url, {
      headers: { Authorization: `Bearer ${accessToken}`, Accept: "application/json" },
      signal: AbortSignal.timeout(15000),
    });
  } catch {
    throw new PatreonApiError("transient", "Patreon API is unreachable.");
  }
  if (response.status === 401) throw new PatreonApiError("unauthorized", "Patreon authorization was rejected.", 401);
  if (response.status === 429) {
    const retryAfter = Number(response.headers.get("retry-after") ?? "");
    throw new PatreonApiError("rate_limited", "Patreon rate limit reached.", 429, Number.isFinite(retryAfter) ? retryAfter : null);
  }
  if (response.status >= 500) throw new PatreonApiError("transient", "Patreon is temporarily unavailable.", response.status);
  if (!response.ok) throw new PatreonApiError("api_error", "Patreon API returned an error.", response.status);
  try {
    return (await response.json()) as Record<string, unknown>;
  } catch {
    throw new PatreonApiError("api_error", "Patreon API returned invalid JSON.");
  }
}

function identityURL(campaignId: string): string {
  const url = new URL(`${PATREON_API_BASE}/identity`);
  url.searchParams.set("include", "memberships,memberships.currently_entitled_tiers,memberships.campaign");
  url.searchParams.set("fields[member]", "patron_status,last_charge_status,last_charge_date,next_charge_date,will_pay_amount_cents,currently_entitled_amount_cents");
  url.searchParams.set("fields[tier]", "title,amount_cents");
  url.searchParams.set("page[size]", "100");
  void campaignId;
  return url.toString();
}

export interface PatreonIdentityResult {
  userId: string;
  members: PatreonMemberState[];
}

/** Fetch the linked user's identity and membership pages with the minimum scope. */
export async function fetchPatreonIdentity(
  accessToken: string,
  campaignId: string,
): Promise<PatreonIdentityResult> {
  let url: string | null = identityURL(campaignId);
  let userId = "";
  let firstData: Record<string, unknown> | null = null;
  const included: Array<Record<string, unknown>> = [];
  const membershipRefs: Array<{ id?: string; type?: string }> = [];
  let pages = 0;
  while (url && pages < 10) {
    pages += 1;
    const document = await patreonGet(url, accessToken);
    const data = document.data as Record<string, unknown> | undefined;
    if (!firstData && data) {
      firstData = data;
      userId = typeof data.id === "string" ? data.id : "";
    }
    if (Array.isArray(document.included)) {
      for (const item of document.included as Array<Record<string, unknown>>) {
        let duplicate = false;
        for (const existing of included) {
          if (existing.type === item.type && existing.id === item.id) { duplicate = true; break; }
        }
        if (!duplicate) included.push(item);
      }
    }
    const rels = (data?.relationships ?? {}) as Record<string, unknown>;
    const refs = (rels.memberships as { data?: Array<{ id?: string; type?: string }> } | undefined)?.data;
    if (Array.isArray(refs)) membershipRefs.push(...refs);
    url = nextPageUrl(document);
  }
  if (!firstData || !userId) throw new PatreonApiError("api_error", "Patreon identity response was incomplete.");
  const combined: Record<string, unknown> = {
    data: {
      ...firstData,
      relationships: {
        ...((firstData.relationships as Record<string, unknown> | undefined) ?? {}),
        memberships: { data: membershipRefs },
      },
    },
    included,
  };
  const members = parseIdentityMemberships(combined, userId, campaignId);
  return { userId, members };
}

function errorsMatch(error: unknown, kind: PatreonApiError["kind"]): boolean {
  return error instanceof PatreonApiError && error.kind === kind;
}

async function loadTokenBlob(client: SupabaseClient, env: PatreonEnvConfig, linkId: string): Promise<PatreonTokenBlob | null> {
  const { data } = await client
    .schema("pk_private")
    .from("pk_patreon_tokens")
    .select("encrypted_blob")
    .eq("link_id", linkId)
    .maybeSingle();
  if (!data?.encrypted_blob) return null;
  try {
    return await decryptTokenBlob(env.clientSecret, String(data.encrypted_blob));
  } catch {
    return null;
  }
}

export async function storeTokenBlob(
  client: SupabaseClient,
  env: PatreonEnvConfig,
  linkId: string,
  blob: PatreonTokenBlob,
): Promise<void> {
  const encrypted = await encryptTokenBlob(env.clientSecret, blob);
  const expiresAt = blob.expires_at ? new Date(blob.expires_at * 1000).toISOString() : null;
  await client.schema("pk_private").from("pk_patreon_tokens").upsert({
    link_id: linkId,
    encrypted_blob: encrypted,
    token_expires_at: expiresAt,
    updated_at: new Date().toISOString(),
  });
}

export interface PatreonLinkRow {
  id: string;
  account_id: string;
  patreon_user_id: string;
  campaign_id: string;
  connection_status: string;
  linked_at: string;
  last_verified_at: string | null;
  last_verification_status: string | null;
  last_verification_error: string | null;
}

export interface PatreonReconcileResult {
  status: string;
  evaluation: PatreonEvaluation | null;
  entitlement_action: string | null;
  transient: boolean;
  error_code: string | null;
}

/**
 * Refresh the stored provider tokens when needed, fetch authoritative
 * membership data and reconcile the provider-sourced entitlement.
 */
export async function reconcilePatreonLink(
  client: SupabaseClient,
  link: PatreonLinkRow,
  options: { forceRefresh?: boolean } = {},
): Promise<PatreonReconcileResult> {
  const now = Date.now();
  const nowIso = new Date(now).toISOString();
  let env: PatreonEnvConfig;
  try {
    env = requirePatreonEnv();
  } catch {
    return { status: "error", evaluation: null, entitlement_action: null, transient: false, error_code: "PATREON_NOT_CONFIGURED" };
  }

  const markReauth = async (): Promise<PatreonReconcileResult> => {
    await client.schema("pk_private").from("pk_patreon_links").update({
      connection_status: "reauthorization_required",
      last_verification_status: "reauthorization_required",
      last_verification_error: "reauthorization_required",
      updated_at: nowIso,
    }).eq("id", link.id);
    await client.schema("pk_private").from("pk_patreon_memberships").update({
      verification_status: "reauthorization_required",
      verification_error: "reauthorization_required",
      updated_at: nowIso,
    }).eq("link_id", link.id);
    return { status: "reauthorization_required", evaluation: null, entitlement_action: null, transient: false, error_code: "reauthorization_required" };
  };

  const markTransient = async (errorCode: string): Promise<PatreonReconcileResult> => {
    await client.schema("pk_private").from("pk_patreon_links").update({
      last_verification_error: errorCode,
      updated_at: nowIso,
    }).eq("id", link.id);
    await client.schema("pk_private").from("pk_patreon_memberships").update({
      verification_status: "error",
      verification_error: errorCode,
      updated_at: nowIso,
    }).eq("link_id", link.id);
    return { status: "error", evaluation: null, entitlement_action: null, transient: true, error_code: errorCode };
  };

  let tokenBlob = await loadTokenBlob(client, env, link.id);
  if (!tokenBlob) return markReauth();

  const expiresMs = tokenBlob.expires_at ? tokenBlob.expires_at * 1000 : 0;
  if ((options.forceRefresh || !expiresMs || expiresMs <= now + 60_000) && tokenBlob.refresh_token) {
    try {
      tokenBlob = await refreshPatreonToken(env, tokenBlob);
      await storeTokenBlob(client, env, link.id, tokenBlob);
    } catch (error) {
      if (errorsMatch(error, "invalid_grant") || errorsMatch(error, "unauthorized")) return markReauth();
      return markTransient("PATREON_UNAVAILABLE");
    }
  } else if (expiresMs && expiresMs <= now && !tokenBlob.refresh_token) {
    return markReauth();
  }

  let identity: PatreonIdentityResult;
  try {
    identity = await fetchPatreonIdentity(tokenBlob.access_token, link.campaign_id);
  } catch (error) {
    if (errorsMatch(error, "unauthorized") && tokenBlob.refresh_token) {
      try {
        tokenBlob = await refreshPatreonToken(env, tokenBlob);
        await storeTokenBlob(client, env, link.id, tokenBlob);
        identity = await fetchPatreonIdentity(tokenBlob.access_token, link.campaign_id);
      } catch (retryError) {
        if (errorsMatch(retryError, "invalid_grant") || errorsMatch(retryError, "unauthorized")) return markReauth();
        return markTransient("PATREON_UNAVAILABLE");
      }
    } else if (errorsMatch(error, "unauthorized")) {
      return markReauth();
    } else {
      return markTransient(errorsMatch(error, "rate_limited") || errorsMatch(error, "transient") ? "PATREON_UNAVAILABLE" : "PATREON_API_ERROR");
    }
  }

  if (identity.userId !== link.patreon_user_id) {
    return markTransient("PATREON_IDENTITY_MISMATCH");
  }

  const config = await getPatreonConfig(client);
  const mappings = await getPatreonTierMappings(client, link.campaign_id);
  const evaluation = evaluatePatreonMembership(identity.members, mappings, link.campaign_id);
  const member = evaluation.member;
  const verificationStatus = evaluation.status === "verified" ? "verified" : evaluation.status;

  await client.schema("pk_private").from("pk_patreon_memberships").upsert({
    link_id: link.id,
    account_id: link.account_id,
    patreon_user_id: link.patreon_user_id,
    campaign_id: link.campaign_id,
    patreon_member_id: member?.memberId ?? null,
    patron_status: member?.patronStatus ?? null,
    last_charge_status: member?.lastChargeStatus ?? null,
    last_charge_date: member?.lastChargeDate ?? null,
    next_charge_date: member?.nextChargeDate ?? null,
    will_pay_amount_cents: member?.willPayAmountCents ?? null,
    currently_entitled_amount_cents: member?.currentlyEntitledAmountCents ?? null,
    entitled_tier_ids: member?.entitledTierIds ?? evaluation.entitledTierIds,
    mapped_plan_id: evaluation.planId,
    verification_status: verificationStatus,
    verification_error: null,
    verified_at: nowIso,
    updated_at: nowIso,
    metadata: { campaign_id: config.campaign_id || link.campaign_id },
  }, { onConflict: "link_id" });

  let entitlementAction: string | null = null;
  if (evaluation.status === "verified" && evaluation.planId) {
    const offlineHoursRaw = await getConfig<number>(client, "offline_validity_hours", 168);
    const offlineHours = Math.max(1, Math.min(720, Number(offlineHoursRaw) || 168));
    const expiresAt = new Date(now + offlineHours * 3600_000).toISOString();
    const { data, error } = await client.schema("pk_private").rpc("pk_apply_patreon_entitlement", {
      p_account_id: link.account_id,
      p_plan_id: evaluation.planId,
      p_patreon_user_id: link.patreon_user_id,
      p_member_id: member?.memberId ?? null,
      p_campaign_id: link.campaign_id,
      p_expires_at: expiresAt,
      p_metadata: {
        patreon_status: member?.patronStatus ?? null,
        entitled_tier_ids: evaluation.entitledTierIds,
        mapped_plan_id: evaluation.planId,
        verified_at: nowIso,
      },
    });
    if (error) return markTransient("PATREON_ENTITLEMENT_UPDATE_FAILED");
    entitlementAction = (data as Record<string, unknown> | null)?.action as string ?? "activated";
    await client.schema("pk_private").from("pk_patreon_links").update({
      connection_status: "connected",
      last_verified_at: nowIso,
      last_verification_status: "verified",
      last_verification_error: null,
      updated_at: nowIso,
    }).eq("id", link.id);
  } else {
    const { data } = await client.schema("pk_private").rpc("pk_revoke_patreon_entitlement", {
      p_account_id: link.account_id,
      p_reason: `patreon_${evaluation.status}`,
    });
    entitlementAction = Number(data ?? 0) > 0 ? "revoked" : null;
    await client.schema("pk_private").from("pk_patreon_links").update({
      connection_status: "connected",
      last_verified_at: nowIso,
      last_verification_status: verificationStatus,
      last_verification_error: null,
      updated_at: nowIso,
    }).eq("id", link.id);
  }

  return { status: verificationStatus, evaluation, entitlement_action: entitlementAction, transient: false, error_code: null };
}

export async function getPatreonLinkByAccount(client: SupabaseClient, accountId: string): Promise<PatreonLinkRow | null> {
  const { data } = await client
    .schema("pk_private")
    .from("pk_patreon_links")
    .select("id, account_id, patreon_user_id, campaign_id, connection_status, linked_at, last_verified_at, last_verification_status, last_verification_error")
    .eq("account_id", accountId)
    .maybeSingle();
  return (data as PatreonLinkRow | null) ?? null;
}

export async function getPatreonLinkByPatreonUser(client: SupabaseClient, patreonUserId: string): Promise<PatreonLinkRow | null> {
  const { data } = await client
    .schema("pk_private")
    .from("pk_patreon_links")
    .select("id, account_id, patreon_user_id, campaign_id, connection_status, linked_at, last_verified_at, last_verification_status, last_verification_error")
    .eq("patreon_user_id", patreonUserId)
    .maybeSingle();
  return (data as PatreonLinkRow | null) ?? null;
}

export async function buildPatreonStatus(client: SupabaseClient, accountId: string) {
  const link = await getPatreonLinkByAccount(client, accountId);
  const config = await getPatreonConfig(client);
  const env = readPatreonEnv();
  const envPresence = {
    client_id: Boolean(Deno.env.get("PATREON_CLIENT_ID")?.trim()),
    client_secret: Boolean(Deno.env.get("PATREON_CLIENT_SECRET")?.trim()),
    redirect_uri: Boolean(Deno.env.get("PATREON_REDIRECT_URI")?.trim()),
    webhook_secret: Boolean(Deno.env.get("PATREON_WEBHOOK_SECRET")?.trim()),
  };
  const configured = Boolean(env) && Boolean(config.campaign_id);
  if (!link) {
    return {
      ok: true,
      account_id: accountId,
      configured,
      environment: envPresence,
      campaign_configured: Boolean(config.campaign_id),
      creator_url: config.creator_url,
      connected: false,
      status: "not_connected",
      linked_at: null,
      last_verified_at: null,
      verification_status: null,
      patreon_user_id: null,
      membership: null,
    };
  }
  const { data: membershipRow } = await client
    .schema("pk_private")
    .from("pk_patreon_memberships")
    .select("patron_status, last_charge_status, last_charge_date, next_charge_date, will_pay_amount_cents, currently_entitled_amount_cents, entitled_tier_ids, mapped_plan_id, verification_status, verification_error, verified_at, updated_at")
    .eq("link_id", link.id)
    .maybeSingle();
  const offlineHoursRaw = await getConfig<number>(client, "offline_validity_hours", 168);
  const offlineHours = Math.max(1, Math.min(720, Number(offlineHoursRaw) || 168));
  let status = "pending_verification";
  if (link.connection_status === "reauthorization_required") {
    status = "reauthorization_required";
  } else if (!membershipRow) {
    status = "pending_verification";
  } else {
    const vs = String(membershipRow.verification_status ?? "pending");
    if (vs === "verified") {
      const verifiedAt = membershipRow.verified_at ? Date.parse(String(membershipRow.verified_at)) : 0;
      status = verifiedAt > 0 && Date.now() - verifiedAt <= offlineHours * 3600_000 ? "active" : "stale";
    } else {
      status = vs;
    }
  }
  return {
    ok: true,
    account_id: accountId,
    configured,
    environment: envPresence,
    campaign_configured: Boolean(config.campaign_id),
    creator_url: config.creator_url,
    connected: link.connection_status !== "disconnected",
    status,
    patreon_user_id: link.patreon_user_id,
    linked_at: link.linked_at,
    last_verified_at: link.last_verified_at,
    verification_status: link.last_verification_status,
    membership: membershipRow ? {
      patron_status: membershipRow.patron_status,
      last_charge_status: membershipRow.last_charge_status,
      last_charge_date: membershipRow.last_charge_date,
      next_charge_date: membershipRow.next_charge_date,
      will_pay_amount_cents: membershipRow.will_pay_amount_cents,
      currently_entitled_amount_cents: membershipRow.currently_entitled_amount_cents,
      entitled_tier_ids: membershipRow.entitled_tier_ids ?? [],
      mapped_plan_id: membershipRow.mapped_plan_id,
      verification_status: membershipRow.verification_status,
      verification_error: membershipRow.verification_error,
      verified_at: membershipRow.verified_at,
    } : null,
  };
}

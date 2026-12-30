import { errorResponse, preflight } from "../_shared/paidkit.ts";
import { broadcastEntitlementChange, rateLimit, serviceClient, clientIp } from "../_shared/server.ts";
import {
  exchangeAuthorizationCode, fetchPatreonIdentity, getPatreonConfig, getPatreonLinkByAccount,
  getPatreonLinkByPatreonUser, reconcilePatreonLink, requirePatreonEnv, storeTokenBlob,
  type PatreonLinkRow,
} from "../_shared/patreon.ts";
import { sha256Hex } from "../_shared/patreon_pure.ts";

const COMPLETE_URL = "listenify://patreon/complete";

function complete(status: string, reason?: string): Response {
  const url = new URL(COMPLETE_URL);
  url.searchParams.set("status", status);
  if (reason) url.searchParams.set("reason", reason);
  return new Response(null, {
    status: 302,
    headers: { Location: url.toString(), "Cache-Control": "no-store" },
  });
}

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "GET") return errorResponse("METHOD_NOT_ALLOWED", "Use GET for the Patreon callback.", 405);
  try {
    const client = serviceClient();
    const ip = clientIp(req);
    const ok = await rateLimit(client, "patreon:callback:ip", ip, 60, 60);
    if (!ok) return complete("error", "rate_limited");

    const url = new URL(req.url);
    const state = url.searchParams.get("state") ?? "";
    const code = url.searchParams.get("code") ?? "";
    const oauthError = url.searchParams.get("error") ?? "";

    if (oauthError) {
      return complete("cancelled", oauthError === "access_denied" ? "cancelled" : "authorization_failed");
    }
    if (!state) return complete("error", "missing_state");

    const stateHash = await sha256Hex(state);
    const nowIso = new Date().toISOString();
    // Single-use, expiring state bound to the Listenify account that started linking.
    const { data: consumed } = await client.schema("pk_private").from("pk_patreon_oauth_states")
      .update({ used_at: nowIso })
      .eq("state_hash", stateHash)
      .is("used_at", null)
      .gt("expires_at", nowIso)
      .select("account_id")
      .maybeSingle();
    if (!consumed?.account_id) {
      const { data: existing } = await client.schema("pk_private").from("pk_patreon_oauth_states")
        .select("state_hash").eq("state_hash", stateHash).maybeSingle();
      return complete("error", existing ? "state_expired" : "invalid_state");
    }
    const accountId = String(consumed.account_id);

    if (!code) return complete("error", "missing_code");

    let env;
    try {
      env = requirePatreonEnv();
    } catch {
      return complete("error", "server_not_configured");
    }
    const config = await getPatreonConfig(client);
    if (!config.campaign_id) return complete("error", "server_not_configured");

    let tokenBlob;
    try {
      tokenBlob = await exchangeAuthorizationCode(env, code);
    } catch {
      return complete("error", "exchange_failed");
    }
    if (tokenBlob.scopes && tokenBlob.scopes.length > 0) {
      if (!tokenBlob.scopes.includes("identity") || !tokenBlob.scopes.includes("identity.memberships")) {
        return complete("error", "insufficient_scope");
      }
    }

    let identity;
    try {
      identity = await fetchPatreonIdentity(tokenBlob.access_token, config.campaign_id);
    } catch {
      return complete("error", "identity_failed");
    }

    // One-to-one linking. Never move a link to another account automatically.
    const accountLink = await getPatreonLinkByAccount(client, accountId);
    if (accountLink && accountLink.patreon_user_id !== identity.userId) {
      return complete("error", "account_already_linked");
    }
    const patreonLink = await getPatreonLinkByPatreonUser(client, identity.userId);
    if (patreonLink && patreonLink.account_id !== accountId) {
      return complete("error", "patreon_already_linked");
    }

    const now = new Date().toISOString();
    let link: PatreonLinkRow;
    if (accountLink) {
      const { data, error } = await client.schema("pk_private").from("pk_patreon_links").update({
        campaign_id: config.campaign_id,
        scopes: ["identity", "identity.memberships"],
        connection_status: "connected",
        last_verification_error: null,
        updated_at: now,
      }).eq("id", accountLink.id).select(
        "id, account_id, patreon_user_id, campaign_id, connection_status, linked_at, last_verified_at, last_verification_status, last_verification_error",
      ).single();
      if (error || !data) return complete("error", "link_failed");
      link = data as PatreonLinkRow;
    } else {
      const { data, error } = await client.schema("pk_private").from("pk_patreon_links").insert({
        account_id: accountId,
        patreon_user_id: identity.userId,
        campaign_id: config.campaign_id,
        scopes: ["identity", "identity.memberships"],
        connection_status: "connected",
        linked_at: now,
        updated_at: now,
      }).select(
        "id, account_id, patreon_user_id, campaign_id, connection_status, linked_at, last_verified_at, last_verification_status, last_verification_error",
      ).single();
      if (error || !data) return complete("error", "link_failed");
      link = data as PatreonLinkRow;
    }

    try {
      await storeTokenBlob(client, env, link.id, tokenBlob);
    } catch {
      return complete("error", "token_storage_failed");
    }

    const reconcile = await reconcilePatreonLink(client, link, { forceRefresh: false });
    if (reconcile.entitlement_action) await broadcastEntitlementChange(accountId);

    if (reconcile.status === "reauthorization_required") return complete("error", "reauthorization_required");
    if (reconcile.transient) return complete("connected_pending", "verification_pending");
    if (reconcile.status === "error") return complete("error", "verification_failed");
    return complete("connected");
  } catch {
    return complete("error", "unexpected_error");
  }
});

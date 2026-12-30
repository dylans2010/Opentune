import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import {
  serviceClient, verifyAuth0User, rateLimit, broadcastEntitlementChange, readJson, clientIp, methodNotAllowed,
} from "../_shared/server.ts";
import {
  buildAuthorizeURL, buildPatreonStatus, getPatreonConfig, getPatreonLinkByAccount, reconcilePatreonLink, requirePatreonEnv,
} from "../_shared/patreon.ts";
import { generateOpaqueState, sha256Hex } from "../_shared/patreon_pure.ts";

const STATE_TTL_MS = 10 * 60 * 1000;

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const user = await verifyAuth0User(req);
    if (user instanceof Response) return user;

    const client = serviceClient();
    const body = await readJson(req);
    const action = typeof body.action === "string" ? body.action : "connect";
    const ip = clientIp(req);

    if (action === "status") {
      const ok = await rateLimit(client, "patreon:status:account", user.accountId, 60, 60) &&
        await rateLimit(client, "patreon:status:ip", ip, 120, 60);
      if (!ok) return errorResponse("RATE_LIMITED", "Too many requests. Try again shortly.", 429);
      return json(await buildPatreonStatus(client, user.accountId));
    }

    if (action === "connect") {
      const ok = await rateLimit(client, "patreon:connect:account", user.accountId, 10, 900) &&
        await rateLimit(client, "patreon:connect:ip", ip, 40, 900);
      if (!ok) return errorResponse("RATE_LIMITED", "Too many attempts. Wait a few minutes and try again.", 429);
      let env;
      try {
        env = requirePatreonEnv();
      } catch {
        return errorResponse("PATREON_NOT_CONFIGURED", "Patreon linking is not available yet.", 503);
      }
      const config = await getPatreonConfig(client);
      if (!config.campaign_id) {
        return errorResponse("PATREON_NOT_CONFIGURED", "Patreon linking is not configured yet.", 503);
      }
      const existing = await getPatreonLinkByAccount(client, user.accountId);
      if (existing && existing.connection_status === "connected") {
        return errorResponse("PATREON_ALREADY_LINKED", "Your account is already linked to Patreon. Disconnect Patreon first to link a different account.", 409);
      }
      const state = generateOpaqueState(32);
      const stateHash = await sha256Hex(state);
      const now = new Date();
      const expiresAt = new Date(now.getTime() + STATE_TTL_MS).toISOString();
      // Best-effort cleanup of old state rows.
      await client.schema("pk_private").from("pk_patreon_oauth_states")
        .delete().lt("expires_at", new Date(now.getTime() - 86400_000).toISOString());
      const { error } = await client.schema("pk_private").from("pk_patreon_oauth_states").insert({
        state_hash: stateHash,
        account_id: user.accountId,
        expires_at: expiresAt,
      });
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not start Patreon linking. Try again.", 503);
      return json({
        ok: true,
        authorize_url: buildAuthorizeURL(env, state),
        expires_at: expiresAt,
        callback_scheme: "listenify",
      });
    }

    if (action === "refresh") {
      const ok = await rateLimit(client, "patreon:refresh:account", user.accountId, 12, 300) &&
        await rateLimit(client, "patreon:refresh:ip", ip, 60, 300);
      if (!ok) return errorResponse("RATE_LIMITED", "Too many refresh attempts. Wait a few minutes and try again.", 429);
      const link = await getPatreonLinkByAccount(client, user.accountId);
      if (!link) return errorResponse("NOT_LINKED", "No Patreon account is linked.", 404);
      const reconcile = await reconcilePatreonLink(client, link, { forceRefresh: false });
      if (reconcile.entitlement_action) await broadcastEntitlementChange(user.accountId);
      const state = await buildPatreonStatus(client, user.accountId);
      return json({
        ...state,
        ok: true,
        reconcile: {
          status: reconcile.status,
          entitlement_action: reconcile.entitlement_action,
          transient: reconcile.transient,
          error_code: reconcile.error_code,
        },
      });
    }

    if (action === "disconnect") {
      const ok = await rateLimit(client, "patreon:disconnect:account", user.accountId, 10, 900) &&
        await rateLimit(client, "patreon:disconnect:ip", ip, 40, 900);
      if (!ok) return errorResponse("RATE_LIMITED", "Too many attempts. Wait a few minutes and try again.", 429);
      const link = await getPatreonLinkByAccount(client, user.accountId);
      if (link) {
        await client.schema("pk_private").rpc("pk_revoke_patreon_entitlement", {
          p_account_id: user.accountId,
          p_reason: "patreon_disconnected",
        });
        const { error } = await client.schema("pk_private").from("pk_patreon_links").delete().eq("id", link.id);
        if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not disconnect Patreon. Try again.", 503);
        await broadcastEntitlementChange(user.accountId);
      }
      const state = await buildPatreonStatus(client, user.accountId);
      return json({ ...state, ok: true });
    }

    return errorResponse("INVALID_REQUEST", "Unknown action.", 400);
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Patreon linking is temporarily unavailable.", 503);
  }
});

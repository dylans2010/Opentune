import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, broadcastEntitlementChange, methodNotAllowed } from "../_shared/server.ts";
import { buildEntitlementState } from "../_shared/entitlements.ts";

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "admin");
    if (admin instanceof Response) return admin;
    const client = serviceClient();
    const body = await readJson(req);
    const entitlementId = typeof body.entitlementId === "string" ? body.entitlementId.trim() : "";
    const reason = typeof body.reason === "string" ? body.reason.slice(0, 500) : "revoked_by_admin";
    if (!entitlementId) return errorResponse("INVALID_REQUEST", "Missing entitlement id.", 400);

    const { data: entitlement } = await client
      .schema("pk_private")
      .from("pk_user_entitlements")
      .select("id, account_id, plan_id, revoked_at, is_lifetime, expires_at")
      .eq("id", entitlementId)
      .maybeSingle();
    if (!entitlement) return errorResponse("NOT_FOUND", "Membership not found.", 404);
    if (entitlement.revoked_at) {
      return json({ ok: true, entitlement_id: entitlementId, already: true });
    }

    const now = new Date().toISOString();
    const { error } = await client
      .schema("pk_private")
      .from("pk_user_entitlements")
      .update({ revoked_at: now, revoked_by: admin.userId, revocation_reason: reason })
      .eq("id", entitlementId);
    if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not revoke the membership.", 503);

    await client.schema("pk_private").from("pk_entitlement_events").insert({
      account_id: entitlement.account_id,
      entitlement_id: entitlement.id,
      event_type: "revoked",
      payload: { reason, plan_id: entitlement.plan_id },
      actor: admin.email ?? admin.userId,
    });
    await audit(client, admin, "entitlement.revoked", "entitlement", entitlementId, {
      account_id: entitlement.account_id,
      plan_id: entitlement.plan_id,
      reason,
    });
    await broadcastEntitlementChange(entitlement.account_id as string);
    const state = await buildEntitlementState(entitlement.account_id as string, client);
    return json({ ok: true, entitlement_id: entitlementId, state });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not revoke the membership.", 503);
  }
});

import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, methodNotAllowed } from "../_shared/server.ts";

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "admin");
    if (admin instanceof Response) return admin;
    const client = serviceClient();
    const body = await readJson(req);
    const keyId = typeof body.keyId === "string" ? body.keyId.trim() : "";
    const reason = typeof body.reason === "string" ? body.reason.slice(0, 500) : "revoked_by_admin";
    if (!keyId) return errorResponse("INVALID_REQUEST", "Missing key id.", 400);

    const { data: key } = await client
      .schema("pk_private")
      .from("pk_license_keys")
      .select("id, status, masked_key, plan_id, redemption_count")
      .eq("id", keyId)
      .maybeSingle();
    if (!key) return errorResponse("NOT_FOUND", "Activation key not found.", 404);
    if (key.status === "revoked") return json({ ok: true, key_id: keyId, status: "revoked", already: true });

    const { error } = await client
      .schema("pk_private")
      .from("pk_license_keys")
      .update({ status: "revoked", revoked_at: new Date().toISOString(), revoked_by: admin.userId, revocation_reason: reason })
      .eq("id", keyId);
    if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not revoke the key.", 503);

    await audit(client, admin, "key.revoked", "license_key", keyId, {
      masked_key: key.masked_key,
      plan_id: key.plan_id,
      redemption_count: key.redemption_count,
      reason,
      note: "Already granted entitlements were not revoked.",
    });
    return json({ ok: true, key_id: keyId, status: "revoked" });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not revoke the key.", 503);
  }
});

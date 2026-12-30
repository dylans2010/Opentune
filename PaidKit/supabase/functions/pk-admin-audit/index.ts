import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, readJson, methodNotAllowed } from "../_shared/server.ts";

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "viewer");
    if (admin instanceof Response) return admin;
    const client = serviceClient();
    const body = await readJson(req);
    const limit = Math.min(200, Math.max(1, Number(body.limit ?? 50)));
    const offset = Math.max(0, Number(body.offset ?? 0));

    if (body.kind === "events") {
      const accountId = typeof body.accountId === "string" ? body.accountId.trim() : "";
      let query = client.schema("pk_private").from("pk_entitlement_events")
        .select("id, account_id, entitlement_id, event_type, payload, actor, created_at", { count: "exact" });
      if (accountId) query = query.eq("account_id", accountId);
      const { data, count, error } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load membership events.", 503);
      return json({ ok: true, events: data ?? [], total: count ?? 0 });
    }

    const { data, count, error } = await client.schema("pk_private").from("pk_admin_audit_logs")
      .select("id, admin_user_id, admin_email, action, target_type, target_id, details, created_at", { count: "exact" })
      .order("created_at", { ascending: false }).range(offset, offset + limit - 1);
    if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load audit logs.", 503);
    return json({ ok: true, logs: data ?? [], total: count ?? 0, actor_role: admin.role });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not load audit logs.", 503);
  }
});

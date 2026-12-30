import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, methodNotAllowed } from "../_shared/server.ts";

const ID = /^[a-z0-9_\-]{2,64}$/;

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "admin");
    if (admin instanceof Response) return admin;
    const client = serviceClient();
    const body = await readJson(req);
    const action = typeof body.action === "string" ? body.action : "list";

    if (action === "list") {
      const { data, error } = await client.from("pk_features").select("*").order("id");
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load features.", 503);
      return json({ ok: true, features: data ?? [] });
    }

    if (action === "create" || action === "update") {
      const input = (body.feature ?? {}) as Record<string, unknown>;
      const id = String(input.id ?? "").trim();
      if (!ID.test(id)) return errorResponse("INVALID_REQUEST", "Feature id must be 2–64 lowercase letters, digits, - or _.", 400);
      const row = {
        id,
        name: String(input.name ?? id).trim().slice(0, 120) || id,
        description: String(input.description ?? "").slice(0, 2000),
        icon: String(input.icon ?? "sparkles").slice(0, 80),
        category: String(input.category ?? "general").slice(0, 60),
        is_enabled: input.isEnabled ?? input.is_enabled ?? true ? true : false,
        updated_at: new Date().toISOString(),
      };
      if (action === "create") {
        const { error } = await client.from("pk_features").insert(row);
        if (error) return errorResponse("INVALID_REQUEST", error.message.includes("duplicate") ? "This feature id already exists." : "Could not create the feature.", 400);
      } else {
        const { data: updated, error } = await client.from("pk_features").update(row).eq("id", id).select("id");
        if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not update the feature.", 503);
        if (!updated || updated.length === 0) return errorResponse("NOT_FOUND", "Feature not found.", 404);
      }
      await audit(client, admin, action === "create" ? "feature.created" : "feature.updated", "feature", id, row);
      return json({ ok: true, feature: row });
    }

    if (action === "attach" || action === "detach") {
      const planId = String(body.planId ?? "").trim();
      const featureId = String(body.featureId ?? "").trim();
      if (!planId || !featureId) return errorResponse("INVALID_REQUEST", "Missing plan or feature id.", 400);
      if (action === "attach") {
        const { error } = await client.from("pk_plan_features").upsert({
          plan_id: planId, feature_id: featureId,
          config: (body.config && typeof body.config === "object" ? body.config : {}) as Record<string, unknown>,
        });
        if (error) return errorResponse("INVALID_REQUEST", "Could not attach the feature.", 400);
      } else {
        const { error } = await client.from("pk_plan_features").delete().eq("plan_id", planId).eq("feature_id", featureId);
        if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not detach the feature.", 503);
      }
      await audit(client, admin, `plan_feature.${action}`, "plan", planId, { feature_id: featureId });
      return json({ ok: true, plan_id: planId, feature_id: featureId });
    }

    return errorResponse("INVALID_REQUEST", "Unknown action.", 400);
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not manage features.", 503);
  }
});

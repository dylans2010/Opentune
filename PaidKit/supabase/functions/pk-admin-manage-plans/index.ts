import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, methodNotAllowed } from "../_shared/server.ts";
import { planFeatures } from "../_shared/entitlements.ts";

const HEX = /^#[0-9A-Fa-f]{6}$/;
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
      const { data, error } = await client.from("pk_plans").select("*").order("display_priority", { ascending: true });
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load plans.", 503);
      const plans = [];
      for (const p of data ?? []) plans.push({ ...p, features: await planFeatures(client, p.id as string) });
      return json({ ok: true, plans });
    }

    if (action === "create" || action === "update") {
      const input = (body.plan ?? {}) as Record<string, unknown>;
      const id = String(input.id ?? "").trim();
      if (!ID.test(id)) return errorResponse("INVALID_REQUEST", "Plan id must be 2–64 lowercase letters, digits, - or _.", 400);
      const name = String(input.name ?? "").trim();
      if (!name) return errorResponse("INVALID_REQUEST", "Plan name is required.", 400);
      const accent = String(input.accentColor ?? input.accent_color ?? "#8B5CF6");
      const secondary = String(input.secondaryColor ?? input.secondary_color ?? "#1C1C1E");
      if (!HEX.test(accent) || !HEX.test(secondary)) return errorResponse("INVALID_REQUEST", "Colors must be hex values such as #8B5CF6.", 400);
      const durationDays = input.durationDays ?? input.duration_days;
      const parsedDuration = durationDays === null || durationDays === undefined || durationDays === "" ? null : Number(durationDays);
      if (parsedDuration !== null && (!Number.isInteger(parsedDuration) || parsedDuration < 1 || parsedDuration > 36500)) {
        return errorResponse("INVALID_REQUEST", "Duration must be a positive number of days or empty.", 400);
      }
      const row = {
        id,
        name: name.slice(0, 120),
        short_description: String(input.shortDescription ?? input.short_description ?? "").slice(0, 200),
        description: String(input.description ?? "").slice(0, 4000),
        icon: String(input.icon ?? "star.fill").slice(0, 80),
        accent_color: accent,
        secondary_color: secondary,
        is_enabled: input.isEnabled ?? input.is_enabled ?? true ? true : false,
        is_public: input.isPublic ?? input.is_public ?? true ? true : false,
        display_priority: Number.isFinite(Number(input.displayPriority ?? input.display_priority)) ? Math.trunc(Number(input.displayPriority ?? input.display_priority)) : 100,
        duration_days: parsedDuration,
        is_lifetime: Boolean(input.isLifetime ?? input.is_lifetime ?? false),
        is_free: Boolean(input.isFree ?? input.is_free ?? id === "free"),
        metadata: (input.metadata && typeof input.metadata === "object" ? input.metadata : {}) as Record<string, unknown>,
        updated_at: new Date().toISOString(),
      };
      if (id === "free") { row.is_free = true; row.is_lifetime = true; row.duration_days = null; }
      if (action === "create") {
        if (row.is_lifetime) row.duration_days = null;
        const { error } = await client.from("pk_plans").insert(row);
        if (error) return errorResponse("INVALID_REQUEST", error.message.includes("duplicate") ? "A plan with this id already exists." : "Could not create the plan.", 400);
      } else {
        if (row.is_lifetime) row.duration_days = null;
        const { data: updated, error } = await client.from("pk_plans").update(row).eq("id", id).select("id");
        if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not update the plan.", 503);
        if (!updated || updated.length === 0) return errorResponse("NOT_FOUND", "Plan not found.", 404);
      }
      if (Array.isArray(input.featureIds)) {
        const featureIds = [...new Set(input.featureIds.map((x) => String(x)))];
        await client.from("pk_plan_features").delete().eq("plan_id", id);
        if (featureIds.length > 0) {
          await client.from("pk_plan_features").insert(featureIds.map((feature_id) => ({ plan_id: id, feature_id })));
        }
      }
      await audit(client, admin, action === "create" ? "plan.created" : "plan.updated", "plan", id, {
        name: row.name, is_enabled: row.is_enabled, is_public: row.is_public, duration_days: row.duration_days,
      });
      return json({ ok: true, plan: { ...row, features: await planFeatures(client, id) } });
    }

    if (action === "archive" || action === "disable" || action === "enable") {
      const id = String(body.planId ?? body.id ?? "").trim();
      if (!id) return errorResponse("INVALID_REQUEST", "Missing plan id.", 400);
      if (id === "free") return errorResponse("INVALID_REQUEST", "The free plan cannot be disabled or archived.", 400);
      const update = action === "enable"
        ? { is_enabled: true, updated_at: new Date().toISOString() }
        : action === "disable"
          ? { is_enabled: false, updated_at: new Date().toISOString() }
          : { is_enabled: false, is_public: false, updated_at: new Date().toISOString() };
      const { data: updated, error } = await client.from("pk_plans").update(update).eq("id", id).select("id");
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not update the plan.", 503);
      if (!updated || updated.length === 0) return errorResponse("NOT_FOUND", "Plan not found.", 404);
      await audit(client, admin, `plan.${action}`, "plan", id, { note: "Existing memberships were not revoked." });
      return json({ ok: true, plan_id: id, action });
    }

    return errorResponse("INVALID_REQUEST", "Unknown action.", 400);
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not manage plans.", 503);
  }
});

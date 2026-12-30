import { preflight, json, errorResponse, validateKeyFormat } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, methodNotAllowed } from "../_shared/server.ts";

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "viewer");
    if (admin instanceof Response) return admin;
    const client = serviceClient();
    const body = await readJson(req);
    const action = typeof body.action === "string" ? body.action : "dashboard";

    if (action === "dashboard") {
      const { data: keys } = await client.schema("pk_private").from("pk_license_keys")
        .select("status, plan_id, redemption_count, max_redemptions, redeem_by").limit(100000);
      const now = Date.now();
      let total = 0, available = 0, redeemed = 0, revoked = 0, expired = 0, disabled = 0;
      const distribution: Record<string, number> = {};
      for (const k of keys ?? []) {
        total += 1;
        let status = k.status as string;
        if (status === "available" && k.redeem_by && Date.parse(k.redeem_by as string) < now) status = "expired";
        if (status === "available") available += 1;
        else if (status === "redeemed") redeemed += 1;
        else if (status === "revoked") revoked += 1;
        else if (status === "expired") expired += 1;
        else if (status === "disabled") disabled += 1;
      }
      const { data: entitlements } = await client.schema("pk_private").from("pk_user_entitlements")
        .select("plan_id, is_lifetime, expires_at, revoked_at").limit(100000);
      const active = (entitlements ?? []).filter((e) =>
        !e.revoked_at && (e.is_lifetime || (typeof e.expires_at === "string" && Date.parse(e.expires_at) > now))
      );
      for (const e of active) distribution[e.plan_id as string] = (distribution[e.plan_id as string] ?? 0) + 1;
      const { data: recentRedemptions } = await client.schema("pk_private").from("pk_redemptions")
        .select("id, plan_id, masked_key, redeemed_at, account_id").order("redeemed_at", { ascending: false }).limit(10);
      const { data: recentAudit } = await client.schema("pk_private").from("pk_admin_audit_logs")
        .select("id, action, target_type, target_id, admin_email, details, created_at").order("created_at", { ascending: false }).limit(10);
      return json({
        ok: true,
        stats: {
          total, available, redeemed, revoked, expired, disabled,
          active_memberships: active.length,
          distribution,
        },
        recent_redemptions: recentRedemptions ?? [],
        recent_activity: recentAudit ?? [],
      });
    }

    if (action === "list") {
      const limit = Math.min(200, Math.max(1, Number(body.limit ?? 50)));
      const offset = Math.max(0, Number(body.offset ?? 0));
      let query = client.schema("pk_private").from("pk_license_keys")
        .select("id, masked_key, plan_id, batch_id, created_at, redeem_by, duration_days, is_lifetime, max_redemptions, redemption_count, allow_repeat_account, status, assigned_account, notes, creation_source, revoked_at, revocation_reason, disabled_at", { count: "exact" });
      if (typeof body.status === "string" && body.status) query = query.eq("status", body.status);
      if (typeof body.planId === "string" && body.planId) query = query.eq("plan_id", body.planId);
      if (typeof body.batchId === "string" && body.batchId) query = query.eq("batch_id", body.batchId);
      if (typeof body.assignedAccount === "string" && body.assignedAccount) query = query.eq("assigned_account", body.assignedAccount);
      if (typeof body.search === "string" && body.search.trim()) {
        query = query.ilike("masked_key", `%${body.search.trim().replace(/[%_]/g, "")}%`);
      }
      const { data, count, error } = await query.order("created_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load license records.", 503);
      return json({ ok: true, keys: data ?? [], total: count ?? 0 });
    }

    if (action === "key_detail") {
      const keyId = String(body.keyId ?? "").trim();
      if (!keyId) return errorResponse("INVALID_REQUEST", "Missing key id.", 400);
      const { data: key } = await client.schema("pk_private").from("pk_license_keys")
        .select("id, masked_key, plan_id, batch_id, created_at, redeem_by, duration_days, is_lifetime, max_redemptions, redemption_count, allow_repeat_account, status, assigned_account, notes, creation_source, revoked_at, revocation_reason, disabled_at, metadata")
        .eq("id", keyId).maybeSingle();
      if (!key) return errorResponse("NOT_FOUND", "Activation key not found.", 404);
      const { data: redemptions } = await client.schema("pk_private").from("pk_redemptions")
        .select("id, account_id, plan_id, entitlement_id, masked_key, redeemed_at").eq("license_key_id", keyId)
        .order("redeemed_at", { ascending: false });
      return json({ ok: true, key, redemptions: redemptions ?? [] });
    }

    if (action === "disable" || action === "enable") {
      if (admin.role === "viewer") return errorResponse("ADMIN_FORBIDDEN", "Your role cannot modify keys.", 403);
      const keyId = String(body.keyId ?? "").trim();
      if (!keyId) return errorResponse("INVALID_REQUEST", "Missing key id.", 400);
      const now = new Date().toISOString();
      const update = action === "disable"
        ? { status: "disabled", disabled_at: now }
        : { status: "available", disabled_at: null };
      const { data: key } = await client.schema("pk_private").from("pk_license_keys")
        .select("status, redemption_count, max_redemptions, redeem_by").eq("id", keyId).maybeSingle();
      if (!key) return errorResponse("NOT_FOUND", "Activation key not found.", 404);
      if (key.status === "revoked") return errorResponse("INVALID_REQUEST", "A revoked key cannot be changed.", 400);
      if (action === "enable" && key.redemption_count >= key.max_redemptions) {
        return errorResponse("INVALID_REQUEST", "A fully redeemed key cannot be re-enabled.", 400);
      }
      const { error } = await client.schema("pk_private").from("pk_license_keys").update(update).eq("id", keyId);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not update the key.", 503);
      await audit(client, admin, `key.${action}d`, "license_key", keyId, {});
      return json({ ok: true, key_id: keyId, status: update.status });
    }

    if (action === "update_notes") {
      if (admin.role === "viewer") return errorResponse("ADMIN_FORBIDDEN", "Your role cannot modify keys.", 403);
      const keyId = String(body.keyId ?? "").trim();
      if (!keyId) return errorResponse("INVALID_REQUEST", "Missing key id.", 400);
      const notes = typeof body.notes === "string" ? body.notes.slice(0, 2000) : null;
      const { error } = await client.schema("pk_private").from("pk_license_keys").update({ notes }).eq("id", keyId);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not update notes.", 503);
      await audit(client, admin, "key.notes_updated", "license_key", keyId, {});
      return json({ ok: true });
    }

    if (action === "batches") {
      const { data, error } = await client.schema("pk_private").from("pk_license_batches")
        .select("id, name, plan_id, prefix, segment_length, segment_count, charset, quantity, created_at").order("created_at", { ascending: false }).limit(100);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load batches.", 503);
      return json({ ok: true, batches: data ?? [] });
    }

    if (action === "account_lookup") {
      const accountId = String(body.accountId ?? "").trim();
      if (!accountId) return errorResponse("INVALID_REQUEST", "Enter an account identifier.", 400);
      const { data: entitlements } = await client.schema("pk_private").from("pk_user_entitlements")
        .select("*").eq("account_id", accountId).order("activated_at", { ascending: false });
      const { data: events } = await client.schema("pk_private").from("pk_entitlement_events")
        .select("id, entitlement_id, event_type, payload, actor, created_at").eq("account_id", accountId)
        .order("created_at", { ascending: false }).limit(100);
      const { data: redemptions } = await client.schema("pk_private").from("pk_redemptions")
        .select("id, plan_id, masked_key, redeemed_at, entitlement_id").eq("account_id", accountId)
        .order("redeemed_at", { ascending: false }).limit(100);
      return json({ ok: true, account_id: accountId, entitlements: entitlements ?? [], events: events ?? [], redemptions: redemptions ?? [] });
    }

    if (action === "grant_entitlement") {
      if (admin.role !== "admin" && admin.role !== "owner") {
        return errorResponse("ADMIN_FORBIDDEN", "Only administrators can grant memberships.", 403);
      }
      const accountId = String(body.accountId ?? "").trim();
      const planId = String(body.planId ?? "").trim();
      const days = body.durationDays === null || body.durationDays === undefined || body.durationDays === "" ? null : Number(body.durationDays);
      const lifetime = body.lifetime === true;
      const reason = typeof body.reason === "string" ? body.reason.slice(0, 500) : "complimentary_grant";
      if (!accountId) return errorResponse("INVALID_REQUEST", "Enter an account identifier.", 400);
      if (!planId) return errorResponse("INVALID_REQUEST", "Choose a plan.", 400);
      if (!lifetime && (!Number.isInteger(days) || days < 1 || days > 36500)) {
        return errorResponse("INVALID_REQUEST", "Duration must be 1–36500 days or lifetime.", 400);
      }
      const { data: plan } = await client.from("pk_plans").select("id, is_enabled").eq("id", planId).maybeSingle();
      if (!plan) return errorResponse("INVALID_REQUEST", "Unknown plan.", 400);
      const now = new Date();
      const expiresAt = lifetime ? null : new Date(now.getTime() + (days as number) * 86400_000).toISOString();
      const { data: entitlement, error } = await client.schema("pk_private").from("pk_user_entitlements").insert({
        account_id: accountId, plan_id: planId, source: "admin_grant", activated_at: now.toISOString(),
        expires_at: expiresAt, is_lifetime: lifetime, created_by: admin.userId,
        metadata: { reason },
      }).select("*").single();
      if (error || !entitlement) return errorResponse("BACKEND_UNAVAILABLE", "Could not grant the membership.", 503);
      await client.schema("pk_private").from("pk_entitlement_events").insert({
        account_id: accountId, entitlement_id: entitlement.id, event_type: "activated",
        payload: { plan_id: planId, source: "admin_grant", reason }, actor: admin.email ?? admin.userId,
      });
      await audit(client, admin, "entitlement.granted", "entitlement", entitlement.id, {
        account_id: accountId, plan_id: planId, lifetime, expires_at: expiresAt, reason,
      });
      return json({ ok: true, entitlement });
    }

    if (action === "correct_entitlement") {
      if (admin.role !== "admin" && admin.role !== "owner") {
        return errorResponse("ADMIN_FORBIDDEN", "Only administrators can correct memberships.", 403);
      }
      const entitlementId = String(body.entitlementId ?? "").trim();
      if (!entitlementId) return errorResponse("INVALID_REQUEST", "Missing entitlement id.", 400);
      const update: Record<string, unknown> = {};
      if (typeof body.planId === "string" && body.planId) update.plan_id = body.planId;
      if (body.lifetime === true) { update.is_lifetime = true; update.expires_at = null; }
      else if (body.expiresAt === null) { update.is_lifetime = false; update.expires_at = null; }
      else if (typeof body.expiresAt === "string" && body.expiresAt) {
        if (Number.isNaN(Date.parse(body.expiresAt))) return errorResponse("INVALID_REQUEST", "Invalid expiration date.", 400);
        update.is_lifetime = false;
        update.expires_at = new Date(body.expiresAt).toISOString();
      }
      if (Object.keys(update).length === 0) return errorResponse("INVALID_REQUEST", "Nothing to update.", 400);
      const { error } = await client.schema("pk_private").from("pk_user_entitlements").update(update).eq("id", entitlementId);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not correct the membership.", 503);
      await audit(client, admin, "entitlement.corrected", "entitlement", entitlementId, update);
      return json({ ok: true });
    }

    return errorResponse("INVALID_REQUEST", "Unknown action.", 400);
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not load license data.", 503);
  }
});

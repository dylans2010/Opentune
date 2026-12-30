import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, methodNotAllowed, broadcastEntitlementChange } from "../_shared/server.ts";
import { getPatreonConfig, getPatreonLinkByAccount, reconcilePatreonLink } from "../_shared/patreon.ts";
import {
  evaluatePatreonMembership, patreonEnvPresence, resolveMappedPlan, validatePatreonConfig,
  type PatreonTierMapping,
} from "../_shared/patreon_pure.ts";

function parseMappings(input: unknown): PatreonTierMapping[] {
  if (!Array.isArray(input)) return [];
  const out: PatreonTierMapping[] = [];
  for (const raw of input) {
    if (!raw || typeof raw !== "object") continue;
    const row = raw as Record<string, unknown>;
    out.push({
      tier_id: String(row.tier_id ?? row.tierId ?? "").trim(),
      plan_id: String(row.plan_id ?? row.planId ?? "").trim(),
      precedence: Number(row.precedence ?? 100),
      is_enabled: row.is_enabled === undefined && row.isEnabled === undefined
        ? true
        : Boolean(row.is_enabled ?? row.isEnabled),
    });
  }
  return out;
}

function parseConfig(input: unknown) {
  const raw = (input && typeof input === "object" ? input : {}) as Record<string, unknown>;
  return {
    campaign_id: String(raw.campaign_id ?? raw.campaignId ?? "").trim(),
    creator_url: String(raw.creator_url ?? raw.creatorUrl ?? "").trim(),
  };
}

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "viewer");
    if (admin instanceof Response) return admin;
    const client = serviceClient();
    const body = await readJson(req);
    const action = typeof body.action === "string" ? body.action : "overview";

    if (action === "overview") {
      const config = await getPatreonConfig(client);
      const env = patreonEnvPresence();
      const { data: mappingRows } = await client.schema("pk_private").from("pk_patreon_tier_mappings")
        .select("id, campaign_id, tier_id, plan_id, precedence, is_enabled, updated_at")
        .order("precedence", { ascending: true });
      const mappings = (mappingRows ?? []) as Array<Record<string, unknown>>;
      const { data: planRows } = await client.from("pk_plans").select("id, name, is_enabled, display_priority")
        .order("display_priority", { ascending: true });
      const { data: linkRows } = await client.schema("pk_private").from("pk_patreon_links")
        .select("id, campaign_id, connection_status, last_verified_at");
      const { data: membershipRows } = await client.schema("pk_private").from("pk_patreon_memberships")
        .select("link_id, account_id, campaign_id, patron_status, verification_status, mapped_plan_id, verified_at");
      const { data: webhookRows } = await client.schema("pk_private").from("pk_patreon_webhook_events")
        .select("processing_status, attempts, last_error_code, received_at, processed_at")
        .order("received_at", { ascending: false }).limit(5000);

      const links = (linkRows ?? []) as Array<Record<string, unknown>>;
      const memberships = (membershipRows ?? []) as Array<Record<string, unknown>>;
      const webhooks = (webhookRows ?? []) as Array<Record<string, unknown>>;
      const linksByStatus: Record<string, number> = {};
      for (const row of links) {
        const key = String(row.connection_status ?? "unknown");
        linksByStatus[key] = (linksByStatus[key] ?? 0) + 1;
      }
      const membershipsByStatus: Record<string, number> = {};
      for (const row of memberships) {
        const key = String(row.verification_status ?? "unknown");
        membershipsByStatus[key] = (membershipsByStatus[key] ?? 0) + 1;
      }
      const webhooksByStatus: Record<string, number> = {};
      for (const row of webhooks) {
        const key = String(row.processing_status ?? "unknown");
        webhooksByStatus[key] = (webhooksByStatus[key] ?? 0) + 1;
      }
      const last24h = Date.now() - 86400_000;
      const webhooks24h = webhooks.filter((w) => w.received_at && Date.parse(String(w.received_at)) >= last24h);
      const lastVerified = memberships
        .map((m) => (m.verified_at ? String(m.verified_at) : ""))
        .filter(Boolean)
        .sort()
        .pop() ?? null;
      const otherCampaignLinks = config.campaign_id
        ? links.filter((l) => l.campaign_id !== config.campaign_id).length
        : 0;
      const enabledMappingCount = mappings.filter((m) => m.is_enabled !== false).length;
      const { data: recentEvents } = await client.schema("pk_private").from("pk_patreon_webhook_events")
        .select("id, event_type, campaign_id, patreon_user_id, processing_status, attempts, last_error_code, received_at, processed_at")
        .order("received_at", { ascending: false }).limit(20);

      return json({
        ok: true,
        config,
        environment: env,
        configuration_ready: Object.values(env).every(Boolean) && Boolean(config.campaign_id) && enabledMappingCount > 0,
        tier_mappings: mappings,
        plans: planRows ?? [],
        health: {
          links: { total: links.length, by_status: linksByStatus, other_campaign: otherCampaignLinks },
          memberships: {
            total: memberships.length,
            by_verification_status: membershipsByStatus,
            last_verified_at: lastVerified,
          },
          webhooks: {
            total: webhooks.length,
            last_24h: webhooks24h.length,
            by_status: webhooksByStatus,
            last_received_at: webhooks[0]?.received_at ?? null,
            last_processed_at: webhooks.find((w) => w.processed_at)?.processed_at ?? null,
          },
        },
        recent_webhooks: recentEvents ?? [],
      });
    }

    if (action === "preview_impact") {
      const config = parseConfig(body.config);
      const mappings = parseMappings(body.mappings);
      const error = validatePatreonConfig(config, mappings);
      if (error) return errorResponse("INVALID_REQUEST", error, 400);
      const { data: planRows } = await client.from("pk_plans").select("id, name, is_enabled");
      const plans = new Map((planRows ?? []).map((p) => [String(p.id), p]));
      for (const mapping of mappings) {
        const plan = plans.get(mapping.plan_id);
        if (!plan) return errorResponse("INVALID_REQUEST", `Plan ${mapping.plan_id} does not exist.`, 400);
        if (plan.is_enabled === false) return errorResponse("INVALID_REQUEST", `Plan ${mapping.plan_id} is disabled.`, 400);
      }
      const { data: membershipRows } = await client.schema("pk_private").from("pk_patreon_memberships")
        .select("account_id, campaign_id, patron_status, verification_status, entitled_tier_ids, mapped_plan_id")
        .eq("campaign_id", config.campaign_id);
      const rows = (membershipRows ?? []) as Array<Record<string, unknown>>;
      const byPlan: Record<string, number> = {};
      let wouldVerify = 0, wouldChange = 0, wouldRevoke = 0, unaffected = 0;
      const changes: Array<Record<string, unknown>> = [];
      for (const row of rows) {
        if (row.verification_status !== "verified") continue;
        const tierIds = Array.isArray(row.entitled_tier_ids) ? (row.entitled_tier_ids as string[]) : [];
        const active = row.patron_status === "active_patron";
        let nextPlan: string | null = null;
        if (active) {
          nextPlan = resolveMappedPlan(
            mappings.filter((m) => m.is_enabled),
            config.campaign_id,
            tierIds,
          ).planId;
        }
        const previous = typeof row.mapped_plan_id === "string" ? row.mapped_plan_id : null;
        if (nextPlan) {
          wouldVerify += 1;
          byPlan[nextPlan] = (byPlan[nextPlan] ?? 0) + 1;
        }
        if (nextPlan !== previous) {
          if (!nextPlan) wouldRevoke += 1;
          if (previous && nextPlan) wouldChange += 1;
          if (changes.length < 50) {
            changes.push({ account_id: row.account_id, previous_plan_id: previous, next_plan_id: nextPlan });
          }
        } else {
          unaffected += 1;
        }
      }
      return json({
        ok: true,
        preview: {
          campaign_id: config.campaign_id,
          verified_members: rows.filter((r) => r.verification_status === "verified").length,
          would_verify: wouldVerify,
          would_change: wouldChange,
          would_revoke: wouldRevoke,
          unaffected,
          by_plan: byPlan,
          sample_changes: changes,
          note: "This preview uses the last verified membership snapshot. Saving does not change entitlements until each membership is reconciled.",
        },
      });
    }

    if (action === "update_config") {
      if (admin.role !== "admin" && admin.role !== "owner") {
        return errorResponse("ADMIN_FORBIDDEN", "Only administrators can change Patreon configuration.", 403);
      }
      const config = parseConfig(body.config);
      const mappings = parseMappings(body.mappings);
      const validationError = validatePatreonConfig(config, mappings);
      if (validationError) return errorResponse("INVALID_REQUEST", validationError, 400);
      const { data: planRows } = await client.from("pk_plans").select("id, name, is_enabled");
      const plans = new Map((planRows ?? []).map((p) => [String(p.id), p]));
      for (const mapping of mappings) {
        const plan = plans.get(mapping.plan_id);
        if (!plan) return errorResponse("INVALID_REQUEST", `Plan ${mapping.plan_id} does not exist.`, 400);
        if (plan.is_enabled === false) return errorResponse("INVALID_REQUEST", `Plan ${mapping.plan_id} is disabled.`, 400);
      }
      const previous = await getPatreonConfig(client);
      const { error: configError } = await client.schema("pk_private").from("pk_configuration").upsert({
        key: "patreon_config",
        value: config,
      }, { onConflict: "key" });
      if (configError) return errorResponse("BACKEND_UNAVAILABLE", "Could not save Patreon configuration.", 503);

      const { error: deleteError } = await client.schema("pk_private").from("pk_patreon_tier_mappings")
        .delete().neq("campaign_id", "__none__");
      if (deleteError) return errorResponse("BACKEND_UNAVAILABLE", "Could not save tier mappings.", 503);
      if (mappings.length > 0) {
        const now = new Date().toISOString();
        const { error: insertError } = await client.schema("pk_private").from("pk_patreon_tier_mappings").insert(
          mappings.map((m) => ({
            campaign_id: config.campaign_id,
            tier_id: m.tier_id.trim(),
            plan_id: m.plan_id,
            precedence: m.precedence,
            is_enabled: m.is_enabled,
            updated_by: admin.userId,
            updated_at: now,
          })),
        );
        if (insertError) return errorResponse("BACKEND_UNAVAILABLE", "Could not save tier mappings.", 503);
      }
      await audit(client, admin, "patreon.config_updated", "patreon_config", null, {
        campaign_id: config.campaign_id,
        creator_url: config.creator_url,
        previous_campaign_id: previous.campaign_id,
        mapping_count: mappings.length,
        mappings: mappings.map((m) => ({ tier_id: m.tier_id, plan_id: m.plan_id, precedence: m.precedence, is_enabled: m.is_enabled })),
      });
      return json({ ok: true, config, tier_mappings: mappings });
    }

    if (action === "reconcile_account") {
      if (admin.role === "viewer") {
        return errorResponse("ADMIN_FORBIDDEN", "Your role cannot reconcile memberships.", 403);
      }
      const accountId = String(body.accountId ?? "").trim();
      if (!accountId) return errorResponse("INVALID_REQUEST", "Enter an account identifier.", 400);
      const link = await getPatreonLinkByAccount(client, accountId);
      if (!link) return errorResponse("NOT_FOUND", "No Patreon link exists for this account.", 404);
      const result = await reconcilePatreonLink(client, link, { forceRefresh: false });
      if (result.entitlement_action) await broadcastEntitlementChange(accountId);
      await audit(client, admin, "patreon.account_reconciled", "account", accountId, {
        status: result.status,
        entitlement_action: result.entitlement_action,
        transient: result.transient,
        error_code: result.error_code,
      });
      return json({
        ok: true,
        account_id: accountId,
        result: {
          status: result.status,
          plan_id: result.evaluation?.planId ?? null,
          entitled_tier_ids: result.evaluation?.entitledTierIds ?? [],
          entitlement_action: result.entitlement_action,
          transient: result.transient,
          error_code: result.error_code,
        },
      });
    }

    if (action === "linked_memberships") {
      const limit = Math.min(100, Math.max(1, Number(body.limit ?? 25)));
      const offset = Math.max(0, Number(body.offset ?? 0));
      const search = typeof body.search === "string" ? body.search.trim() : "";
      let query = client.schema("pk_private").from("pk_patreon_links")
        .select("id, account_id, patreon_user_id, campaign_id, connection_status, linked_at, last_verified_at, last_verification_status, last_verification_error", { count: "exact" });
      if (search) {
        const safe = search.replace(/[%_,()]/g, "");
        query = query.or(`account_id.ilike.%${safe}%,patreon_user_id.ilike.%${safe}%`);
      }
      const { data: links, count, error } = await query.order("linked_at", { ascending: false }).range(offset, offset + limit - 1);
      if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load linked memberships.", 503);
      const linkRows = (links ?? []) as Array<Record<string, unknown>>;
      const ids = linkRows.map((l) => String(l.id));
      const membershipByLink = new Map<string, Record<string, unknown>>();
      if (ids.length > 0) {
        const { data: memberships } = await client.schema("pk_private").from("pk_patreon_memberships")
          .select("link_id, patron_status, verification_status, verification_error, mapped_plan_id, entitled_tier_ids, next_charge_date, last_charge_date, verified_at, updated_at")
          .in("link_id", ids);
        for (const m of memberships ?? []) membershipByLink.set(String(m.link_id), m as Record<string, unknown>);
      }
      return json({
        ok: true,
        total: count ?? 0,
        memberships: linkRows.map((l) => ({ ...l, membership: membershipByLink.get(String(l.id)) ?? null })),
      });
    }

    return errorResponse("INVALID_REQUEST", "Unknown action.", 400);
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not load Patreon administration data.", 503);
  }
});

// Keep helper referenced for type checking in fixtures.
void evaluatePatreonMembership;

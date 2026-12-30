import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { getConfig, serviceClient } from "./server.ts";
import { signSnapshot, type SignedSnapshotInput } from "./paidkit.ts";

export interface PlanRow {
  id: string;
  name: string;
  short_description?: string;
  description?: string;
  icon: string;
  accent_color: string;
  secondary_color?: string;
  is_enabled: boolean;
  is_public?: boolean;
  display_priority?: number;
  duration_days?: number | null;
  is_lifetime?: boolean;
  is_free?: boolean;
  metadata?: Record<string, unknown>;
  created_at?: string;
  updated_at?: string;
}

export interface FeatureRow {
  id: string;
  name: string;
  description: string;
  icon: string;
  category: string;
  is_enabled: boolean;
  config?: Record<string, unknown>;
}

export async function planFeatures(client: SupabaseClient, planId: string): Promise<FeatureRow[]> {
  const { data } = await client
    .from("pk_plan_features")
    .select("feature_id, config, pk_features(id, name, description, icon, category, is_enabled)")
    .eq("plan_id", planId);
  const rows = (data ?? []) as Array<Record<string, unknown>>;
  const features: FeatureRow[] = [];
  for (const row of rows) {
    const f = row.pk_features as Record<string, unknown> | null;
    if (!f || f.is_enabled === false) continue;
    features.push({
      id: String(f.id),
      name: String(f.name ?? f.id),
      description: String(f.description ?? ""),
      icon: String(f.icon ?? "sparkles"),
      category: String(f.category ?? "general"),
      is_enabled: true,
      config: (row.config as Record<string, unknown>) ?? {},
    });
  }
  return features.sort((a, b) => a.id.localeCompare(b.id));
}

export async function signingKey(): Promise<string> {
  const key = Deno.env.get("PK_SIGNING_PRIVATE_KEY");
  if (!key) throw new Error("PK_SIGNING_PRIVATE_KEY is not configured");
  return key;
}

/**
 * Build the account's entitlement state and a server-signed offline snapshot.
 * Only non-revoked, non-expired entitlements are active. Lifetime wins.
 */
export async function buildEntitlementState(accountId: string, client: SupabaseClient = serviceClient()) {
  const nowMs = Date.now();
  const nowIso = new Date(nowMs).toISOString();
  const { data: entitlements } = await client
    .schema("pk_private")
    .from("pk_user_entitlements")
    .select("*")
    .eq("account_id", accountId)
    .order("activated_at", { ascending: false })
    .limit(100);
  const all = (entitlements ?? []) as Array<Record<string, unknown>>;
  const active = all.filter((e) => {
    if (e.revoked_at) return false;
    if (e.is_lifetime) return true;
    return typeof e.expires_at === "string" && Date.parse(e.expires_at) > nowMs;
  });
  active.sort((a, b) => {
    const al = a.is_lifetime ? 1 : 0;
    const bl = b.is_lifetime ? 1 : 0;
    if (al !== bl) return bl - al;
    const ae = typeof a.expires_at === "string" ? Date.parse(a.expires_at) : Number.MAX_SAFE_INTEGER;
    const be = typeof b.expires_at === "string" ? Date.parse(b.expires_at) : Number.MAX_SAFE_INTEGER;
    return be - ae;
  });
  const current = active[0] ?? null;

  let plan: PlanRow | null = null;
  let features: FeatureRow[] = [];
  if (current) {
    const { data: planRow } = await client.from("pk_plans").select("*").eq("id", current.plan_id).maybeSingle();
    plan = (planRow as PlanRow | null) ?? null;
    if (plan) features = await planFeatures(client, plan.id);
  }

  const { data: historyRows } = await client
    .schema("pk_private")
    .from("pk_redemptions")
    .select("id, plan_id, masked_key, redeemed_at, entitlement_id")
    .eq("account_id", accountId)
    .order("redeemed_at", { ascending: false })
    .limit(50);

  const { data: eventRows } = await client
    .schema("pk_private")
    .from("pk_entitlement_events")
    .select("id, entitlement_id, event_type, payload, created_at")
    .eq("account_id", accountId)
    .order("created_at", { ascending: false })
    .limit(50);

  const offlineHoursRaw = await getConfig<number>(client, "offline_validity_hours", 168);
  const offlineHours = Math.max(1, Math.min(720, Number(offlineHoursRaw) || 168));
  const expiresMs = current && typeof current.expires_at === "string" ? Date.parse(current.expires_at) : null;
  const hardEndMs = expiresMs ?? nowMs + offlineHours * 3600_000;
  const offlineValidUntilMs = Math.min(nowMs + offlineHours * 3600_000, hardEndMs);

  const snapshotInput: SignedSnapshotInput = {
    accountId,
    planId: plan?.id ?? "free",
    planName: plan?.name ?? "Listenify Free",
    planIcon: plan?.icon ?? "music.note",
    planColor: plan?.accent_color ?? "#8E8E93",
    features: features.map((f) => f.id),
    issuedAt: Math.floor(nowMs / 1000),
    expiresAt: expiresMs ? Math.floor(expiresMs / 1000) : null,
    isLifetime: Boolean(current?.is_lifetime),
    offlineValidUntil: Math.floor(offlineValidUntilMs / 1000),
    version: 1,
  };

  const { data: currentVersion } = await client
    .schema("pk_private")
    .from("pk_entitlement_events")
    .select("id")
    .eq("account_id", accountId)
    .order("id", { ascending: false })
    .limit(1);
  void currentVersion;

  let snapshot: { payload: string; signature: string } | null = null;
  try {
    snapshot = await signSnapshot(snapshotInput, await signingKey());
  } catch {
    snapshot = null;
  }

  return {
    ok: true,
    account_id: accountId,
    server_time: nowIso,
    current: current && plan
      ? {
          entitlement: current,
          plan,
          features,
        }
      : null,
    is_free: !(current && plan),
    free_plan: plan ?? null,
    entitlements: all,
    history: historyRows ?? [],
    events: eventRows ?? [],
    snapshot,
  };
}

import { preflight, json, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient } from "../_shared/server.ts";
import { planFeatures } from "../_shared/entitlements.ts";

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  try {
    const client = serviceClient();
    const { data, error } = await client
      .from("pk_plans")
      .select("*")
      .eq("is_public", true)
      .eq("is_enabled", true)
      .order("display_priority", { ascending: true });
    if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load plans.", 503);
    const plans = [];
    for (const plan of data ?? []) {
      plans.push({ ...plan, features: await planFeatures(client, plan.id as string) });
    }
    const { data: free } = await client.from("pk_plans").select("*").eq("id", "free").maybeSingle();
    return json({ ok: true, plans, free_plan: free ?? null });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Paid Plans are temporarily unavailable.", 503);
  }
});

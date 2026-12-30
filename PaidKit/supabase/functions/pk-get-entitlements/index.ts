import { preflight, errorResponse } from "../_shared/paidkit.ts";
import { serviceClient, verifyAuth0User, rateLimit, clientIp, methodNotAllowed } from "../_shared/server.ts";
import { buildEntitlementState } from "../_shared/entitlements.ts";

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST" && req.method !== "GET") return methodNotAllowed();
  try {
    const user = await verifyAuth0User(req);
    if (user instanceof Response) return user;
    const client = serviceClient();
    const ok = await rateLimit(client, "entitlements:account", user.accountId, 60, 60) &&
      await rateLimit(client, "entitlements:ip", clientIp(req), 120, 60);
    if (!ok) return errorResponse("RATE_LIMITED", "Too many requests. Try again shortly.", 429);
    const state = await buildEntitlementState(user.accountId, client);
    return new Response(JSON.stringify(state), {
      status: 200,
      headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
    });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Membership information is temporarily unavailable.", 503);
  }
});

import { preflight, json, errorResponse, normalizeKey, hmacDigest, maskKey } from "../_shared/paidkit.ts";
import {
  serviceClient, verifyAuth0User, rateLimit, broadcastEntitlementChange, readJson, clientIp, methodNotAllowed,
} from "../_shared/server.ts";
import { buildEntitlementState } from "../_shared/entitlements.ts";

const ERROR_MAP: Record<string, { code: string; message: string; status: number }> = {
  INVALID_KEY: { code: "INVALID_KEY", message: "This activation key is not valid.", status: 404 },
  KEY_REVOKED: { code: "KEY_REVOKED", message: "This activation key has been revoked.", status: 410 },
  KEY_DISABLED: { code: "KEY_DISABLED", message: "This activation key is disabled.", status: 410 },
  KEY_EXPIRED: { code: "KEY_EXPIRED", message: "This activation key has expired.", status: 410 },
  ACCOUNT_RESTRICTED: { code: "ACCOUNT_RESTRICTED", message: "This key cannot be redeemed by this account.", status: 403 },
  KEY_ALREADY_REDEEMED: { code: "KEY_ALREADY_REDEEMED", message: "This activation key has already been redeemed.", status: 409 },
  REDEMPTION_LIMIT_REACHED: { code: "REDEMPTION_LIMIT_REACHED", message: "This activation key reached its redemption limit.", status: 409 },
  PLAN_UNAVAILABLE: { code: "PLAN_UNAVAILABLE", message: "The plan for this key is not available.", status: 409 },
  CONFLICTING_MEMBERSHIP: { code: "CONFLICTING_MEMBERSHIP", message: "Your account already has an active membership that conflicts with this key.", status: 409 },
  AUTHENTICATION_REQUIRED: { code: "AUTHENTICATION_REQUIRED", message: "Sign in to your Listenify account first.", status: 401 },
};

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const user = await verifyAuth0User(req);
    if (user instanceof Response) return user;

    const pepper = Deno.env.get("PK_KEY_PEPPER");
    if (!pepper) return errorResponse("BACKEND_UNAVAILABLE", "Paid Plans are temporarily unavailable.", 503);

    const client = serviceClient();
    const ip = clientIp(req);
    const accountOk = await rateLimit(client, "redeem:account", user.accountId, 10, 900);
    const ipOk = await rateLimit(client, "redeem:ip", ip, 40, 900);
    if (!accountOk || !ipOk) {
      return errorResponse("RATE_LIMITED", "Too many attempts. Wait a few minutes and try again.", 429);
    }

    const body = await readJson(req);
    const rawKey = typeof body.key === "string" ? body.key : "";
    const normalized = normalizeKey(rawKey);
    if (normalized.length < 16 || normalized.length > 128) {
      // Do not reveal whether a near-miss key exists.
      return errorResponse("INVALID_KEY", "This activation key is not valid.", 404);
    }

    const idempotencyKey =
      (req.headers.get("x-idempotency-key") ?? "").trim() ||
      (typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim().slice(0, 128) : "") ||
      null;
    const requestId = (req.headers.get("x-request-id") ?? "").slice(0, 64) || null;
    const digest = await hmacDigest(pepper, normalized);

    const { data, error } = await client.schema("pk_private").rpc("pk_redeem_key", {
      p_account_id: user.accountId,
      p_key_digest: digest,
      p_masked_key: maskKey(normalized),
      p_idempotency_key: idempotencyKey,
      p_now: new Date().toISOString(),
      p_request_id: requestId,
    });

    if (error) {
      const message = String(error.message ?? "");
      for (const code of Object.keys(ERROR_MAP)) {
        if (message.includes(code)) {
          const mapped = ERROR_MAP[code];
          return errorResponse(mapped.code, mapped.message, mapped.status);
        }
      }
      return errorResponse("BACKEND_UNAVAILABLE", "Activation is temporarily unavailable. Try again.", 503);
    }

    const result = data as Record<string, unknown>;
    const entitlement = result.entitlement as Record<string, unknown> | undefined;
    const plan = result.plan as Record<string, unknown> | undefined;
    void entitlement;
    if (!result.idempotent) {
      await broadcastEntitlementChange(user.accountId);
    }
    const state = await buildEntitlementState(user.accountId, client);
    return json({ ok: true, ...result, state });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Activation is temporarily unavailable. Try again.", 503);
  }
});

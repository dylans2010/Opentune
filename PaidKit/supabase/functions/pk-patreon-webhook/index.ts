import { errorResponse, json, preflight } from "../_shared/paidkit.ts";
import { broadcastEntitlementChange, serviceClient, methodNotAllowed } from "../_shared/server.ts";
import {
  getPatreonConfig, getPatreonLinkByPatreonUser, reconcilePatreonLink,
} from "../_shared/patreon.ts";
import {
  parseWebhookPayload, webhookDedupeKey, verifyPatreonWebhookSignature,
} from "../_shared/patreon_pure.ts";

const MAX_BODY_BYTES = 512 * 1024;
const ALLOWED_EVENTS = new Set(["members:pledge:create", "members:pledge:update", "members:pledge:delete"]);
const MAX_ATTEMPTS = 3;

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const declaredLength = Number(req.headers.get("content-length") ?? "0");
    if (Number.isFinite(declaredLength) && declaredLength > MAX_BODY_BYTES) {
      return errorResponse("PAYLOAD_TOO_LARGE", "Webhook body is too large.", 413);
    }
    const raw = new Uint8Array(await req.arrayBuffer());
    if (raw.byteLength === 0 || raw.byteLength > MAX_BODY_BYTES) {
      return errorResponse("PAYLOAD_TOO_LARGE", "Webhook body is missing or too large.", 413);
    }

    const secret = (Deno.env.get("PATREON_WEBHOOK_SECRET") ?? "").trim();
    if (!secret) return errorResponse("BACKEND_UNAVAILABLE", "Patreon webhooks are not configured.", 503);

    const signature = req.headers.get("x-patreon-signature") ?? "";
    if (!verifyPatreonWebhookSignature(secret, raw, signature)) {
      return errorResponse("INVALID_SIGNATURE", "Webhook signature verification failed.", 401);
    }

    const eventType = (req.headers.get("x-patreon-event") ?? "").trim();
    if (!ALLOWED_EVENTS.has(eventType)) {
      // Only documented membership events are accepted. Acknowledge others so
      // Patreon does not keep retrying them.
      return json({ ok: true, ignored: true, reason: "unsupported_event" });
    }

    let payload: Record<string, unknown>;
    try {
      payload = JSON.parse(new TextDecoder().decode(raw)) as Record<string, unknown>;
    } catch {
      return errorResponse("INVALID_PAYLOAD", "Webhook body must be JSON.", 400);
    }
    if (!payload || typeof payload !== "object") {
      return errorResponse("INVALID_PAYLOAD", "Webhook body must be a JSON object.", 400);
    }

    const deliveryId = (req.headers.get("x-patreon-delivery") ?? "").trim() || null;
    const dedupeKey = webhookDedupeKey(deliveryId, eventType, raw);
    const parsed = parseWebhookPayload(payload);
    const client = serviceClient();

    // Durable dedupe: a duplicate delivery or identical body is acknowledged
    // without repeating any work.
    const { data: inserted, error: insertError } = await client.schema("pk_private").from("pk_patreon_webhook_events")
      .upsert({
        dedupe_key: dedupeKey,
        delivery_id: deliveryId,
        event_type: eventType,
        campaign_id: parsed.campaignId,
        patreon_user_id: parsed.patreonUserId,
        processing_status: "pending",
      }, { onConflict: "dedupe_key", ignoreDuplicates: true })
      .select("id")
      .maybeSingle();
    if (insertError) return errorResponse("BACKEND_UNAVAILABLE", "Could not store the webhook event.", 503);
    if (!inserted?.id) return json({ ok: true, duplicate: true });

    const eventRowId = inserted.id as number;
    const finish = async (
      status: "processed" | "ignored" | "failed" | "exhausted",
      attempts: number,
      errorCode: string | null,
      metadata: Record<string, unknown> = {},
    ) => {
      await client.schema("pk_private").from("pk_patreon_webhook_events").update({
        processing_status: status,
        attempts,
        last_error_code: errorCode,
        processed_at: new Date().toISOString(),
        metadata,
      }).eq("id", eventRowId);
    };

    if (!parsed.patreonUserId) {
      await finish("ignored", 0, "missing_user", { reason: "missing_user" });
      return json({ ok: true, ignored: true, reason: "missing_user" });
    }
    if (parsed.campaignId) {
      const config = await getPatreonConfig(client);
      if (config.campaign_id && parsed.campaignId !== config.campaign_id) {
        await finish("ignored", 0, "campaign_mismatch", { reason: "campaign_mismatch" });
        return json({ ok: true, ignored: true, reason: "campaign_mismatch" });
      }
    }

    const link = await getPatreonLinkByPatreonUser(client, parsed.patreonUserId);
    if (!link) {
      // Never grant access from webhook payload data. Unknown or unlinked
      // Patreon users get no entitlement.
      await finish("ignored", 0, "unlinked_user", { reason: "unlinked_user" });
      return json({ ok: true, ignored: true, reason: "unlinked_user" });
    }
    if (parsed.campaignId && link.campaign_id !== parsed.campaignId) {
      await finish("ignored", 0, "campaign_mismatch", { reason: "campaign_mismatch" });
      return json({ ok: true, ignored: true, reason: "campaign_mismatch" });
    }

    // Reconciling re-fetches membership state from the Patreon API, so
    // out-of-order deliveries always converge on current provider data.
    let attempt = 0;
    let last = await reconcilePatreonLink(client, link, { forceRefresh: false });
    attempt = 1;
    while (attempt < MAX_ATTEMPTS && (last.transient || last.status === "error")) {
      await sleep(300 * attempt);
      last = await reconcilePatreonLink(client, link, { forceRefresh: false });
      attempt += 1;
    }

    if (last.transient || last.status === "error") {
      const status = last.transient && attempt >= MAX_ATTEMPTS ? "exhausted" : "failed";
      await finish(status, attempt, last.error_code ?? "verification_failed", {
        campaign_id: link.campaign_id,
        member_id: parsed.memberId,
      });
      return json({ ok: true, event_status: status, retryable: false });
    }

    if (last.entitlement_action) await broadcastEntitlementChange(link.account_id);
    await finish("processed", attempt, null, {
      campaign_id: link.campaign_id,
      member_id: parsed.memberId,
      verification_status: last.status,
      plan_id: last.evaluation?.planId ?? null,
      entitlement_action: last.entitlement_action,
    });
    return json({ ok: true, event_status: "processed" });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Webhook processing is temporarily unavailable.", 503);
  }
});

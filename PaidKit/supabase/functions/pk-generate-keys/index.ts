import {
  preflight, json, errorResponse, formatKey, maskKey, hmacDigest, validateKeyFormat, DEFAULT_KEY_FORMAT,
  type KeyFormat,
} from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, getConfig, methodNotAllowed } from "../_shared/server.ts";

const MAX_BATCH_QUANTITY = 5000;

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  if (req.method !== "POST") return methodNotAllowed();
  try {
    const admin = await requireAdmin(req, "admin");
    if (admin instanceof Response) return admin;
    const pepper = Deno.env.get("PK_KEY_PEPPER");
    if (!pepper) return errorResponse("BACKEND_UNAVAILABLE", "PaidKit key generation is not configured.", 503);

    const client = serviceClient();
    const body = await readJson(req);
    const planId = typeof body.planId === "string" ? body.planId.trim() : "";
    const quantity = Number(body.quantity ?? 1);
    if (!planId) return errorResponse("INVALID_REQUEST", "Choose a plan.", 400);
    if (!Number.isInteger(quantity) || quantity < 1 || quantity > MAX_BATCH_QUANTITY) {
      return errorResponse("INVALID_REQUEST", `Quantity must be between 1 and ${MAX_BATCH_QUANTITY}.`, 400);
    }

    const { data: plan } = await client.from("pk_plans").select("id, name").eq("id", planId).maybeSingle();
    if (!plan) return errorResponse("INVALID_REQUEST", "Unknown plan.", 400);

    const defaults = await getConfig<Partial<KeyFormat>>(client, "key_format_defaults", DEFAULT_KEY_FORMAT);
    const rawFormat = (body.format && typeof body.format === "object" ? body.format : {}) as Record<string, unknown>;
    const format: KeyFormat = {
      prefix: String(rawFormat.prefix ?? body.prefix ?? defaults.prefix ?? DEFAULT_KEY_FORMAT.prefix).toUpperCase(),
      segmentLength: Number(rawFormat.segmentLength ?? body.segmentLength ?? defaults.segmentLength ?? DEFAULT_KEY_FORMAT.segmentLength),
      segmentCount: Number(rawFormat.segmentCount ?? body.segmentCount ?? defaults.segmentCount ?? DEFAULT_KEY_FORMAT.segmentCount),
      charset: String(rawFormat.charset ?? body.charset ?? defaults.charset ?? DEFAULT_KEY_FORMAT.charset),
      minEntropyBits: Number(rawFormat.minEntropyBits ?? defaults.minEntropyBits ?? 80),
    };
    const formatProblem = validateKeyFormat(format);
    if (formatProblem) return errorResponse("INVALID_KEY_FORMAT", formatProblem, 400);

    let redeemBy: string | null = null;
    if (typeof body.redeemBy === "string" && body.redeemBy.trim()) {
      const parsed = Date.parse(body.redeemBy);
      if (Number.isNaN(parsed)) return errorResponse("INVALID_REQUEST", "Invalid redemption deadline.", 400);
      redeemBy = new Date(parsed).toISOString();
    }
    let durationDays: number | null = null;
    if (body.durationDays !== undefined && body.durationDays !== null && body.durationDays !== "") {
      durationDays = Number(body.durationDays);
      if (!Number.isInteger(durationDays) || durationDays < 1 || durationDays > 36500) {
        return errorResponse("INVALID_REQUEST", "Duration must be between 1 and 36500 days.", 400);
      }
    }
    const isLifetime = body.lifetime === true;
    const maxRedemptions = Number(body.maxRedemptions ?? 1);
    if (!Number.isInteger(maxRedemptions) || maxRedemptions < 1 || maxRedemptions > 100000) {
      return errorResponse("INVALID_REQUEST", "Maximum redemptions must be between 1 and 100000.", 400);
    }
    const assignedAccount = typeof body.assignedAccount === "string" && body.assignedAccount.trim()
      ? body.assignedAccount.trim()
      : null;
    const notes = typeof body.notes === "string" ? body.notes.slice(0, 2000) : null;
    const batchName = typeof body.batchName === "string" && body.batchName.trim()
      ? body.batchName.trim().slice(0, 160)
      : `Batch ${new Date().toISOString().slice(0, 10)}`;
    const allowRepeatAccount = body.allowRepeatAccount === true;

    const { data: batch, error: batchError } = await client
      .schema("pk_private")
      .from("pk_license_batches")
      .insert({
        name: batchName,
        plan_id: planId,
        prefix: format.prefix,
        segment_length: format.segmentLength,
        segment_count: format.segmentCount,
        charset: format.charset,
        quantity,
        created_by: admin.userId,
        metadata: { generated: quantity },
      })
      .select("id")
      .single();
    if (batchError || !batch) return errorResponse("BACKEND_UNAVAILABLE", "Could not create batch.", 503);
    const batchId = batch.id as string;

    const plaintextKeys: string[] = [];
    const seenDigests = new Set<string>();
    const rows: Record<string, unknown>[] = [];
    let attempts = 0;
    while (rows.length < quantity && attempts < quantity * 4) {
      attempts += 1;
      const key = formatKey(format, planId);
      const digest = await hmacDigest(pepper, key);
      if (seenDigests.has(digest)) continue;
      seenDigests.add(digest);
      plaintextKeys.push(key);
      rows.push({
        key_digest: digest,
        masked_key: maskKey(key),
        plan_id: planId,
        batch_id: batchId,
        redeem_by: redeemBy,
        duration_days: durationDays,
        is_lifetime: isLifetime,
        max_redemptions: maxRedemptions,
        allow_repeat_account: allowRepeatAccount,
        assigned_account: assignedAccount,
        notes,
        creation_source: "admin",
        metadata: { batch_name: batchName },
      });
    }
    if (rows.length < quantity) {
      return errorResponse("BACKEND_UNAVAILABLE", "Could not generate unique keys. Try again.", 503);
    }

    for (let i = 0; i < rows.length; i += 200) {
      const chunk = rows.slice(i, i + 200);
      const { error } = await client.schema("pk_private").from("pk_license_keys").insert(chunk);
      if (error) {
        // Clean up the batch and any partial keys written in this request.
        await client.schema("pk_private").from("pk_license_keys").delete().eq("batch_id", batchId);
        await client.schema("pk_private").from("pk_license_batches").delete().eq("id", batchId);
        return errorResponse("BACKEND_UNAVAILABLE", "Could not store generated keys.", 503);
      }
    }

    const { data: stored, error: readError } = await client
      .schema("pk_private")
      .from("pk_license_keys")
      .select("id, masked_key")
      .eq("batch_id", batchId)
      .order("created_at", { ascending: true });
    if (readError || !stored || stored.length !== plaintextKeys.length) {
      return errorResponse("BACKEND_UNAVAILABLE", "Could not verify generated keys.", 503);
    }

    await audit(client, admin, "keys.generated", "batch", batchId, {
      plan_id: planId,
      quantity,
      batch_name: batchName,
      max_redemptions: maxRedemptions,
      lifetime: isLifetime,
      duration_days: durationDays,
      redeem_by: redeemBy,
    });

    return json({
      ok: true,
      batch_id: batchId,
      plan_id: planId,
      keys: stored.map((row, index) => ({
        id: row.id,
        key: plaintextKeys[index],
        masked_key: row.masked_key,
      })),
      warning: "Copy these keys now. The full keys are never stored and cannot be shown again.",
    });
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not generate keys.", 503);
  }
});

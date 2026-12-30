import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { createRemoteJWKSet, jwtVerify } from "npm:jose@5";
import { errorResponse } from "./paidkit.ts";

export function serviceClient(): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("Missing Supabase service configuration");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

export function anonClient(): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SB_PUBLISHABLE_KEY");
  if (!url || !key) throw new Error("Missing Supabase anon configuration");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

function bearer(req: Request): string | null {
  const header = req.headers.get("Authorization") ?? "";
  if (!header.toLowerCase().startsWith("bearer ")) return null;
  const token = header.slice(7).trim();
  return token.length > 0 ? token : null;
}

export interface Auth0Identity {
  accountId: string;
  subject: string;
  email?: string;
}

let jwks: ReturnType<typeof createRemoteJWKSet> | null = null;

/**
 * Verify an Auth0 ID token server-side. The immutable Auth0 subject (`sub`)
 * is the permanent Listenify account identifier used by PaidKit.
 */
export async function verifyAuth0User(req: Request): Promise<Auth0Identity | Response> {
  const token = bearer(req);
  if (!token) return errorResponse("AUTHENTICATION_REQUIRED", "Sign in to your Listenify account first.", 401);
  const issuer = (Deno.env.get("AUTH0_ISSUER") ?? "https://dev-evk2iinwihcpe7nf.us.auth0.com/").replace(/\/?$/, "/");
  const audience = Deno.env.get("AUTH0_AUDIENCE") ?? "VL3arAVcrm8xFjJL3HK4wK7wEMOQFy3N";
  try {
    if (!jwks) jwks = createRemoteJWKSet(new URL(`${issuer}.well-known/jwks.json`));
    const options: Parameters<typeof jwtVerify>[2] = { issuer };
    if (audience) options.audience = audience;
    // Auth0 ID tokens carry the client ID in `aud`; only enforce audience when configured.
    const { payload } = await jwtVerify(token, jwks, options);
    const sub = typeof payload.sub === "string" ? payload.sub.trim() : "";
    if (!sub) return errorResponse("AUTHENTICATION_REQUIRED", "Your session has no account identifier.", 401);
    return { accountId: sub, subject: sub, email: typeof payload.email === "string" ? payload.email : undefined };
  } catch {
    return errorResponse("AUTHENTICATION_REQUIRED", "Your Listenify session could not be verified. Sign in again.", 401);
  }
}

export type AdminRole = "owner" | "admin" | "support" | "viewer";

const ROLE_RANK: Record<AdminRole, number> = { viewer: 0, support: 1, admin: 2, owner: 3 };

export interface AdminIdentity {
  userId: string;
  email: string | null;
  role: AdminRole;
}

/**
 * Verify a Supabase Auth session (Admin Console) and require an explicit
 * row in pk_private.pk_admin_roles. Never trusts a client-side admin flag.
 */
export async function requireAdmin(req: Request, minimum: AdminRole = "viewer"): Promise<AdminIdentity | Response> {
  const token = bearer(req);
  if (!token) return errorResponse("ADMIN_AUTH_REQUIRED", "Administrator sign-in required.", 401);
  const client = serviceClient();
  const { data, error } = await client.auth.getUser(token);
  if (error || !data.user) return errorResponse("ADMIN_AUTH_REQUIRED", "Administrator session is invalid.", 401);
  const { data: row } = await client
    .schema("pk_private")
    .from("pk_admin_roles")
    .select("role")
    .eq("user_id", data.user.id)
    .maybeSingle();
  const role = row?.role as AdminRole | undefined;
  if (!role) return errorResponse("ADMIN_FORBIDDEN", "This account has no administrator role.", 403);
  if (ROLE_RANK[role] < ROLE_RANK[minimum]) {
    return errorResponse("ADMIN_FORBIDDEN", "Your administrator role cannot perform this action.", 403);
  }
  return { userId: data.user.id, email: data.user.email ?? null, role };
}

export async function audit(
  client: SupabaseClient,
  admin: AdminIdentity | null,
  action: string,
  targetType: string | null,
  targetId: string | null,
  details: Record<string, unknown>,
): Promise<void> {
  await client.schema("pk_private").from("pk_admin_audit_logs").insert({
    admin_user_id: admin?.userId ?? null,
    admin_email: admin?.email ?? null,
    action,
    target_type: targetType,
    target_id: targetId,
    details,
  });
}

export async function getConfig<T>(client: SupabaseClient, key: string, fallback: T): Promise<T> {
  const { data } = await client.schema("pk_private").from("pk_configuration").select("value").eq("key", key).maybeSingle();
  return (data?.value as T) ?? fallback;
}

export async function rateLimit(
  client: SupabaseClient,
  bucket: string,
  identifier: string,
  limit: number,
  windowSeconds: number,
): Promise<boolean> {
  const { data, error } = await client.schema("pk_private").rpc("pk_check_rate_limit", {
    p_bucket: bucket,
    p_identifier: identifier,
    p_limit: limit,
    p_window_seconds: windowSeconds,
  });
  if (error) return false;
  return data === true;
}

/** Best-effort Realtime broadcast so signed-in devices refresh entitlements. */
export async function broadcastEntitlementChange(accountId: string): Promise<void> {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SB_PUBLISHABLE_KEY");
  if (!url || !key) return;
  try {
    await fetch(`${url}/realtime/v1/api/broadcast`, {
      method: "POST",
      headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        messages: [
          {
            topic: "pk-entitlements",
            event: "entitlement_changed",
            payload: { account_id: accountId },
            private: false,
          },
        ],
      }),
    });
  } catch {
    // Realtime is an optimization; clients refresh on foreground as well.
  }
}

export function clientIp(req: Request): string {
  return (
    req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    req.headers.get("cf-connecting-ip") ||
    "unknown"
  );
}

export function methodNotAllowed(): Response {
  return errorResponse("METHOD_NOT_ALLOWED", "Use POST for this endpoint.", 405);
}

export async function readJson(req: Request): Promise<Record<string, unknown>> {
  try {
    const body = await req.json();
    return body && typeof body === "object" ? (body as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

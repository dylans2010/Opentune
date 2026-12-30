// Shared Stripe helpers for PaidKit Edge Functions.

import Stripe from "npm:stripe@23.4.0";

export const STRIPE_API_VERSION = "2026-12-16.endive" as Stripe.LatestApiVersion;

export function stripeClient(): Stripe {
  const key = Deno.env.get("STRIPE_SECRET_KEY");
  if (!key) throw new Error("STRIPE_SECRET_KEY is not configured");
  return new Stripe(key, {
    apiVersion: STRIPE_API_VERSION,
    httpClient: Stripe.createFetchHttpClient(),
    maxNetworkRetries: 2,
  });
}

export const stripeWebhookCrypto = () => Stripe.createSubtleCryptoProvider();

export interface CatalogEntry {
  key: string;
  plan_id: string;
  duration_days: number;
  price_id: string;
  mode: "subscription" | "payment";
  label: string;
}

/**
 * Catalog of sellable prices. It lives in the STRIPE_CATALOG secret as JSON:
 * [{"key":"premium_monthly","plan_id":"premium","duration_days":30,"price_id":"price_…","mode":"subscription","label":"Listenify Premium Monthly"}]
 */
export function loadCatalog(): CatalogEntry[] {
  const raw = Deno.env.get("STRIPE_CATALOG");
  if (!raw) return [];
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return [];
  }
  if (!Array.isArray(parsed)) return [];
  const entries: CatalogEntry[] = [];
  for (const item of parsed) {
    if (!item || typeof item !== "object") continue;
    const row = item as Record<string, unknown>;
    const key = typeof row.key === "string" ? row.key.trim() : "";
    const planId = typeof row.plan_id === "string" ? row.plan_id.trim() : "";
    const priceId = typeof row.price_id === "string" ? row.price_id.trim() : "";
    const mode = row.mode === "payment" ? "payment" : "subscription";
    const duration = Number(row.duration_days);
    if (!key || !planId || !priceId) continue;
    if (!Number.isInteger(duration) || duration <= 0) continue;
    entries.push({
      key,
      plan_id: planId,
      duration_days: duration,
      price_id: priceId,
      mode,
      label: typeof row.label === "string" && row.label ? row.label : key,
    });
  }
  return entries;
}

export function findCatalogEntry(entries: CatalogEntry[], keyOrPrice: string): CatalogEntry | null {
  return entries.find((e) => e.key === keyOrPrice || e.price_id === keyOrPrice) ?? null;
}

export function durationForPrice(priceId: string): number | null {
  const entry = loadCatalog().find((e) => e.price_id === priceId);
  return entry ? entry.duration_days : null;
}

function toBase64(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin);
}

function fromBase64(value: string): Uint8Array {
  const bin = atob(value);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function encryptionKey(pepper: string): Promise<CryptoKey> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(pepper));
  return crypto.subtle.importKey("raw", digest, { name: "AES-GCM" }, false, ["encrypt", "decrypt"]);
}

/** Encrypt a license key for one-time delivery through the checkout success page. */
export async function encryptLicenseKey(plainKey: string, pepper: string): Promise<string> {
  const iv = new Uint8Array(12);
  crypto.getRandomValues(iv);
  const key = await encryptionKey(pepper);
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode(plainKey)),
  );
  const combined = new Uint8Array(iv.length + ciphertext.length);
  combined.set(iv, 0);
  combined.set(ciphertext, iv.length);
  return toBase64(combined);
}

export async function decryptLicenseKey(encoded: string, pepper: string): Promise<string> {
  const combined = fromBase64(encoded);
  if (combined.length < 13) throw new Error("Invalid encrypted key");
  const iv = combined.slice(0, 12);
  const ciphertext = combined.slice(12);
  const key = await encryptionKey(pepper);
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv }, key, ciphertext);
  return new TextDecoder().decode(plain);
}

export function randomSuffix(length = 8): string {
  const alphabet = "abcdefghijklmnopqrstuvwxyz";
  const bytes = new Uint8Array(length);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => alphabet[b % alphabet.length]).join("");
}

export function requireEnv(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`${name} is not configured`);
  return value;
}

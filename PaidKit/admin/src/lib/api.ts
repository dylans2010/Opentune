import { createClient } from '@supabase/supabase-js';

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;

if (!url || !anonKey) {
  // The UI renders a clear setup message instead of crashing.
  console.error('Missing VITE_SUPABASE_URL or VITE_SUPABASE_ANON_KEY');
}

export const isConfigured = Boolean(url && anonKey);
export const supabase = createClient(url ?? 'https://invalid.local', anonKey ?? 'invalid', {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
});

export interface AdminError extends Error {
  code?: string;
}

/**
 * Invoke a PaidKit admin Edge Function with the signed-in Supabase session.
 * The browser never holds a service-role or secret key; all privileged
 * operations and role checks happen server-side.
 */
export async function invokeFunction<T>(name: string, body: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.functions.invoke(name, {
    body,
    headers: { 'Content-Type': 'application/json' },
  });
  if (error) {
    let message = error.message || 'Request failed';
    let code: string | undefined;
    const context = (error as unknown as { context?: Response }).context;
    if (context && typeof context.json === 'function') {
      try {
        const payload = await context.clone().json();
        message = payload?.error?.message ?? payload?.message ?? message;
        code = payload?.error?.code;
      } catch {
        // Keep the original message.
      }
    }
    const err = new Error(message) as AdminError;
    err.code = code;
    throw err;
  }
  if (data && typeof data === 'object' && (data as { ok?: boolean }).ok === false) {
    const payload = (data as { error?: { message?: string; code?: string } }).error;
    const err = new Error(payload?.message ?? 'Request failed') as AdminError;
    err.code = payload?.code;
    throw err;
  }
  return data as T;
}

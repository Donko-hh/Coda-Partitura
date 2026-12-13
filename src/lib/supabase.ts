import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { env as workerEnv } from "cloudflare:workers";

type RuntimeEnv = {
  SUPABASE_URL?: string;
  SUPABASE_ANON_KEY?: string;
};

let client: SupabaseClient | undefined;

export function logSupabaseError(context: string, error: unknown): void {
  const details = error as {
    message?: unknown;
    code?: unknown;
    details?: unknown;
    hint?: unknown;
  };

  console.error(context, {
    message: details?.message ?? String(error),
    code: details?.code,
    details: details?.details,
    hint: details?.hint,
  });
}

export function getSupabase(): SupabaseClient {
  if (client) return client;

  const runtimeEnv = (workerEnv ?? {}) as unknown as RuntimeEnv;
  const url = runtimeEnv.SUPABASE_URL?.trim().replace(/\/+$/, "");
  const anonKey = runtimeEnv.SUPABASE_ANON_KEY?.trim();

  if (!url || !anonKey) {
    console.error("Configuración de Supabase incompleta en el Worker", {
      hasUrl: Boolean(url),
      hasAnonKey: Boolean(anonKey),
    });
    throw new Error("Falta configurar SUPABASE_URL o SUPABASE_ANON_KEY.");
  }

  client = createClient(url, anonKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });

  return client;
}

import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { env } from "cloudflare:workers";

type RuntimeEnv = {
  SUPABASE_URL?: string;
  SUPABASE_ANON_KEY?: string;
};

let client: SupabaseClient | undefined;

export function getSupabase(): SupabaseClient {
  if (client) return client;

  const runtimeEnv = env as unknown as RuntimeEnv;
  const url = runtimeEnv.SUPABASE_URL;
  const anonKey = runtimeEnv.SUPABASE_ANON_KEY;

  if (!url || !anonKey) {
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

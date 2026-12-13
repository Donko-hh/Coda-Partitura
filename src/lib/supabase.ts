import { createServerClient } from "@supabase/ssr";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { env as workerEnv } from "cloudflare:workers";
import type { AstroCookies } from "astro";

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

function readSupabaseConfig(): { url: string; anonKey: string } {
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

  return { url, anonKey };
}

export function getSupabase(): SupabaseClient {
  if (client) return client;

  const { url, anonKey } = readSupabaseConfig();

  client = createClient(url, anonKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });

  return client;
}

/**
 * Cliente Supabase para SSR. Debe crearse uno nuevo por solicitud y guarda la
 * sesión en cookies HttpOnly, Secure y SameSite=Lax.
 */
export function createSupabaseServerClient(
  cookies: AstroCookies,
  request?: Request,
): SupabaseClient {
  const { url, anonKey } = readSupabaseConfig();

  return createServerClient(url, anonKey, {
    auth: {
      detectSessionInUrl: false,
    },
    cookies: {
      getAll() {
        const header = request?.headers.get("cookie");
        if (!header) return [];

        const result: { name: string; value: string }[] = [];

        for (const part of header.split(";")) {
          const separator = part.indexOf("=");
          if (separator <= 0) continue;

          const name = part.slice(0, separator).trim();
          if (!name) continue;

          let value = part.slice(separator + 1).trim();
          if (value.startsWith('"') && value.endsWith('"')) {
            value = value.slice(1, -1);
          }

          result.push({ name, value });
        }

        return result;
      },
      setAll(cookiesToSet) {
        for (const { name, value, options } of cookiesToSet) {
          cookies.set(name, value, {
            path: options.path ?? "/",
            domain: options.domain,
            maxAge: options.maxAge,
            expires: options.expires,
            httpOnly: true,
            secure: true,
            sameSite: "lax",
          });
        }
      },
    },
  });
}

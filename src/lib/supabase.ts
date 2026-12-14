import { createServerClient } from "@supabase/ssr";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { env as workerEnv } from "cloudflare:workers";
import type { AstroCookies } from "astro";

type RuntimeEnv = {
  SUPABASE_URL?: string;
  PUBLIC_SUPABASE_URL?: string;
  SUPABASE_ANON_KEY?: string;
  SUPABASE_PUBLISHABLE_KEY?: string;
  PUBLIC_SUPABASE_ANON_KEY?: string;
  PUBLIC_SUPABASE_PUBLISHABLE_KEY?: string;
  SUPABASE_SERVICE_ROLE_KEY?: string;
  SUPABASE_SECRET_KEY?: string;
};

let client: SupabaseClient | undefined;

function readEnv(): RuntimeEnv {
  return (workerEnv ?? {}) as unknown as RuntimeEnv;
}

function firstValue(names: (keyof RuntimeEnv)[]): string | undefined {
  const env = readEnv();

  for (const name of names) {
    const value = env[name]?.trim();
    if (value) return value;
  }

  return undefined;
}

export function normalizeSupabaseUrl(value: string | undefined): string | undefined {
  const trimmed = value?.trim();
  if (!trimmed) return undefined;

  const start = trimmed.indexOf("https://");
  const normalized = start > 0 ? trimmed.slice(start) : trimmed;

  return normalized.replace(/\/+$/, "");
}

export function readSupabaseUrl(): string | undefined {
  return normalizeSupabaseUrl(
    firstValue(["SUPABASE_URL", "PUBLIC_SUPABASE_URL"]),
  );
}

export function readSupabasePublishableKey(): string | undefined {
  return firstValue([
    "SUPABASE_ANON_KEY",
    "SUPABASE_PUBLISHABLE_KEY",
    "PUBLIC_SUPABASE_ANON_KEY",
    "PUBLIC_SUPABASE_PUBLISHABLE_KEY",
  ]);
}

export function readSupabaseSecretKey(): string | undefined {
  return firstValue(["SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_SECRET_KEY"]);
}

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
  const url = readSupabaseUrl();
  const anonKey = readSupabasePublishableKey();

  if (!url || !anonKey) {
    console.error("Configuración de Supabase incompleta en el Worker", {
      hasUrl: Boolean(url),
      hasAnonKey: Boolean(anonKey),
    });
    throw new Error(
      "Falta configurar SUPABASE_URL y SUPABASE_ANON_KEY (o SUPABASE_PUBLISHABLE_KEY).",
    );
  }

  if (!url.startsWith("https://")) {
    throw new Error("SUPABASE_URL no es una URL válida de Supabase.");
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

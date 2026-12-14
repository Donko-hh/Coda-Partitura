import type { SupabaseClient, User } from "@supabase/supabase-js";
import type { AstroCookies } from "astro";

import { createSupabaseServerClient, logSupabaseError } from "@/lib/supabase";

export type AuthProfile = {
  id: string;
  role: "viewer" | "editor" | "admin";
  status: "active" | "suspended";
  display_name: string | null;
};

export type AuthContext = {
  supabase: SupabaseClient;
  user: User | null;
  profile: AuthProfile | null;
};

export type AuthLocals = {
  authContext?: Promise<AuthContext>;
};

const requestAuthCache = new WeakMap<Request, Promise<AuthContext>>();

async function loadAuth(
  cookies: AstroCookies,
  request?: Request,
): Promise<AuthContext> {
  const supabase = createSupabaseServerClient(cookies, request);
  const {
    data: { user },
    error,
  } = await supabase.auth.getUser();

  if (error || !user) {
    return { supabase, user: null, profile: null };
  }

  const { data, error: profileError } = await supabase
    .from("profiles")
    .select("id,role,status,display_name")
    .eq("id", user.id)
    .maybeSingle();

  if (profileError) {
    logSupabaseError("No se pudo cargar el perfil", profileError);
  }

  return {
    supabase,
    user,
    profile: (data as unknown as AuthProfile | null) ?? null,
  };
}

/**
 * Reutiliza la autenticación y el perfil dentro de la misma petición HTTP.
 * Si se entrega `locals`, la promesa se guarda ahí; además se usa una caché
 * por `Request` para que Header/layout y página compartan el resultado aunque
 * algún llamador no pase `locals`.
 */
export function getAuth(
  cookies: AstroCookies,
  request?: Request,
  locals?: AuthLocals,
): Promise<AuthContext> {
  if (locals?.authContext) return locals.authContext;

  if (request) {
    const cached = requestAuthCache.get(request);
    if (cached) {
      if (locals) locals.authContext = cached;
      return cached;
    }
  }

  const pending = loadAuth(cookies, request);

  if (locals) locals.authContext = pending;
  if (request) requestAuthCache.set(request, pending);

  return pending;
}

export function isActiveProfile(profile: AuthProfile | null): boolean {
  return profile?.status === "active";
}

/**
 * Solo acepta rutas internas. Rechaza URLs absolutas, `//host` y barras
 * invertidas para evitar redirecciones abiertas.
 */
export function safeNext(
  value: string | null | undefined,
  fallback = "/",
): string {
  if (!value) return fallback;
  if (!value.startsWith("/") || value.startsWith("//")) return fallback;
  if (value.includes("\\")) return fallback;
  if (/[\u0000-\u001f\u007f]/.test(value)) return fallback;

  try {
    const base = "https://coda.internal";
    const url = new URL(value, base);
    if (url.origin !== base) return fallback;
    return `${url.pathname}${url.search}${url.hash}`;
  } catch {
    return fallback;
  }
}

/**
 * Verifica el encabezado Origin en toda escritura para protegerse de CSRF.
 */
export function isSameOrigin(request: Request): boolean {
  const origin = request.headers.get("origin");
  if (!origin) return false;

  try {
    return new URL(origin).origin === new URL(request.url).origin;
  } catch {
    return false;
  }
}

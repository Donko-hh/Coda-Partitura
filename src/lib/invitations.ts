import { createClient, type SupabaseClient } from "@supabase/supabase-js";

import { readSupabaseSecretKey, readSupabaseUrl } from "@/lib/supabase";

export type AuthLinkType = "invite" | "recovery";

export type GeneratedAuthLink = {
  link: string;
  email: string;
  type: AuthLinkType;
};

/**
 * Único punto del proyecto que lee la clave service role. Solo puede usarse
 * desde el servidor (endpoints/páginas SSR).
 */
export function createServiceRoleClient(): SupabaseClient {
  if (typeof window !== "undefined") {
    throw new Error(
      "createServiceRoleClient() solo puede usarse en el servidor.",
    );
  }

  const url = readSupabaseUrl();
  const serviceKey = readSupabaseSecretKey();

  if (!url || !serviceKey) {
    throw new Error(
      "Falta configurar SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY (o SUPABASE_SECRET_KEY).",
    );
  }

  if (!url.startsWith("https://")) {
    throw new Error("SUPABASE_URL no es una URL válida de Supabase.");
  }

  return createClient(url, serviceKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });
}

/**
 * Genera enlaces de invitación o recuperación con la API de administración.
 */
export async function generateAuthLink(input: {
  origin: string;
  email: string;
  type: AuthLinkType;
}): Promise<GeneratedAuthLink> {
  const admin = createServiceRoleClient();

  const { data, error } = await admin.auth.admin.generateLink({
    type: input.type,
    email: input.email,
  });

  if (error) throw error;

  const hashedToken = data.properties?.hashed_token;
  if (!hashedToken) {
    throw new Error("Supabase no devolvió el token del enlace.");
  }

  const link = `${input.origin}/aceptar?token_hash=${encodeURIComponent(
    hashedToken,
  )}&type=${input.type}`;

  return { link, email: input.email, type: input.type };
}

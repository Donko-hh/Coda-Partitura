import type { APIRoute } from "astro";

import { isSameOrigin } from "@/lib/auth";
import { createSupabaseServerClient, logSupabaseError } from "@/lib/supabase";

export const prerender = false;

export const POST: APIRoute = async ({ request, cookies, redirect }) => {
  if (!isSameOrigin(request)) {
    return new Response("Origen no permitido.", { status: 403 });
  }

  const supabase = createSupabaseServerClient(cookies, request);
  const { error } = await supabase.auth.signOut();

  if (error) {
    logSupabaseError("No se pudo cerrar la sesión", error);
  }

  return redirect("/login", 303);
};

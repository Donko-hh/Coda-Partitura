import type { APIRoute } from "astro";

import { isActiveProfile, isSameOrigin, safeNext, type AuthProfile } from "@/lib/auth";
import { createSupabaseServerClient, logSupabaseError } from "@/lib/supabase";

export const prerender = false;

export const POST: APIRoute = async ({ request, cookies, redirect }) => {
  if (!isSameOrigin(request)) {
    return new Response("Origen no permitido.", { status: 403 });
  }

  const form = await request.formData();
  const email = String(form.get("email") ?? "").trim();
  const password = String(form.get("password") ?? "");
  const next = safeNext(String(form.get("next") ?? ""), "/catalogo");

  const failure = (message: string) =>
    redirect(
      `/login?next=${encodeURIComponent(next)}&error=${encodeURIComponent(message)}`,
      303,
    );

  if (!email || !password) {
    return failure("Introduce tu correo y tu contraseña.");
  }

  const supabase = createSupabaseServerClient(cookies, request);

  const { data, error } = await supabase.auth.signInWithPassword({
    email,
    password,
  });

  if (error || !data.user) {
    if (error && error.status && error.status >= 500) {
      logSupabaseError("No se pudo iniciar sesión", error);
      return failure("No se pudo iniciar sesión. Inténtalo de nuevo.");
    }
    return failure("Correo o contraseña incorrectos.");
  }

  const { data: profile, error: profileError } = await supabase
    .from("profiles")
    .select("id,role,status,display_name")
    .eq("id", data.user.id)
    .maybeSingle();

  if (profileError) {
    logSupabaseError("No se pudo cargar el perfil al iniciar sesión", profileError);
  }

  const authProfile = (profile as unknown as AuthProfile | null) ?? null;

  if (!isActiveProfile(authProfile)) {
    await supabase.auth.signOut();
    return failure("Tu cuenta no está activa. Contacta al administrador.");
  }

  return redirect(next, 303);
};

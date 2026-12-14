import type { APIRoute } from "astro";

import { isSameOrigin, safeNext } from "@/lib/auth";
import { createSupabaseServerClient, logSupabaseError } from "@/lib/supabase";

export const prerender = false;

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export const POST: APIRoute = async ({ request, cookies, redirect }) => {
  if (!isSameOrigin(request)) {
    return new Response("Origen no permitido.", { status: 403 });
  }

  const form = await request.formData();
  const email = String(form.get("email") ?? "").trim().toLowerCase();
  const password = String(form.get("password") ?? "");
  const displayName = String(form.get("display_name") ?? "").trim().slice(0, 120);
  const next = safeNext(String(form.get("next") ?? ""), "/");

  const failure = (message: string) =>
    redirect(
      `/registro?next=${encodeURIComponent(next)}&error=${encodeURIComponent(message)}`,
      303,
    );

  if (!email || !EMAIL_PATTERN.test(email) || email.length > 254) {
    return failure("Introduce un correo válido.");
  }

  if (password.length < 8) {
    return failure("La contraseña debe tener al menos 8 caracteres.");
  }

  if (password.length > 200) {
    return failure("La contraseña es demasiado larga.");
  }

  const supabase = createSupabaseServerClient(cookies, request);
  const origin = new URL(request.url).origin;

  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: {
      data: displayName
        ? { full_name: displayName, display_name: displayName }
        : {},
      emailRedirectTo: `${origin}/login?next=${encodeURIComponent(next)}`,
    },
  });

  if (error) {
    logSupabaseError("No se pudo registrar el usuario", error);

    if (
      error.status === 422 ||
      /already registered|already exists|user already/i.test(error.message)
    ) {
      return failure("Ese correo ya está registrado. Prueba a iniciar sesión.");
    }

    if (error.status && error.status >= 500) {
      return failure("No se pudo crear la cuenta. Inténtalo de nuevo.");
    }

    return failure(error.message || "No se pudo crear la cuenta.");
  }

  if (!data.user) {
    return failure("No se pudo crear la cuenta. Inténtalo de nuevo.");
  }

  if (data.session) {
    return redirect(next, 303);
  }

  return redirect(`/login?registered=1&next=${encodeURIComponent(next)}`, 303);
};

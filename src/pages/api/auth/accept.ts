import type { EmailOtpType } from "@supabase/supabase-js";
import type { APIRoute } from "astro";

import { isSameOrigin, safeNext } from "@/lib/auth";
import { createSupabaseServerClient, logSupabaseError } from "@/lib/supabase";

export const prerender = false;

export const POST: APIRoute = async ({ request, cookies, redirect }) => {
  if (!isSameOrigin(request)) {
    return new Response("Origen no permitido.", { status: 403 });
  }

  const form = await request.formData();
  const tokenHash = String(form.get("token_hash") ?? "").trim();
  const type = String(form.get("type") ?? "invite");
  const password = String(form.get("password") ?? "");
  const confirm = String(form.get("password_confirm") ?? "");
  const next = safeNext(String(form.get("next") ?? ""));

  if (type !== "invite" && type !== "recovery") {
    return redirect("/aceptar?error=Enlace%20no%20v%C3%A1lido.", 303);
  }

  if (!tokenHash) {
    return redirect("/aceptar?error=Enlace%20no%20v%C3%A1lido.", 303);
  }

  const backToAccept = (message: string, keepToken: boolean) => {
    const params = new URLSearchParams();
    if (keepToken) {
      params.set("token_hash", tokenHash);
      params.set("type", type);
    }
    params.set("error", message);
    return redirect(`/aceptar?${params.toString()}`, 303);
  };

  if (password.length < 12) {
    return backToAccept("La contraseña debe tener al menos 12 caracteres.", true);
  }

  if (password !== confirm) {
    return backToAccept("Las contraseñas no coinciden.", true);
  }

  const supabase = createSupabaseServerClient(cookies, request);

  const { error: verifyError } = await supabase.auth.verifyOtp({
    type: type as EmailOtpType,
    token_hash: tokenHash,
  });

  if (verifyError) {
    logSupabaseError("No se pudo verificar la invitación", verifyError);
    return backToAccept(
      "El enlace no es válido o ya expiró. Solicita uno nuevo al administrador.",
      false,
    );
  }

  const { error: updateError } = await supabase.auth.updateUser({ password });

  if (updateError) {
    logSupabaseError("No se pudo guardar la contraseña", updateError);
    await supabase.auth.signOut();
    return redirect(
      `/login?error=${encodeURIComponent(
        "No se pudo guardar la contraseña. Solicita un nuevo enlace.",
      )}`,
      303,
    );
  }

  return redirect(next, 303);
};

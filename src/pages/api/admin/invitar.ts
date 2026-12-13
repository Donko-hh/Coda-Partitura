import type { APIRoute } from "astro";

import {
  getAuth,
  isActiveProfile,
  isSameOrigin,
  safeNext,
} from "@/lib/auth";
import { generateAuthLink, type AuthLinkType } from "@/lib/invitations";

export const prerender = false;

export const POST: APIRoute = async ({ request, cookies }) => {
  if (!isSameOrigin(request)) {
    return new Response("Origen no permitido.", { status: 403 });
  }

  const { user, profile } = await getAuth(cookies, request);

  if (!user) {
    return new Response("No autorizado.", { status: 401 });
  }

  if (!isActiveProfile(profile) || profile?.role !== "admin") {
    return new Response("No autorizado.", { status: 403 });
  }

  const body = (await request.json().catch(() => null)) as {
    email?: unknown;
    type?: unknown;
    next?: unknown;
  } | null;

  const email = typeof body?.email === "string" ? body.email.trim() : "";
  const type: AuthLinkType = body?.type === "recovery" ? "recovery" : "invite";
  const next = safeNext(typeof body?.next === "string" ? body.next : null);

  if (!email || !email.includes("@")) {
    return new Response("Correo no válido.", { status: 400 });
  }

  try {
    const origin = new URL(request.url).origin;
    const result = await generateAuthLink({ origin, email, type });
    return new Response(JSON.stringify({ ...result, next }), {
      status: 200,
      headers: {
        "Content-Type": "application/json",
        "Cache-Control": "private, no-store",
      },
    });
  } catch (error) {
    return new Response(
      JSON.stringify({
        error:
          error instanceof Error
            ? error.message
            : "No se pudo generar el enlace.",
      }),
      {
        status: 400,
        headers: {
          "Content-Type": "application/json",
          "Cache-Control": "private, no-store",
        },
      },
    );
  }
};

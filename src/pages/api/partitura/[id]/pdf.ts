import type { APIRoute } from "astro";

import { getAuth, isActiveProfile } from "@/lib/auth";
import { createServiceRoleClient } from "@/lib/invitations";
import { isUuid } from "@/lib/params";
import { logSupabaseError } from "@/lib/supabase";

export const prerender = false;

const STORAGE_BUCKET = "partituras";

type FileRow = {
  r2_key: string;
  original_filename: string | null;
  display_name: string | null;
};

function fail(status: number, message: string): Response {
  return new Response(message, {
    status,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "private, no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

function pdfFilename(row: FileRow): string {
  const raw =
    (row.original_filename ?? "").trim() ||
    (row.display_name ?? "").trim() ||
    "partitura";

  const base = raw
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/\.pdf$/i, "")
    .replace(/[^A-Za-z0-9._ -]+/g, "_")
    .replace(/\s+/g, " ")
    .replace(/^[. ]+|[. ]+$/g, "")
    .slice(0, 120)
    .trim();

  return `${base || "partitura"}.pdf`;
}

export const GET: APIRoute = async ({ params, cookies, request, redirect }) => {
  const id = params.id ?? "";

  if (!isUuid(id)) {
    return fail(404, "Partitura no encontrada.");
  }

  const { supabase, user, profile } = await getAuth(cookies, request);

  if (!user) {
    return redirect(
      `/login?next=${encodeURIComponent(`/partitura/${id}`)}`,
      303,
    );
  }

  if (!isActiveProfile(profile)) {
    return fail(403, "Tu cuenta no está activa.");
  }

  const { data, error } = await supabase.rpc("get_file_for_download", {
    p_score_id: id,
  });

  if (error) {
    switch (error.code) {
      case "42501":
        return fail(403, "No autorizado.");
      case "P0002":
        return fail(404, "Partitura no encontrada.");
      case "P0001":
        return fail(429, "Has alcanzado el límite de 100 aperturas por hora.");
      default:
        logSupabaseError("No se pudo obtener el archivo", error);
        return fail(500, "No se pudo preparar el archivo.");
    }
  }

  const row = (Array.isArray(data) ? data[0] : data) as FileRow | undefined;

  if (!row?.r2_key) {
    return fail(404, "Partitura no encontrada.");
  }

  let storage: ReturnType<typeof createServiceRoleClient>;
  try {
    storage = createServiceRoleClient();
  } catch (storageConfigError) {
    logSupabaseError(
      "Falta configuración de Supabase Storage",
      storageConfigError,
    );
    return fail(500, "No se pudo preparar el archivo.");
  }

  const objectPath = String(row.r2_key);
  const { data: file, error: storageError } = await storage.storage
    .from(STORAGE_BUCKET)
    .download(objectPath);

  if (storageError || !file) {
    const notFound = !storageError
      ? true
      : /not found|does not exist/i.test(storageError.message);

    if (!notFound) {
      logSupabaseError(
        "No se pudo descargar el PDF desde Supabase Storage",
        storageError,
      );
    }

    return fail(
      notFound ? 404 : 500,
      notFound ? "Partitura no encontrada." : "No se pudo preparar el archivo.",
    );
  }

  const headers = new Headers();
  headers.set("Content-Type", "application/pdf");
  headers.set("Content-Disposition", `inline; filename="${pdfFilename(row)}"`);
  headers.set("Cache-Control", "private, no-store");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Content-Length", String(file.size));

  return new Response(file.stream(), { status: 200, headers });
};

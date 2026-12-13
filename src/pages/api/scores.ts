import type { APIRoute } from "astro";

import { getAuth, isActiveProfile, isSameOrigin } from "@/lib/auth";
import { isUuid } from "@/lib/params";
import { logSupabaseError } from "@/lib/supabase";
import {
  readPdfFile,
  removePdfFromStorage,
  uploadPdfToStorage,
} from "@/lib/uploads";

export const prerender = false;

function field(form: FormData, name: string): string {
  return String(form.get(name) ?? "").trim();
}

function parseList(value: string): string[] {
  return [
    ...new Set(
      value
        .split(/[,\n;]+/)
        .map((item) => item.trim())
        .filter(Boolean),
    ),
  ].slice(0, 30);
}

export const POST: APIRoute = async ({
  request,
  cookies,
  redirect,
}) => {
  const back = (message: string, extra?: Record<string, string>) => {
    const params = new URLSearchParams({ error: message, ...extra });
    return redirect(`/subir?${params.toString()}`, 303);
  };

  if (!isSameOrigin(request)) {
    return new Response("Origen no permitido.", { status: 403 });
  }

  const { supabase, user, profile } = await getAuth(cookies, request);

  if (!user) {
    return redirect(
      `/login?next=${encodeURIComponent("/subir")}`,
      303,
    );
  }

  if (
    !isActiveProfile(profile) ||
    (profile?.role !== "editor" && profile?.role !== "admin")
  ) {
    return back("No tienes permiso para subir partituras.");
  }

  const form = await request.formData();
  const songTitle = field(form, "song_title");
  const composer = field(form, "composer");
  const displayName = field(form, "display_name");
  const versionLabel = field(form, "version_label");
  const tagIds = form
    .getAll("tag")
    .map((value) => String(value))
    .filter(isUuid);
  const newTags = parseList(field(form, "new_tags"));
  const rawCategory = field(form, "new_tag_category");
  const newTagCategory = isUuid(rawCategory) ? rawCategory : null;
  const fileEntry = form.get("file");

  if (!songTitle) {
    return back("El título es obligatorio.");
  }

  if (!displayName) {
    return back("El nombre de la partitura es obligatorio.");
  }

  if (!(fileEntry instanceof File) || fileEntry.size === 0) {
    return back("Selecciona un archivo PDF.");
  }

  let pdf;
  try {
    pdf = await readPdfFile(fileEntry);
  } catch (error) {
    return back(
      error instanceof Error ? error.message : "El archivo no es válido.",
    );
  }

  const objectKey = crypto.randomUUID();

  try {
    await uploadPdfToStorage(objectKey, pdf.bytes);
  } catch (error) {
    logSupabaseError("No se pudo subir el PDF a Storage", error);
    return back("No se pudo subir el archivo. Inténtalo de nuevo.");
  }

  const { data, error } = await supabase.rpc("create_score_with_tags", {
    p_song_title: songTitle,
    p_composer: composer || null,
    p_display_name: displayName,
    p_version_label: versionLabel || null,
    p_r2_key: objectKey,
    p_sha256: pdf.sha256,
    p_size_bytes: pdf.size,
    p_original_filename: pdf.originalFilename,
    p_tag_ids: tagIds,
    p_new_tags: newTags,
    p_new_tag_category: newTagCategory,
  });

  if (error) {
    await removePdfFromStorage(objectKey);

    if (error.code === "23505" && error.message.includes("duplicate_sha256")) {
      const existing =
        typeof error.details === "string" && isUuid(error.details)
          ? error.details
          : "";

      return back(
        "Este PDF ya está registrado en el catálogo.",
        existing ? { existing } : undefined,
      );
    }

    if (error.code === "42501") {
      return back("No tienes permiso para subir partituras.");
    }

    if (error.code === "22023") {
      return back("Revisa los datos: hay algo inválido.");
    }

    logSupabaseError("No se pudo registrar la partitura", error);
    return back("No se pudo guardar la partitura. Inténtalo de nuevo.");
  }

  if (typeof data !== "string" || !isUuid(data)) {
    logSupabaseError(
      "Respuesta inesperada al crear la partitura",
      new Error("create_score_with_tags no devolvió un UUID."),
    );
    await removePdfFromStorage(objectKey);
    return back("No se pudo guardar la partitura. Inténtalo de nuevo.");
  }

  return redirect(`/partitura/${data}?subida=1`, 303);
};

import type { APIRoute } from "astro";

import { detectInstrumentTagIds } from "@/lib/auto-tags";
import { getAuth, isActiveProfile, isSameOrigin } from "@/lib/auth";
import { isUuid } from "@/lib/params";
import { logSupabaseError } from "@/lib/supabase";
import {
  readPdfFile,
  removePdfFromStorage,
  uploadPdfToStorage,
} from "@/lib/uploads";

export const prerender = false;

type UploadResult =
  | { ok: true; name: string; scoreId: string }
  | { ok: false; name: string; reason: string };

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function baseName(filename: string): string {
  const clean = filename
    .replace(/^.*[\\/]/, "")
    .replace(/\.pdf$/i, "")
    .trim()
    .slice(0, 200);

  return clean || "Partitura";
}

function failureReason(error: {
  code?: string;
  message?: string;
}): string {
  if (error.code === "23505" && error.message?.includes("duplicate_sha256")) {
    return "ya está registrado en el catálogo";
  }

  if (error.code === "42501") {
    return "sin permiso para subir partituras";
  }

  if (error.code === "22023") {
    return "datos inválidos";
  }

  return "error al guardar en la base de datos";
}

export const POST: APIRoute = async ({ request, cookies }) => {
  if (!isSameOrigin(request)) {
    return json({ error: "Origen no permitido." }, 403);
  }

  const { supabase, user, profile } = await getAuth(cookies, request);

  if (!user) {
    return json({ error: "Debes iniciar sesión." }, 401);
  }

  if (
    !isActiveProfile(profile) ||
    (profile?.role !== "editor" && profile?.role !== "admin")
  ) {
    return json({ error: "No tienes permiso para subir partituras." }, 403);
  }

  const form = await request.formData();
  const instrumentTagIds = [
    ...new Set(
      [...form.getAll("instruments"), form.get("instrument")]
        .map((value) => String(value ?? "").trim())
        .filter(isUuid),
    ),
  ];

  const collectionIds = [
    ...new Set(
      form
        .getAll("collections")
        .map((value) => String(value ?? "").trim())
        .filter(isUuid),
    ),
  ];

  const files = [...form.getAll("files"), ...form.getAll("file")].filter(
    (entry): entry is File => entry instanceof File && entry.size > 0,
  );

  if (files.length === 0) {
    return json({ error: "Selecciona al menos un archivo PDF." }, 400);
  }

  const { data: tagRows, error: tagsError } = await supabase
    .from("tags")
    .select("id,name");

  if (tagsError) {
    logSupabaseError("No se pudieron consultar las etiquetas", tagsError);
  }

  const availableTags = (
    (tagRows as { id: string | number; name: string }[] | null) ?? []
  ).filter(
    (tag) =>
      tag &&
      (typeof tag.id === "string" || typeof tag.id === "number") &&
      typeof tag.name === "string",
  );

  const results: UploadResult[] = [];

  for (const file of files) {
    let pdf;
    try {
      pdf = await readPdfFile(file);
    } catch (error) {
      results.push({
        ok: false,
        name: file.name || "archivo",
        reason:
          error instanceof Error
            ? error.message
            : "no es un PDF válido",
      });
      continue;
    }

    const displayName = baseName(pdf.originalFilename);
    const objectKey = crypto.randomUUID();

    try {
      await uploadPdfToStorage(objectKey, pdf.bytes);
    } catch (error) {
      logSupabaseError("No se pudo subir el PDF a Storage", error);
      results.push({
        ok: false,
        name: pdf.originalFilename,
        reason: "error al guardar en Storage",
      });
      continue;
    }

    const autoTagIds = detectInstrumentTagIds(
      pdf.originalFilename,
      displayName,
      availableTags,
    );
    const tagIds = [
      ...new Set([
        ...instrumentTagIds,
        ...autoTagIds.map((id) => String(id)),
      ]),
    ];

    const { data, error } = await supabase.rpc("create_score_with_tags", {
      p_song_title: displayName,
      p_composer: null,
      p_display_name: displayName,
      p_version_label: null,
      p_r2_key: objectKey,
      p_sha256: pdf.sha256,
      p_size_bytes: pdf.size,
      p_original_filename: pdf.originalFilename,
      p_tag_ids: tagIds,
      p_new_tags: [],
      p_new_tag_category: null,
    });

    if (error) {
      await removePdfFromStorage(objectKey);
      logSupabaseError("No se pudo registrar la partitura", error);
      results.push({
        ok: false,
        name: pdf.originalFilename,
        reason: failureReason(error),
      });
      continue;
    }

    if (typeof data !== "string" || !isUuid(data)) {
      await removePdfFromStorage(objectKey);
      logSupabaseError(
        "Respuesta inesperada al crear la partitura",
        new Error("create_score_with_tags no devolvió un UUID."),
      );
      results.push({
        ok: false,
        name: pdf.originalFilename,
        reason: "error al guardar en la base de datos",
      });
      continue;
    }

    if (collectionIds.length > 0) {
      const { error: collectionError } = await supabase
        .from("collection_scores")
        .insert(
          collectionIds.map((collectionId) => ({
            collection_id: collectionId,
            score_id: data,
          })),
        );

      if (collectionError) {
        logSupabaseError(
          "No se pudieron asignar las colecciones a la partitura",
          collectionError,
        );
      }
    }

    results.push({ ok: true, name: pdf.originalFilename, scoreId: data });
  }

  return json({
    results,
    uploaded: results.filter((result) => result.ok).length,
    failed: results.filter((result) => !result.ok).length,
  });
};

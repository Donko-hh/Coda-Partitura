import type { APIRoute } from "astro";

import { getAuth, isActiveProfile, isSameOrigin } from "@/lib/auth";
import { createServiceRoleClient } from "@/lib/invitations";
import { isUuid } from "@/lib/params";
import { logSupabaseError } from "@/lib/supabase";

export const prerender = false;

type BatchScoreUpdate = {
  scoreId: string;
  displayName: string;
  tagIds: string[];
};

const MAX_BATCH_SIZE = 300;

export const POST: APIRoute = async ({
  request,
  cookies,
  locals,
  redirect,
}) => {
  const backWith = (params: Record<string, string>) =>
    redirect(`/admin?${new URLSearchParams({ tab: "partituras", ...params })}`, 303);

  if (!isSameOrigin(request)) {
    return backWith({ error: "Origen no permitido." });
  }

  let user: Awaited<ReturnType<typeof getAuth>>["user"] = null;
  let profile: Awaited<ReturnType<typeof getAuth>>["profile"] = null;

  try {
    const auth = await getAuth(cookies, request, locals);
    user = auth.user;
    profile = auth.profile;
  } catch (error) {
    logSupabaseError("No se pudo comprobar la sesión en el lote", error);
    return backWith({ error: "No se pudo validar la sesión." });
  }

  if (!user) {
    return redirect(
      `/login?next=${encodeURIComponent("/admin?tab=partituras")}`,
      303,
    );
  }

  if (!isActiveProfile(profile) || profile?.role !== "admin") {
    return new Response("No autorizado.", { status: 403 });
  }

  let rawPayload = "";
  try {
    const form = await request.formData();
    rawPayload = String(form.get("payload") ?? "");
  } catch {
    return backWith({ error: "Datos de lote no válidos." });
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(rawPayload);
  } catch {
    return backWith({ error: "Datos de lote no válidos." });
  }

  const rawScores =
    parsed &&
    typeof parsed === "object" &&
    Array.isArray((parsed as { scores?: unknown }).scores)
      ? ((parsed as { scores: unknown[] }).scores)
      : [];

  if (rawScores.length === 0) {
    return backWith({ error: "No hay cambios para guardar." });
  }

  if (rawScores.length > MAX_BATCH_SIZE) {
    return backWith({ error: "El lote supera el máximo permitido." });
  }

  const updates: BatchScoreUpdate[] = [];
  const seenScoreIds = new Set<string>();

  for (const raw of rawScores) {
    if (!raw || typeof raw !== "object") {
      return backWith({ error: "Datos de lote no válidos." });
    }

    const entry = raw as {
      score_id?: unknown;
      display_name?: unknown;
      tag_ids?: unknown;
    };

    const scoreId =
      typeof entry.score_id === "string" ? entry.score_id : "";
    const displayName =
      typeof entry.display_name === "string" ? entry.display_name.trim() : "";
    const rawTagIds = Array.isArray(entry.tag_ids) ? entry.tag_ids : [];

    if (
      !isUuid(scoreId) ||
      !displayName ||
      displayName.length > 200 ||
      rawTagIds.some((tagId) => typeof tagId !== "string" || !isUuid(tagId))
    ) {
      return backWith({ error: "Datos de lote no válidos." });
    }

    if (seenScoreIds.has(scoreId)) continue;
    seenScoreIds.add(scoreId);

    updates.push({
      scoreId,
      displayName,
      tagIds: [
        ...new Set(
          rawTagIds.filter((tagId): tagId is string => typeof tagId === "string"),
        ),
      ],
    });
  }

  if (updates.length === 0) {
    return backWith({ error: "No hay cambios para guardar." });
  }

  const service = createServiceRoleClient();
  const scoreIds = updates.map((update) => update.scoreId);

  const failSupabase = (context: string, error: unknown, prefix: string) => {
    logSupabaseError(context, error);
    return backWith({ error: prefix });
  };

  const { data: currentScores, error: lookupError } = await service
    .from("scores")
    .select("id,song_id,display_name")
    .in("id", scoreIds);

  if (lookupError) {
    return failSupabase(
      "No se pudieron consultar las partituras del lote",
      lookupError,
      "No se pudieron actualizar las partituras",
    );
  }

  const currentById = new Map<
    string,
    { song_id: string; display_name: string }
  >(
    (
      currentScores as
        | { id: string; song_id: string; display_name: string }[]
        | null
    )?.map((row) => [
      row.id,
      { song_id: row.song_id, display_name: row.display_name },
    ]) ?? [],
  );

  if (scoreIds.some((scoreId) => !currentById.has(scoreId))) {
    return backWith({ error: "Alguna partitura del lote ya no existe." });
  }

  const nameUpdates = updates.filter(
    (update) =>
      update.displayName !== currentById.get(update.scoreId)?.display_name,
  );

  const nameResults = await Promise.all(
    nameUpdates.map((update) =>
      service
        .from("scores")
        .update({ display_name: update.displayName })
        .eq("id", update.scoreId),
    ),
  );

  const failedName = nameResults.find((result) => result.error);
  if (failedName?.error) {
    return failSupabase(
      "No se pudieron actualizar los nombres en lote",
      failedName.error,
      "No se pudieron actualizar las partituras",
    );
  }

  const { error: deleteError } = await service
    .from("score_tags")
    .delete()
    .in("score_id", scoreIds);

  if (deleteError) {
    return failSupabase(
      "No se pudieron reemplazar los instrumentos en lote",
      deleteError,
      "No se pudieron actualizar las partituras",
    );
  }

  const uniqueTagRows: { score_id: string; tag_id: string }[] = [];
  const seenTagPairs = new Set<string>();

  for (const update of updates) {
    for (const tagId of update.tagIds) {
      const pairKey = `${update.scoreId}:${tagId}`;
      if (seenTagPairs.has(pairKey)) continue;
      seenTagPairs.add(pairKey);
      uniqueTagRows.push({ score_id: update.scoreId, tag_id: tagId });
    }
  }

  if (uniqueTagRows.length > 0) {
    const { error: insertError } = await service
      .from("score_tags")
      .insert(uniqueTagRows);

    if (insertError) {
      return failSupabase(
        "No se pudieron asignar los instrumentos en lote",
        insertError,
        "No se pudieron actualizar las partituras",
      );
    }
  }

  const { error: auditError } = await service.from("audit_logs").insert({
    actor_id: user.id,
    action: "scores.batch_updated",
    target_type: "scores",
    target_id: null,
    details: {
      count: updates.length,
      score_ids: scoreIds,
    },
  });

  if (auditError) {
    logSupabaseError(
      "No se pudo registrar la edición masiva en auditoría",
      auditError,
    );
  }

  return backWith({ ok: "lote_actualizado" });
};

import { getSupabase, logSupabaseError } from "@/lib/supabase";
import type { ScoreDetail, ScoreSearchRow, TagCategory } from "@/lib/types";

export const PAGE_SIZE = 30;

export async function searchScores(input: {
  query: string;
  tagIds: string[];
  page: number;
}): Promise<ScoreSearchRow[]> {
  const query = input.query.trim();
  const { data, error } = await getSupabase().rpc("search_scores", {
    p_query: query || null,
    p_tag_ids: input.tagIds.length > 0 ? input.tagIds : null,
    p_page: input.page,
  });

  if (error) throw error;
  return (data ?? []) as ScoreSearchRow[];
}

export async function getTagCategories(): Promise<TagCategory[]> {
  const { data, error } = await getSupabase()
    .from("tag_categories")
    .select("id,name,slug,display_order,tags(id,name,slug)")
    .order("display_order", { ascending: true })
    .order("name", { ascending: true });

  if (error) {
    logSupabaseError("No se pudieron cargar las categorías", error);
    return [];
  }

  return ((data ?? []) as TagCategory[]).map((category) => ({
    ...category,
    tags: [...(category.tags ?? [])].sort((a, b) =>
      a.name.localeCompare(b.name, "es"),
    ),
  }));
}

export async function getScoreById(id: string): Promise<ScoreDetail | null> {
  const { data, error } = await getSupabase()
    .from("scores")
    .select("id,song_id,display_name,version_label,status,created_at,songs(title,composer)")
    .eq("id", id)
    .maybeSingle();

  if (error) {
    logSupabaseError("No se pudo cargar la partitura", error);
    return null;
  }

  if (!data) return null;

  const row = data as unknown as Omit<ScoreDetail, "songs"> & {
    songs: ScoreDetail["songs"] | ScoreDetail["songs"][];
  };

  return {
    ...row,
    songs: Array.isArray(row.songs) ? (row.songs[0] ?? null) : row.songs,
  };
}

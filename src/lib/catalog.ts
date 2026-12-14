import type { SupabaseClient } from "@supabase/supabase-js";

import { getSupabase, logSupabaseError } from "@/lib/supabase";
import type {
  Collection,
  ScoreDetail,
  ScoreSearchRow,
  Tag,
  TagCategory,
} from "@/lib/types";

export const PAGE_SIZE = 30;
export const INSTRUMENT_CATEGORY_SLUG = "instrumentos";

export async function searchScores(input: {
  query: string;
  tagIds: string[];
  page: number;
  collection?: string | null;
  client?: SupabaseClient;
}): Promise<ScoreSearchRow[]> {
  const query = input.query.trim();
  const collection = input.collection?.trim() ?? "";
  const client = input.client ?? getSupabase();
  const { data, error } = await client.rpc("search_scores", {
    p_query: query || null,
    p_tag_ids: input.tagIds.length > 0 ? input.tagIds : null,
    p_page: input.page,
    p_collection: collection || null,
  });

  if (error) throw error;
  return (data ?? []) as ScoreSearchRow[];
}

export async function getCollections(
  client?: SupabaseClient,
): Promise<Collection[]> {
  const supabase = client ?? getSupabase();
  const { data, error } = await supabase
    .from("collections")
    .select("id,name,slug")
    .order("name", { ascending: true });

  if (error) {
    logSupabaseError("No se pudieron cargar las colecciones", error);
    return [];
  }

  return (data ?? []) as Collection[];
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

export async function getInstrumentTags(): Promise<Tag[]> {
  const { data, error } = await getSupabase()
    .from("tag_categories")
    .select("id,slug,tags(id,name,slug)")
    .eq("slug", INSTRUMENT_CATEGORY_SLUG)
    .maybeSingle();

  if (error) {
    logSupabaseError("No se pudieron cargar los instrumentos", error);
    return [];
  }

  const tags = (data as { tags?: Tag[] } | null)?.tags ?? [];
  return [...tags].sort((a, b) => a.name.localeCompare(b.name, "es"));
}

export async function getScoreById(id: string): Promise<ScoreDetail | null> {
  const { data, error } = await getSupabase()
    .from("scores")
    .select(
      "id,song_id,display_name,version_label,status,created_at,songs(title,composer),score_tags(tags(name,tag_categories(slug)))",
    )
    .eq("id", id)
    .maybeSingle();

  if (error) {
    logSupabaseError("No se pudo cargar la partitura", error);
    return null;
  }

  if (!data) return null;

  type ScoreTagRow = {
    tags: {
      name: string;
      tag_categories: { slug: string } | null;
    } | null;
  };

  type ScoreRow = Omit<ScoreDetail, "songs" | "instruments"> & {
    songs: ScoreDetail["songs"] | ScoreDetail["songs"][];
    score_tags?: ScoreTagRow[] | null;
  };

  const row = data as unknown as ScoreRow;
  const { score_tags, songs, ...rest } = row;

  const instruments = (score_tags ?? [])
    .map((item) => item.tags)
    .filter(
      (tag): tag is NonNullable<ScoreTagRow["tags"]> =>
        tag !== null && tag.tag_categories?.slug === INSTRUMENT_CATEGORY_SLUG,
    )
    .map((tag) => tag.name);

  return {
    ...rest,
    songs: Array.isArray(songs) ? (songs[0] ?? null) : songs,
    instruments,
  };
}

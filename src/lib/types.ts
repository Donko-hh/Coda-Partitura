export type ScoreSearchRow = {
  score_id: string;
  song_id: string;
  song_title: string;
  song_composer: string | null;
  display_name: string;
  version_label: string | null;
  score_status: string;
  created_at: string;
  instrument: string | null;
  can_edit: boolean;
};

export type Tag = {
  id: string;
  name: string;
  slug: string;
};

export type Collection = {
  id: string;
  name: string;
  slug: string;
  parent_id: string | null;
};

export type TagCategory = {
  id: string;
  name: string;
  slug: string;
  display_order: number;
  tags: Tag[];
};

export type ScoreDetail = {
  id: string;
  song_id: string;
  display_name: string;
  version_label: string | null;
  status: string;
  created_at: string;
  songs: {
    title: string;
    composer: string | null;
  } | null;
  instruments: string[];
};

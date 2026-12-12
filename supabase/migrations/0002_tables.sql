-- ============================================================================
-- Coda - Fase 1 - Migracion 0002
-- Tablas, restricciones e indices descritos en la seccion 4 del SPEC.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  role         text not null default 'viewer'
               check (role in ('viewer', 'editor', 'admin')),
  status       text not null default 'active'
               check (status in ('active', 'suspended')),
  display_name text,
  created_at   timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- songs
-- ---------------------------------------------------------------------------
create table if not exists public.songs (
  id         uuid primary key default gen_random_uuid(),
  title      text not null,
  composer   text,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- scores
-- ---------------------------------------------------------------------------
create table if not exists public.scores (
  id            uuid primary key default gen_random_uuid(),
  song_id       uuid not null references public.songs (id) on delete restrict,
  display_name  text not null,
  version_label text,
  status        text not null default 'published'
                check (status in ('published', 'retired')),
  search_text   text not null default '',
  deleted_at    timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- score_files (1:1 con scores)
-- ---------------------------------------------------------------------------
create table if not exists public.score_files (
  score_id          uuid primary key references public.scores (id) on delete cascade,
  r2_key            uuid not null unique,
  sha256            text not null unique,
  size_bytes        bigint not null check (size_bytes > 0),
  original_filename text not null,
  uploaded_by       uuid references public.profiles (id) on delete set null,
  created_at        timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- folders
-- ---------------------------------------------------------------------------
create table if not exists public.folders (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  type       text not null check (type in ('system', 'personal')),
  owner_id   uuid references public.profiles (id) on delete cascade,
  slot       smallint,
  created_at timestamptz not null default now(),
  constraint folders_type_owner_slot_chk check (
    (type = 'personal' and owner_id is not null and slot is not null and slot in (1, 2))
    or
    (type = 'system' and owner_id is null and slot is null)
  )
);

-- Maximo dos carpetas personales por usuario, garantizado por la base.
create unique index if not exists folders_owner_slot_uniq
  on public.folders (owner_id, slot)
  where type = 'personal';

-- ---------------------------------------------------------------------------
-- folder_scores
-- ---------------------------------------------------------------------------
create table if not exists public.folder_scores (
  folder_id uuid not null references public.folders (id) on delete cascade,
  score_id  uuid not null references public.scores (id) on delete cascade,
  position  int not null default 0,
  primary key (folder_id, score_id)
);

-- ---------------------------------------------------------------------------
-- tag_categories
-- ---------------------------------------------------------------------------
create table if not exists public.tag_categories (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  slug          text not null unique,
  display_order int not null default 0
);

-- ---------------------------------------------------------------------------
-- tags
-- ---------------------------------------------------------------------------
create table if not exists public.tags (
  id          uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.tag_categories (id) on delete cascade,
  name        text not null,
  slug        text not null,
  unique (category_id, slug)
);

-- ---------------------------------------------------------------------------
-- score_tags
-- ---------------------------------------------------------------------------
create table if not exists public.score_tags (
  score_id uuid not null references public.scores (id) on delete cascade,
  tag_id   uuid not null references public.tags (id) on delete cascade,
  primary key (score_id, tag_id)
);

-- ---------------------------------------------------------------------------
-- delete_requests
-- ---------------------------------------------------------------------------
create table if not exists public.delete_requests (
  id           uuid primary key default gen_random_uuid(),
  score_id     uuid not null references public.scores (id) on delete cascade,
  requested_by uuid not null references public.profiles (id) on delete cascade,
  reason       text,
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'rejected')),
  reviewed_by  uuid references public.profiles (id) on delete set null,
  reviewed_at  timestamptz,
  created_at   timestamptz not null default now()
);

-- Una sola solicitud pendiente por partitura.
create unique index if not exists delete_requests_pending_uniq
  on public.delete_requests (score_id)
  where status = 'pending';

-- ---------------------------------------------------------------------------
-- audit_logs
-- ---------------------------------------------------------------------------
create table if not exists public.audit_logs (
  id         uuid primary key default gen_random_uuid(),
  actor_id   uuid,
  action     text not null,
  target_id  uuid,
  detail     jsonb,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- download_events
-- ---------------------------------------------------------------------------
create table if not exists public.download_events (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  score_id   uuid not null references public.scores (id) on delete cascade,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Indices de apoyo
-- ---------------------------------------------------------------------------
create index if not exists scores_song_id_idx
  on public.scores (song_id);

create index if not exists folders_owner_id_idx
  on public.folders (owner_id);

create index if not exists folder_scores_score_id_idx
  on public.folder_scores (score_id);

create index if not exists tags_category_id_idx
  on public.tags (category_id);

create index if not exists score_tags_tag_id_idx
  on public.score_tags (tag_id);

create index if not exists download_events_user_created_idx
  on public.download_events (user_id, created_at);

-- Indice de busqueda por trigramas sobre el texto normalizado.
create index if not exists scores_search_text_gin
  on public.scores using gin (search_text extensions.gin_trgm_ops);

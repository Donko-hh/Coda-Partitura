-- ============================================================================
-- Coda - Fase 1 - Migracion 0005
-- RLS en todas las tablas + GRANT SELECT estricto segun la seccion 5 del SPEC.
-- Toda escritura pasa por RPC (migracion 0006).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. RLS activado en todas las tablas, sin excepciones.
-- ---------------------------------------------------------------------------
alter table public.profiles        enable row level security;
alter table public.songs           enable row level security;
alter table public.scores          enable row level security;
alter table public.score_files     enable row level security;
alter table public.folders         enable row level security;
alter table public.folder_scores   enable row level security;
alter table public.tag_categories  enable row level security;
alter table public.tags            enable row level security;
alter table public.score_tags      enable row level security;
alter table public.delete_requests enable row level security;
alter table public.audit_logs      enable row level security;
alter table public.download_events enable row level security;

-- ---------------------------------------------------------------------------
-- 2. Ningun rol de la API escribe directo en ninguna tabla.
-- ---------------------------------------------------------------------------
revoke all on all tables in schema public from anon;
revoke all on all tables in schema public from authenticated;

-- ---------------------------------------------------------------------------
-- 3. SELECT explicito solo donde la tabla de la seccion 5 lo permite.
-- ---------------------------------------------------------------------------
grant select on public.scores         to anon, authenticated;
grant select on public.songs          to anon, authenticated;
grant select on public.tag_categories to anon, authenticated;
grant select on public.tags           to anon, authenticated;
grant select on public.score_tags     to anon, authenticated;
grant select on public.folders        to anon, authenticated;
grant select on public.folder_scores  to anon, authenticated;

grant select on public.profiles        to authenticated;
grant select on public.delete_requests to authenticated;
grant select on public.audit_logs      to authenticated;

-- score_files y download_events NO reciben SELECT: solo via RPC.

-- ---------------------------------------------------------------------------
-- 4. Politicas de lectura
-- ---------------------------------------------------------------------------

-- scores: publicadas y sin deleted_at para todos; el resto solo admin.
drop policy if exists scores_select_public on public.scores;
create policy scores_select_public
  on public.scores
  for select
  to anon, authenticated
  using (status = 'published' and deleted_at is null);

drop policy if exists scores_select_admin on public.scores;
create policy scores_select_admin
  on public.scores
  for select
  to authenticated
  using (private.is_admin());

-- songs: visibles si tienen al menos una partitura visible para quien consulta.
-- La subconsulta hereda la RLS de scores.
drop policy if exists songs_select_visible on public.songs;
create policy songs_select_visible
  on public.songs
  for select
  to anon, authenticated
  using (
    exists (
      select 1
      from public.scores s
      where s.song_id = songs.id
    )
  );

drop policy if exists songs_select_admin on public.songs;
create policy songs_select_admin
  on public.songs
  for select
  to authenticated
  using (private.is_admin());

-- Etiquetas: visibles para todos.
drop policy if exists tag_categories_select_all on public.tag_categories;
create policy tag_categories_select_all
  on public.tag_categories
  for select
  to anon, authenticated
  using (true);

drop policy if exists tags_select_all on public.tags;
create policy tags_select_all
  on public.tags
  for select
  to anon, authenticated
  using (true);

-- score_tags: solo de partituras visibles (la subconsulta hereda RLS de scores).
drop policy if exists score_tags_select_visible on public.score_tags;
create policy score_tags_select_visible
  on public.score_tags
  for select
  to anon, authenticated
  using (
    exists (
      select 1
      from public.scores s
      where s.id = score_tags.score_id
    )
  );

-- folders: system para todos; personal solo dueno activo y admin (lectura).
drop policy if exists folders_select_system on public.folders;
create policy folders_select_system
  on public.folders
  for select
  to anon, authenticated
  using (type = 'system');

drop policy if exists folders_select_personal on public.folders;
create policy folders_select_personal
  on public.folders
  for select
  to authenticated
  using (
    type = 'personal'
    and (
      (owner_id = (select auth.uid()) and private.is_active())
      or private.is_admin()
    )
  );

-- folder_scores: solo si la carpeta y la partitura son visibles.
drop policy if exists folder_scores_select_visible on public.folder_scores;
create policy folder_scores_select_visible
  on public.folder_scores
  for select
  to anon, authenticated
  using (
    exists (
      select 1
      from public.folders f
      where f.id = folder_scores.folder_id
    )
    and exists (
      select 1
      from public.scores s
      where s.id = folder_scores.score_id
    )
  );

-- profiles: la fila propia; admin todas.
drop policy if exists profiles_select_self on public.profiles;
create policy profiles_select_self
  on public.profiles
  for select
  to authenticated
  using (id = (select auth.uid()));

drop policy if exists profiles_select_admin on public.profiles;
create policy profiles_select_admin
  on public.profiles
  for select
  to authenticated
  using (private.is_admin());

-- delete_requests: solicitante las suyas; admin todas.
drop policy if exists delete_requests_select_own on public.delete_requests;
create policy delete_requests_select_own
  on public.delete_requests
  for select
  to authenticated
  using (requested_by = (select auth.uid()));

drop policy if exists delete_requests_select_admin on public.delete_requests;
create policy delete_requests_select_admin
  on public.delete_requests
  for select
  to authenticated
  using (private.is_admin());

-- audit_logs: solo admin.
drop policy if exists audit_logs_select_admin on public.audit_logs;
create policy audit_logs_select_admin
  on public.audit_logs
  for select
  to authenticated
  using (private.is_admin());

-- score_files y download_events: sin politicas y sin GRANT.
-- Quedan inaccesibles incluso para admin; solo los RPC SECURITY DEFINER los usan.

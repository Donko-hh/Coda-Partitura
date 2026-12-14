-- ============================================================================
-- Coda - Migracion 0012
-- Colecciones publicas (repertorios por coro/himnario), filtro por coleccion
-- en el catalogo y CRUD/auditoria de instrumentos.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Colecciones publicas y su tabla de asignacion.
-- ---------------------------------------------------------------------------
create table if not exists public.collections (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  slug       text unique not null,
  created_at timestamptz not null default now()
);

create table if not exists public.collection_scores (
  collection_id uuid not null references public.collections (id) on delete cascade,
  score_id      uuid not null references public.scores (id) on delete cascade,
  primary key (collection_id, score_id)
);

create index if not exists collection_scores_score_id_idx
  on public.collection_scores (score_id);

alter table public.collections enable row level security;
alter table public.collection_scores enable row level security;

-- Lectura publica de colecciones.
revoke all on public.collections from anon, authenticated;
grant select on public.collections to anon, authenticated;
grant insert, update, delete on public.collections to authenticated;

drop policy if exists collections_select_public on public.collections;
create policy collections_select_public
  on public.collections
  for select
  to anon, authenticated
  using (true);

drop policy if exists collections_insert_admin on public.collections;
create policy collections_insert_admin
  on public.collections
  for insert
  to authenticated
  with check (private.is_admin());

drop policy if exists collections_update_admin on public.collections;
create policy collections_update_admin
  on public.collections
  for update
  to authenticated
  using (private.is_admin())
  with check (private.is_admin());

drop policy if exists collections_delete_admin on public.collections;
create policy collections_delete_admin
  on public.collections
  for delete
  to authenticated
  using (private.is_admin());

-- Asignacion: lectura publica solo de partituras visibles; escritura para
-- admin y editor (private.is_editor incluye a admin).
revoke all on public.collection_scores from anon, authenticated;
grant select on public.collection_scores to anon, authenticated;
grant insert, update, delete on public.collection_scores to authenticated;

drop policy if exists collection_scores_select_visible on public.collection_scores;
create policy collection_scores_select_visible
  on public.collection_scores
  for select
  to anon, authenticated
  using (
    exists (
      select 1
      from public.scores s
      where s.id = collection_scores.score_id
    )
  );

drop policy if exists collection_scores_insert_editor on public.collection_scores;
create policy collection_scores_insert_editor
  on public.collection_scores
  for insert
  to authenticated
  with check (
    private.is_editor()
    and exists (
      select 1
      from public.scores s
      where s.id = collection_scores.score_id
    )
  );

drop policy if exists collection_scores_update_editor on public.collection_scores;
create policy collection_scores_update_editor
  on public.collection_scores
  for update
  to authenticated
  using (private.is_editor())
  with check (
    private.is_editor()
    and exists (
      select 1
      from public.scores s
      where s.id = collection_scores.score_id
    )
  );

drop policy if exists collection_scores_delete_editor on public.collection_scores;
create policy collection_scores_delete_editor
  on public.collection_scores
  for delete
  to authenticated
  using (private.is_editor());

-- ---------------------------------------------------------------------------
-- 2. Instrumentos (public.tags): lectura publica y escritura solo admin.
--    El borrado limpia score_tags antes de eliminar la etiqueta.
-- ---------------------------------------------------------------------------
revoke all on public.tags from anon, authenticated;
grant select on public.tags to anon, authenticated;
grant insert, update, delete on public.tags to authenticated;

drop policy if exists tags_select_all on public.tags;
create policy tags_select_all
  on public.tags
  for select
  to anon, authenticated
  using (true);

drop policy if exists tags_insert_admin on public.tags;
create policy tags_insert_admin
  on public.tags
  for insert
  to authenticated
  with check (private.is_admin());

drop policy if exists tags_update_admin on public.tags;
create policy tags_update_admin
  on public.tags
  for update
  to authenticated
  using (private.is_admin())
  with check (private.is_admin());

drop policy if exists tags_delete_admin on public.tags;
create policy tags_delete_admin
  on public.tags
  for delete
  to authenticated
  using (private.is_admin());

create or replace function private.tags_cleanup_instrument()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  delete from public.score_tags st
  where st.tag_id = old.id;

  return old;
end;
$fn$;

drop trigger if exists tags_cleanup_instrument on public.tags;
create trigger tags_cleanup_instrument
  before delete on public.tags
  for each row
  execute function private.tags_cleanup_instrument();

revoke execute on function private.tags_cleanup_instrument() from public;
revoke execute on function private.tags_cleanup_instrument() from anon;
revoke execute on function private.tags_cleanup_instrument() from authenticated;

-- ---------------------------------------------------------------------------
-- 3. Auditoria: collection.* e instrument.*.
-- ---------------------------------------------------------------------------
create or replace function private.audit_collections_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_id   uuid;
  v_name text;
  v_slug text;
  v_act  text;
begin
  if tg_op = 'DELETE' then
    v_id := old.id;
    v_name := old.name;
    v_slug := old.slug;
    v_act := 'collection.deleted';
  else
    v_id := new.id;
    v_name := new.name;
    v_slug := new.slug;
    v_act := case tg_op
      when 'INSERT' then 'collection.created'
      else 'collection.renamed'
    end;
  end if;

  insert into public.audit_logs (actor_id, action, target_type, target_id, details)
  values (
    (select auth.uid()),
    v_act,
    'collection',
    v_id,
    jsonb_build_object('name', v_name, 'slug', v_slug)
  );

  return null;
end;
$fn$;

drop trigger if exists audit_collections_change on public.collections;
create trigger audit_collections_change
  after insert or update or delete on public.collections
  for each row
  execute function private.audit_collections_change();

revoke execute on function private.audit_collections_change() from public;
revoke execute on function private.audit_collections_change() from anon;
revoke execute on function private.audit_collections_change() from authenticated;

create or replace function private.audit_collection_scores_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_collection uuid;
  v_score      uuid;
  v_act        text;
begin
  if tg_op = 'DELETE' then
    v_collection := old.collection_id;
    v_score := old.score_id;
    v_act := 'collection.score_removed';
  else
    v_collection := new.collection_id;
    v_score := new.score_id;
    v_act := 'collection.score_added';
  end if;

  insert into public.audit_logs (actor_id, action, target_type, target_id, details)
  values (
    (select auth.uid()),
    v_act,
    'collection',
    v_collection,
    jsonb_build_object('score_id', v_score)
  );

  return null;
end;
$fn$;

drop trigger if exists audit_collection_scores_change on public.collection_scores;
create trigger audit_collection_scores_change
  after insert or delete on public.collection_scores
  for each row
  execute function private.audit_collection_scores_change();

revoke execute on function private.audit_collection_scores_change() from public;
revoke execute on function private.audit_collection_scores_change() from anon;
revoke execute on function private.audit_collection_scores_change() from authenticated;

create or replace function private.audit_instrument_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_category uuid;
  v_slug     text;
  v_id       uuid;
  v_name     text;
  v_tag_slug text;
  v_act      text;
begin
  if tg_op = 'DELETE' then
    v_category := old.category_id;
    v_id := old.id;
    v_name := old.name;
    v_tag_slug := old.slug;
    v_act := 'instrument.deleted';
  else
    v_category := new.category_id;
    v_id := new.id;
    v_name := new.name;
    v_tag_slug := new.slug;
    v_act := case tg_op
      when 'INSERT' then 'instrument.created'
      else 'instrument.updated'
    end;
  end if;

  select c.slug
    into v_slug
  from public.tag_categories c
  where c.id = v_category;

  if v_slug is distinct from 'instrumentos' then
    return null;
  end if;

  insert into public.audit_logs (actor_id, action, target_type, target_id, details)
  values (
    (select auth.uid()),
    v_act,
    'instrument',
    v_id,
    jsonb_build_object('name', v_name, 'slug', v_tag_slug)
  );

  return null;
end;
$fn$;

drop trigger if exists audit_instrument_change on public.tags;
create trigger audit_instrument_change
  after insert or update or delete on public.tags
  for each row
  execute function private.audit_instrument_change();

revoke execute on function private.audit_instrument_change() from public;
revoke execute on function private.audit_instrument_change() from anon;
revoke execute on function private.audit_instrument_change() from authenticated;

-- ---------------------------------------------------------------------------
-- 4. search_scores: agrega filtro opcional por coleccion (slug o id).
--    Mantiene busqueda por texto, instrumento y orden natural.
-- ---------------------------------------------------------------------------
drop function if exists public.search_scores(text, uuid[], int);
drop function if exists public.search_scores(text, uuid[], int, text);

create function public.search_scores(
  p_query      text   default null,
  p_tag_ids    uuid[] default null,
  p_page       int    default 1,
  p_collection text   default null
)
returns table (
  score_id           uuid,
  song_id            uuid,
  song_title         text,
  song_composer      text,
  display_name       text,
  version_label      text,
  score_status       text,
  created_at         timestamptz,
  instrument         text,
  can_edit           boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_pattern    text;
  v_collection text := nullif(btrim(coalesce(p_collection, '')), '');
  v_offset     int := (greatest(coalesce(p_page, 1), 1) - 1) * 30;
  v_uid        uuid := (select auth.uid());
begin
  if p_query is not null and btrim(p_query) <> '' then
    v_pattern := '%' || private.escape_like(
      lower(extensions.unaccent(btrim(p_query)))
    ) || '%';
  end if;

  return query
  select
    s.id,
    s.song_id,
    so.title,
    so.composer,
    s.display_name,
    s.version_label,
    s.status,
    s.created_at,
    coalesce(
      (
        select string_agg(t.name, ' · ' order by t.name)
        from public.score_tags st
        join public.tags t on t.id = st.tag_id
        join public.tag_categories c on c.id = t.category_id
        where st.score_id = s.id
          and c.slug = 'instrumentos'
      ),
      ''
    ),
    (
      v_uid is not null
      and exists (
        select 1
        from public.profiles p
        where p.id = v_uid
          and p.status = 'active'
          and (
            p.role = 'admin'
            or (
              p.role = 'editor'
              and exists (
                select 1
                from public.score_files sf
                where sf.score_id = s.id
                  and sf.uploaded_by = v_uid
              )
            )
          )
      )
    )
  from public.scores s
  join public.songs so on so.id = s.song_id
  where s.status = 'published'
    and s.deleted_at is null
    and (v_pattern is null or s.search_text like v_pattern)
    and (
      coalesce(array_length(p_tag_ids, 1), 0) = 0
      or not exists (
        select 1
        from (
          select t.category_id
          from public.tags t
          where t.id = any (p_tag_ids)
          group by t.category_id
        ) cats
        where not exists (
          select 1
          from public.score_tags st
          join public.tags t2 on t2.id = st.tag_id
          where st.score_id = s.id
            and t2.category_id = cats.category_id
            and st.tag_id = any (p_tag_ids)
        )
      )
    )
    and (
      v_collection is null
      or exists (
        select 1
        from public.collection_scores cs
        join public.collections c on c.id = cs.collection_id
        where cs.score_id = s.id
          and (c.slug = v_collection or c.id::text = v_collection)
      )
    )
  order by private.natural_sort_key(s.display_name), s.display_name, s.id
  limit 30
  offset v_offset;
end;
$fn$;

revoke execute on function public.search_scores(text, uuid[], int, text) from public, anon;
grant execute on function public.search_scores(text, uuid[], int, text) to anon, authenticated;

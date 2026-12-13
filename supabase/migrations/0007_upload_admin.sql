-- ============================================================================
-- Coda - Migracion 0007
-- Subida, reemplazo de PDF y edicion desde el panel.
-- El PDF vive en el bucket privado "partituras" de Supabase Storage; la base
-- solo guarda su UUID (columna r2_key) y metadatos.
-- ============================================================================

-- Categoria por defecto para etiquetas nuevas creadas desde la subida/edicion.
insert into public.tag_categories (name, slug, display_order)
values ('General', 'general', 100)
on conflict (slug) do nothing;

-- ---------------------------------------------------------------------------
-- Slug interno para nombres de etiquetas.
-- ---------------------------------------------------------------------------
create or replace function private.slugify(p_text text)
returns text
language sql
immutable
set search_path = ''
as $fn$
  select trim(
    both '-' from regexp_replace(
      lower(extensions.unaccent(btrim(coalesce(p_text, '')))),
      '[^a-z0-9]+',
      '-',
      'g'
    )
  );
$fn$;

revoke execute on function private.slugify(text) from public;
revoke execute on function private.slugify(text) from anon;
revoke execute on function private.slugify(text) from authenticated;

-- ---------------------------------------------------------------------------
-- Resuelve (o crea) una etiqueta y la asocia a una partitura.
-- ---------------------------------------------------------------------------
create or replace function private.attach_tag(
  p_score_id    uuid,
  p_category_id uuid,
  p_name        text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_slug text;
  v_tag  uuid;
begin
  if v_name = '' then
    return;
  end if;

  v_slug := private.slugify(v_name);
  if v_slug = '' then
    raise exception 'invalid_tag_name' using errcode = '22023';
  end if;

  insert into public.tags (category_id, name, slug)
  values (p_category_id, v_name, v_slug)
  on conflict (category_id, slug) do nothing;

  select t.id
    into v_tag
  from public.tags t
  where t.category_id = p_category_id
    and t.slug = v_slug;

  insert into public.score_tags (score_id, tag_id)
  values (p_score_id, v_tag)
  on conflict do nothing;
end;
$fn$;

revoke execute on function private.attach_tag(uuid, uuid, text) from public;
revoke execute on function private.attach_tag(uuid, uuid, text) from anon;
revoke execute on function private.attach_tag(uuid, uuid, text) from authenticated;

-- ---------------------------------------------------------------------------
-- create_score_with_tags: igual que create_score pero acepta etiquetas nuevas.
-- ---------------------------------------------------------------------------
create or replace function public.create_score_with_tags(
  p_song_title        text,
  p_composer          text,
  p_display_name      text,
  p_version_label     text,
  p_r2_key            uuid,
  p_sha256            text,
  p_size_bytes        bigint,
  p_original_filename text,
  p_tag_ids           uuid[]  default '{}',
  p_new_tags          text[]  default '{}',
  p_new_tag_category  uuid    default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid      uuid := (select auth.uid());
  v_score_id uuid;
  v_category uuid;
  v_name     text;
begin
  if v_uid is null or not private.is_editor() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  v_score_id := public.create_score(
    p_song_title,
    p_composer,
    p_display_name,
    p_version_label,
    p_r2_key,
    p_sha256,
    p_size_bytes,
    p_original_filename,
    coalesce(p_tag_ids, '{}')
  );

  if coalesce(array_length(p_new_tags, 1), 0) > 0 then
    if p_new_tag_category is not null then
      select c.id into v_category
      from public.tag_categories c
      where c.id = p_new_tag_category;

      if not found then
        raise exception 'tag_category_not_found' using errcode = 'P0002';
      end if;
    else
      select c.id into v_category
      from public.tag_categories c
      where c.slug = 'general';
    end if;

    if v_category is null then
      raise exception 'tag_category_not_found' using errcode = 'P0002';
    end if;

    foreach v_name in array p_new_tags loop
      perform private.attach_tag(v_score_id, v_category, v_name);
    end loop;
  end if;

  return v_score_id;
end;
$fn$;

revoke execute on function public.create_score_with_tags(text, text, text, text, uuid, text, bigint, text, uuid[], text[], uuid) from public, anon;
grant execute on function public.create_score_with_tags(text, text, text, text, uuid, text, bigint, text, uuid[], text[], uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- update_score_with_tags: edita display_name, version_label y etiquetas.
-- Editor solo sus partituras; admin todas.
-- ---------------------------------------------------------------------------
create or replace function public.update_score_with_tags(
  p_score_id         uuid,
  p_display_name     text,
  p_version_label    text,
  p_tag_ids          uuid[] default null,
  p_new_tags         text[] default '{}',
  p_new_tag_category uuid   default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid      uuid := (select auth.uid());
  v_admin    boolean;
  v_uploader uuid;
  v_category uuid;
  v_name     text;
begin
  if v_uid is null or not private.is_editor() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  v_admin := private.is_admin();

  if p_display_name is null or btrim(p_display_name) = '' then
    raise exception 'invalid_display_name' using errcode = '22023';
  end if;

  select sf.uploaded_by
    into v_uploader
  from public.score_files sf
  where sf.score_id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if not v_admin and v_uploader is distinct from v_uid then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  update public.scores
     set display_name  = btrim(p_display_name),
         version_label = nullif(btrim(p_version_label), '')
   where id = p_score_id;

  if p_tag_ids is not null then
    delete from public.score_tags st where st.score_id = p_score_id;

    insert into public.score_tags (score_id, tag_id)
    select p_score_id, t.id
    from public.tags t
    where t.id = any (p_tag_ids)
    on conflict do nothing;
  end if;

  if coalesce(array_length(p_new_tags, 1), 0) > 0 then
    if p_new_tag_category is not null then
      select c.id into v_category
      from public.tag_categories c
      where c.id = p_new_tag_category;

      if not found then
        raise exception 'tag_category_not_found' using errcode = 'P0002';
      end if;
    else
      select c.id into v_category
      from public.tag_categories c
      where c.slug = 'general';
    end if;

    if v_category is null then
      raise exception 'tag_category_not_found' using errcode = 'P0002';
    end if;

    foreach v_name in array p_new_tags loop
      perform private.attach_tag(p_score_id, v_category, v_name);
    end loop;
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'update_score',
    p_score_id,
    jsonb_build_object('display_name', btrim(p_display_name))
  );
end;
$fn$;

revoke execute on function public.update_score_with_tags(uuid, text, text, uuid[], text[], uuid) from public, anon;
grant execute on function public.update_score_with_tags(uuid, text, text, uuid[], text[], uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- replace_score_file: reemplaza el PDF de una partitura. Devuelve la clave
-- anterior para que el Worker borre el objeto de Storage.
-- ---------------------------------------------------------------------------
create or replace function public.replace_score_file(
  p_score_id          uuid,
  p_r2_key            uuid,
  p_sha256            text,
  p_size_bytes        bigint,
  p_original_filename text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid      uuid := (select auth.uid());
  v_admin    boolean;
  v_uploader uuid;
  v_old_key  uuid;
begin
  if v_uid is null or not private.is_editor() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_r2_key is null or p_sha256 is null
     or p_size_bytes is null or p_size_bytes <= 0
     or p_original_filename is null or btrim(p_original_filename) = '' then
    raise exception 'invalid_file' using errcode = '22023';
  end if;

  v_admin := private.is_admin();

  select sf.uploaded_by, sf.r2_key
    into v_uploader, v_old_key
  from public.score_files sf
  where sf.score_id = p_score_id
  for update;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if not v_admin and v_uploader is distinct from v_uid then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if exists (
    select 1
    from public.score_files sf
    where sf.sha256 = p_sha256
      and sf.score_id <> p_score_id
  ) then
    raise exception 'duplicate_sha256' using errcode = '23505';
  end if;

  if exists (
    select 1
    from public.score_files sf
    where sf.r2_key = p_r2_key
      and sf.score_id <> p_score_id
  ) then
    raise exception 'duplicate_r2_key' using errcode = '23505';
  end if;

  update public.score_files
     set r2_key            = p_r2_key,
         sha256            = p_sha256,
         size_bytes        = p_size_bytes,
         original_filename = p_original_filename,
         created_at        = now()
   where score_id = p_score_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'replace_score_file',
    p_score_id,
    jsonb_build_object('sha256', p_sha256, 'size_bytes', p_size_bytes)
  );

  return v_old_key;
end;
$fn$;

revoke execute on function public.replace_score_file(uuid, uuid, text, bigint, text) from public, anon;
grant execute on function public.replace_score_file(uuid, uuid, text, bigint, text) to authenticated;

-- ---------------------------------------------------------------------------
-- get_score_for_edit: metadatos para el formulario de edicion.
-- No devuelve r2_key.
-- ---------------------------------------------------------------------------
create or replace function public.get_score_for_edit(p_score_id uuid)
returns table (
  score_id          uuid,
  song_id           uuid,
  display_name      text,
  version_label      text,
  score_status       text,
  deleted_at         timestamptz,
  score_created_at   timestamptz,
  song_title         text,
  song_composer      text,
  original_filename  text,
  size_bytes         bigint,
  sha256             text,
  uploaded_by        uuid,
  uploaded_at        timestamptz,
  tag_ids            uuid[]
)
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_uid      uuid := (select auth.uid());
  v_admin    boolean;
  v_uploader uuid;
  v_score    public.scores%rowtype;
  v_song     public.songs%rowtype;
  v_file     public.score_files%rowtype;
begin
  if v_uid is null or not private.is_editor() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  v_admin := private.is_admin();

  select * into v_score from public.scores s where s.id = p_score_id;
  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  select * into v_file from public.score_files sf where sf.score_id = p_score_id;
  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if not v_admin and v_file.uploaded_by is distinct from v_uid then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select * into v_song from public.songs so where so.id = v_score.song_id;

  return query
  select
    v_score.id,
    v_score.song_id,
    v_score.display_name,
    v_score.version_label,
    v_score.status,
    v_score.deleted_at,
    v_score.created_at,
    v_song.title,
    v_song.composer,
    v_file.original_filename,
    v_file.size_bytes,
    v_file.sha256,
    v_file.uploaded_by,
    v_file.created_at,
    coalesce(
      array(
        select st.tag_id
        from public.score_tags st
        where st.score_id = p_score_id
        order by st.tag_id
      ),
      '{}'::uuid[]
    );
end;
$fn$;

revoke execute on function public.get_score_for_edit(uuid) from public, anon;
grant execute on function public.get_score_for_edit(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- can_edit_score: para mostrar el boton Editar en la ficha publica.
-- ---------------------------------------------------------------------------
create or replace function public.can_edit_score(p_score_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select exists (
    select 1
    from public.score_files sf
    where sf.score_id = p_score_id
      and private.is_editor()
      and (
        private.is_admin()
        or sf.uploaded_by = (select auth.uid())
      )
  );
$fn$;

revoke execute on function public.can_edit_score(uuid) from public, anon;
grant execute on function public.can_edit_score(uuid) to authenticated;

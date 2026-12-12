-- ============================================================================
-- Coda - Fase 1 - Migracion 0006
-- Funciones RPC. Toda escritura pasa por aqui.
-- Patron: SECURITY DEFINER, search_path = '', validar uid/estado/rol,
-- revocar EXECUTE a PUBLIC y anon antes de conceder.
-- ============================================================================

-- ===========================================================================
-- Cualquier cuenta activa (y anonimo solo para busqueda)
-- ===========================================================================

-- ---------------------------------------------------------------------------
-- search_scores: busqueda publica. Solo publicadas y no borradas.
-- Normaliza igual que search_text, escapa % y _ y pagina de a 30.
-- Filtros: OR dentro de una categoria, AND entre categorias.
-- ---------------------------------------------------------------------------
create or replace function public.search_scores(
  p_query   text   default null,
  p_tag_ids uuid[] default null,
  p_page    int    default 1
)
returns table (
  score_id           uuid,
  song_id            uuid,
  song_title         text,
  song_composer      text,
  display_name       text,
  version_label      text,
  score_status       text,
  created_at         timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_pattern text;
  v_offset  int := (greatest(coalesce(p_page, 1), 1) - 1) * 30;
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
    s.created_at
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
  order by s.created_at desc, s.id
  limit 30
  offset v_offset;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- get_file_for_download: valida cuenta activa, visibilidad, limite 100/hora,
-- registra el evento y devuelve la clave de R2.
-- ---------------------------------------------------------------------------
create or replace function public.get_file_for_download(p_score_id uuid)
returns table (
  r2_key            uuid,
  original_filename text,
  display_name      text
)
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid          uuid := (select auth.uid());
  v_status       text;
  v_deleted_at   timestamptz;
  v_display_name text;
  v_count        int;
  v_file_count   int;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select s.status, s.deleted_at, s.display_name
    into v_status, v_deleted_at, v_display_name
  from public.scores s
  where s.id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if v_deleted_at is not null then
    if not private.is_admin() then
      raise exception 'score_not_found' using errcode = 'P0002';
    end if;
  elsif v_status <> 'published' and not private.is_admin() then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  select count(*)
    into v_file_count
  from public.score_files sf
  where sf.score_id = p_score_id;

  if v_file_count = 0 then
    raise exception 'file_not_found' using errcode = 'P0002';
  end if;

  select count(*)
    into v_count
  from public.download_events e
  where e.user_id = v_uid
    and e.created_at > now() - interval '1 hour';

  if v_count >= 100 then
    raise exception 'rate_limit_exceeded' using errcode = 'P0001';
  end if;

  insert into public.download_events (user_id, score_id)
  values (v_uid, p_score_id);

  return query
  select sf.r2_key, sf.original_filename, v_display_name
  from public.score_files sf
  where sf.score_id = p_score_id;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- create_folder: toma el primer slot libre (1 o 2). El indice unico garantiza
-- el maximo ante solicitudes simultaneas.
-- ---------------------------------------------------------------------------
create or replace function public.create_folder(p_name text)
returns table (
  folder_id uuid,
  slot      smallint
)
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid   uuid := (select auth.uid());
  v_slot  smallint;
  v_id    uuid;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = '' then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  select gs.s
    into v_slot
  from generate_series(1, 2) as gs(s)
  where not exists (
    select 1
    from public.folders f
    where f.type = 'personal'
      and f.owner_id = v_uid
      and f.slot = gs.s
  )
  order by gs.s
  limit 1;

  if v_slot is null then
    raise exception 'folder_limit_reached' using errcode = 'P0001';
  end if;

  insert into public.folders (name, type, owner_id, slot)
  values (btrim(p_name), 'personal', v_uid, v_slot)
  returning id into v_id;

  return query select v_id, v_slot;

exception
  when unique_violation then
    raise exception 'folder_limit_reached' using errcode = 'P0001';
end;
$fn$;

-- ---------------------------------------------------------------------------
-- rename_folder: solo una carpeta personal propia.
-- ---------------------------------------------------------------------------
create or replace function public.rename_folder(p_folder_id uuid, p_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid    uuid := (select auth.uid());
  v_owner  uuid;
  v_type   text;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = '' then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  select f.owner_id, f.type
    into v_owner, v_type
  from public.folders f
  where f.id = p_folder_id;

  if not found then
    raise exception 'folder_not_found' using errcode = 'P0002';
  end if;

  if v_type <> 'personal' or v_owner <> v_uid then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  update public.folders
     set name = btrim(p_name)
   where id = p_folder_id;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- delete_folder: solo una carpeta personal propia. Nunca borra partituras.
-- ---------------------------------------------------------------------------
create or replace function public.delete_folder(p_folder_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid   uuid := (select auth.uid());
  v_owner uuid;
  v_type  text;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select f.owner_id, f.type
    into v_owner, v_type
  from public.folders f
  where f.id = p_folder_id;

  if not found then
    raise exception 'folder_not_found' using errcode = 'P0002';
  end if;

  if v_type <> 'personal' or v_owner <> v_uid then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  delete from public.folders where id = p_folder_id;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- add_to_folder: carpeta personal propia o, si es del sistema, admin.
-- La partitura debe ser visible para quien consulta (admin ve todo).
-- ---------------------------------------------------------------------------
create or replace function public.add_to_folder(
  p_folder_id uuid,
  p_score_id  uuid,
  p_position  int default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid     uuid := (select auth.uid());
  v_owner   uuid;
  v_type    text;
  v_status  text;
  v_deleted timestamptz;
  v_pos     int;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select f.owner_id, f.type
    into v_owner, v_type
  from public.folders f
  where f.id = p_folder_id;

  if not found then
    raise exception 'folder_not_found' using errcode = 'P0002';
  end if;

  if v_type = 'personal' then
    if v_owner <> v_uid then
      raise exception 'not_authorized' using errcode = '42501';
    end if;
  else
    if not private.is_admin() then
      raise exception 'not_authorized' using errcode = '42501';
    end if;
  end if;

  select s.status, s.deleted_at
    into v_status, v_deleted
  from public.scores s
  where s.id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if (v_deleted is not null or v_status <> 'published') and not private.is_admin() then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  v_pos := p_position;
  if v_pos is null then
    select coalesce(max(fs.position), 0) + 1
      into v_pos
    from public.folder_scores fs
    where fs.folder_id = p_folder_id;
  end if;

  insert into public.folder_scores (folder_id, score_id, position)
  values (p_folder_id, p_score_id, v_pos)
  on conflict (folder_id, score_id)
  do update set position = excluded.position;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- remove_from_folder
-- ---------------------------------------------------------------------------
create or replace function public.remove_from_folder(
  p_folder_id uuid,
  p_score_id  uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid   uuid := (select auth.uid());
  v_owner uuid;
  v_type  text;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select f.owner_id, f.type
    into v_owner, v_type
  from public.folders f
  where f.id = p_folder_id;

  if not found then
    raise exception 'folder_not_found' using errcode = 'P0002';
  end if;

  if v_type = 'personal' then
    if v_owner <> v_uid then
      raise exception 'not_authorized' using errcode = '42501';
    end if;
  else
    if not private.is_admin() then
      raise exception 'not_authorized' using errcode = '42501';
    end if;
  end if;

  delete from public.folder_scores fs
  where fs.folder_id = p_folder_id
    and fs.score_id = p_score_id;
end;
$fn$;

-- ===========================================================================
-- Editor y admin
-- ===========================================================================

-- ---------------------------------------------------------------------------
-- create_score: crea obra si hace falta, partitura, archivo y etiquetas
-- en una sola transaccion.
-- ---------------------------------------------------------------------------
create or replace function public.create_score(
  p_song_title        text,
  p_composer          text,
  p_display_name      text,
  p_version_label     text,
  p_r2_key            uuid,
  p_sha256            text,
  p_size_bytes        bigint,
  p_original_filename text,
  p_tag_ids           uuid[] default '{}'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid       uuid := (select auth.uid());
  v_song_id   uuid;
  v_score_id  uuid;
  v_existing  uuid;
begin
  if v_uid is null or not private.is_editor() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_song_title is null or btrim(p_song_title) = '' then
    raise exception 'invalid_song_title' using errcode = '22023';
  end if;

  if p_display_name is null or btrim(p_display_name) = '' then
    raise exception 'invalid_display_name' using errcode = '22023';
  end if;

  if p_r2_key is null or p_sha256 is null
     or p_size_bytes is null or p_size_bytes <= 0
     or p_original_filename is null or btrim(p_original_filename) = '' then
    raise exception 'invalid_file' using errcode = '22023';
  end if;

  select sf.score_id
    into v_existing
  from public.score_files sf
  where sf.sha256 = p_sha256;

  if found then
    raise exception 'duplicate_sha256'
      using errcode = '23505', detail = v_existing::text;
  end if;

  select sf.score_id
    into v_existing
  from public.score_files sf
  where sf.r2_key = p_r2_key;

  if found then
    raise exception 'duplicate_r2_key' using errcode = '23505';
  end if;

  select s.id
    into v_song_id
  from public.songs s
  where lower(extensions.unaccent(s.title))
          = lower(extensions.unaccent(btrim(p_song_title)))
    and coalesce(lower(extensions.unaccent(s.composer)), '')
          = coalesce(lower(extensions.unaccent(p_composer)), '')
  order by s.created_at
  limit 1;

  if v_song_id is null then
    insert into public.songs (title, composer, created_by)
    values (btrim(p_song_title), nullif(btrim(p_composer), ''), v_uid)
    returning id into v_song_id;
  end if;

  insert into public.scores (song_id, display_name, version_label)
  values (v_song_id, btrim(p_display_name), nullif(btrim(p_version_label), ''))
  returning id into v_score_id;

  insert into public.score_files (
    score_id, r2_key, sha256, size_bytes, original_filename, uploaded_by
  )
  values (
    v_score_id, p_r2_key, p_sha256, p_size_bytes, p_original_filename, v_uid
  );

  if coalesce(array_length(p_tag_ids, 1), 0) > 0 then
    insert into public.score_tags (score_id, tag_id)
    select v_score_id, t.id
    from public.tags t
    where t.id = any (p_tag_ids)
    on conflict do nothing;
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'create_score',
    v_score_id,
    jsonb_build_object('song_id', v_song_id, 'display_name', btrim(p_display_name))
  );

  return v_score_id;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- update_score: editor solo las propias; admin todas.
-- ---------------------------------------------------------------------------
create or replace function public.update_score(
  p_score_id     uuid,
  p_display_name text,
  p_version_label text,
  p_tag_ids      uuid[] default null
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

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'update_score',
    p_score_id,
    jsonb_build_object('display_name', btrim(p_display_name))
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- request_delete: editor/admin solicita borrado de una partitura.
-- ---------------------------------------------------------------------------
create or replace function public.request_delete(
  p_score_id uuid,
  p_reason   text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
  v_id  uuid;
begin
  if v_uid is null or not private.is_editor() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if not exists (select 1 from public.scores s where s.id = p_score_id) then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  insert into public.delete_requests (score_id, requested_by, reason)
  values (p_score_id, v_uid, nullif(btrim(p_reason), ''))
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'request_delete',
    p_score_id,
    jsonb_build_object('request_id', v_id)
  );

  return v_id;
exception
  when unique_violation then
    raise exception 'pending_request_exists' using errcode = '23505';
end;
$fn$;

-- ===========================================================================
-- Solo admin
-- ===========================================================================

create or replace function public.retire(p_score_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  update public.scores
     set status = 'retired'
   where id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'retire', p_score_id);
end;
$fn$;

create or replace function public.restore(p_score_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  update public.scores
     set status = 'published'
   where id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'restore', p_score_id);
end;
$fn$;

create or replace function public.soft_delete(p_score_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  update public.scores
     set deleted_at = coalesce(deleted_at, now())
   where id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'soft_delete', p_score_id);
end;
$fn$;

-- purge: solo partituras ya borradas. Devuelve la r2_key para que el Worker
-- elimine el objeto de R2. Elimina filas en cascada.
create or replace function public.purge(p_score_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid     uuid := (select auth.uid());
  v_deleted timestamptz;
  v_r2      uuid;
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select s.deleted_at
    into v_deleted
  from public.scores s
  where s.id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if v_deleted is null then
    raise exception 'score_not_deleted' using errcode = 'P0001';
  end if;

  select sf.r2_key
    into v_r2
  from public.score_files sf
  where sf.score_id = p_score_id;

  delete from public.scores where id = p_score_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'purge',
    p_score_id,
    jsonb_build_object('r2_key', v_r2)
  );

  return v_r2;
end;
$fn$;

create or replace function public.review_delete_request(
  p_request_id uuid,
  p_approve    boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid    uuid := (select auth.uid());
  v_score  uuid;
  v_status text;
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  select dr.score_id, dr.status
    into v_score, v_status
  from public.delete_requests dr
  where dr.id = p_request_id
  for update;

  if not found then
    raise exception 'request_not_found' using errcode = 'P0002';
  end if;

  if v_status <> 'pending' then
    raise exception 'request_not_pending' using errcode = 'P0001';
  end if;

  update public.delete_requests
     set status      = case when p_approve then 'approved' else 'rejected' end,
         reviewed_by = v_uid,
         reviewed_at = now()
   where id = p_request_id;

  if p_approve then
    update public.scores
       set deleted_at = coalesce(deleted_at, now())
     where id = v_score;
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'review_delete_request',
    p_request_id,
    jsonb_build_object('score_id', v_score, 'approved', p_approve)
  );
end;
$fn$;

create or replace function public.update_song(
  p_song_id  uuid,
  p_title    text,
  p_composer text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_title is null or btrim(p_title) = '' then
    raise exception 'invalid_song_title' using errcode = '22023';
  end if;

  update public.songs
     set title    = btrim(p_title),
         composer = nullif(btrim(p_composer), '')
   where id = p_song_id;

  if not found then
    raise exception 'song_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'update_song',
    p_song_id,
    jsonb_build_object('title', btrim(p_title))
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Carpetas del sistema
-- ---------------------------------------------------------------------------
create or replace function public.create_system_folder(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
  v_id  uuid;
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = '' then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  insert into public.folders (name, type)
  values (btrim(p_name), 'system')
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (v_uid, 'create_system_folder', v_id, jsonb_build_object('name', btrim(p_name)));

  return v_id;
end;
$fn$;

create or replace function public.rename_system_folder(p_folder_id uuid, p_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = '' then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  update public.folders
     set name = btrim(p_name)
   where id = p_folder_id
     and type = 'system';

  if not found then
    raise exception 'folder_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (v_uid, 'rename_system_folder', p_folder_id, jsonb_build_object('name', btrim(p_name)));
end;
$fn$;

create or replace function public.delete_system_folder(p_folder_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  delete from public.folders
  where id = p_folder_id
    and type = 'system';

  if not found then
    raise exception 'folder_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'delete_system_folder', p_folder_id);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Etiquetas
-- ---------------------------------------------------------------------------
create or replace function public.create_tag_category(
  p_name          text,
  p_slug          text,
  p_display_order int default 0
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
  v_id  uuid;
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = ''
     or p_slug is null or btrim(p_slug) = '' then
    raise exception 'invalid_tag_category' using errcode = '22023';
  end if;

  insert into public.tag_categories (name, slug, display_order)
  values (btrim(p_name), btrim(p_slug), coalesce(p_display_order, 0))
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (v_uid, 'create_tag_category', v_id, jsonb_build_object('slug', btrim(p_slug)));

  return v_id;
end;
$fn$;

create or replace function public.update_tag_category(
  p_category_id   uuid,
  p_name          text,
  p_slug          text,
  p_display_order int
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = ''
     or p_slug is null or btrim(p_slug) = '' then
    raise exception 'invalid_tag_category' using errcode = '22023';
  end if;

  update public.tag_categories
     set name          = btrim(p_name),
         slug          = btrim(p_slug),
         display_order = coalesce(p_display_order, 0)
   where id = p_category_id;

  if not found then
    raise exception 'tag_category_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'update_tag_category', p_category_id);
end;
$fn$;

create or replace function public.delete_tag_category(p_category_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  delete from public.tag_categories where id = p_category_id;

  if not found then
    raise exception 'tag_category_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'delete_tag_category', p_category_id);
end;
$fn$;

create or replace function public.create_tag(
  p_category_id uuid,
  p_name        text,
  p_slug        text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
  v_id  uuid;
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = ''
     or p_slug is null or btrim(p_slug) = '' then
    raise exception 'invalid_tag' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.tag_categories c where c.id = p_category_id
  ) then
    raise exception 'tag_category_not_found' using errcode = 'P0002';
  end if;

  insert into public.tags (category_id, name, slug)
  values (p_category_id, btrim(p_name), btrim(p_slug))
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (v_uid, 'create_tag', v_id, jsonb_build_object('slug', btrim(p_slug)));

  return v_id;
end;
$fn$;

create or replace function public.update_tag(
  p_tag_id      uuid,
  p_category_id uuid,
  p_name        text,
  p_slug        text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = ''
     or p_slug is null or btrim(p_slug) = '' then
    raise exception 'invalid_tag' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.tag_categories c where c.id = p_category_id
  ) then
    raise exception 'tag_category_not_found' using errcode = 'P0002';
  end if;

  update public.tags
     set category_id = p_category_id,
         name        = btrim(p_name),
         slug        = btrim(p_slug)
   where id = p_tag_id;

  if not found then
    raise exception 'tag_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'update_tag', p_tag_id);
end;
$fn$;

create or replace function public.delete_tag(p_tag_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  delete from public.tags where id = p_tag_id;

  if not found then
    raise exception 'tag_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id)
  values (v_uid, 'delete_tag', p_tag_id);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Roles y estados. El admin no puede quitarse el rol ni suspenderse a si mismo.
-- ---------------------------------------------------------------------------
create or replace function public.update_user_role(
  p_user_id uuid,
  p_role    text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_role is null or p_role not in ('viewer', 'editor', 'admin') then
    raise exception 'invalid_role' using errcode = '22023';
  end if;

  if p_user_id = v_uid and p_role <> 'admin' then
    raise exception 'cannot_change_own_role' using errcode = 'P0001';
  end if;

  update public.profiles
     set role = p_role
   where id = p_user_id;

  if not found then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (v_uid, 'update_user_role', p_user_id, jsonb_build_object('role', p_role));
end;
$fn$;

create or replace function public.update_user_status(
  p_user_id uuid,
  p_status  text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_status is null or p_status not in ('active', 'suspended') then
    raise exception 'invalid_status' using errcode = '22023';
  end if;

  if p_user_id = v_uid and p_status = 'suspended' then
    raise exception 'cannot_suspend_self' using errcode = 'P0001';
  end if;

  update public.profiles
     set status = p_status
   where id = p_user_id;

  if not found then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (v_uid, 'update_user_status', p_user_id, jsonb_build_object('status', p_status));
end;
$fn$;

-- ---------------------------------------------------------------------------
-- admin_list_scores: incluye retiradas, borradas y quien subio.
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_scores(
  p_limit  int default 100,
  p_offset int default 0
)
returns table (
  score_id          uuid,
  song_id           uuid,
  song_title         text,
  song_composer      text,
  display_name       text,
  version_label      text,
  score_status       text,
  deleted_at         timestamptz,
  created_at         timestamptz,
  updated_at         timestamptz,
  uploaded_by        uuid,
  uploaded_by_name   text,
  size_bytes         bigint,
  original_filename  text
)
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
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
    s.deleted_at,
    s.created_at,
    s.updated_at,
    sf.uploaded_by,
    p.display_name,
    sf.size_bytes,
    sf.original_filename
  from public.scores s
  join public.songs so on so.id = s.song_id
  left join public.score_files sf on sf.score_id = s.id
  left join public.profiles p on p.id = sf.uploaded_by
  order by s.created_at desc, s.id
  limit greatest(coalesce(p_limit, 100), 1)
  offset greatest(coalesce(p_offset, 0), 0);
end;
$fn$;

-- ===========================================================================
-- Permisos EXECUTE
-- ===========================================================================

revoke execute on function public.search_scores(text, uuid[], int) from public, anon;
grant execute on function public.search_scores(text, uuid[], int) to anon, authenticated;

revoke execute on function public.get_file_for_download(uuid) from public, anon;
grant execute on function public.get_file_for_download(uuid) to authenticated;

revoke execute on function public.create_folder(text) from public, anon;
grant execute on function public.create_folder(text) to authenticated;

revoke execute on function public.rename_folder(uuid, text) from public, anon;
grant execute on function public.rename_folder(uuid, text) to authenticated;

revoke execute on function public.delete_folder(uuid) from public, anon;
grant execute on function public.delete_folder(uuid) to authenticated;

revoke execute on function public.add_to_folder(uuid, uuid, int) from public, anon;
grant execute on function public.add_to_folder(uuid, uuid, int) to authenticated;

revoke execute on function public.remove_from_folder(uuid, uuid) from public, anon;
grant execute on function public.remove_from_folder(uuid, uuid) to authenticated;

revoke execute on function public.create_score(text, text, text, text, uuid, text, bigint, text, uuid[]) from public, anon;
grant execute on function public.create_score(text, text, text, text, uuid, text, bigint, text, uuid[]) to authenticated;

revoke execute on function public.update_score(uuid, text, text, uuid[]) from public, anon;
grant execute on function public.update_score(uuid, text, text, uuid[]) to authenticated;

revoke execute on function public.request_delete(uuid, text) from public, anon;
grant execute on function public.request_delete(uuid, text) to authenticated;

revoke execute on function public.retire(uuid) from public, anon;
grant execute on function public.retire(uuid) to authenticated;

revoke execute on function public.restore(uuid) from public, anon;
grant execute on function public.restore(uuid) to authenticated;

revoke execute on function public.soft_delete(uuid) from public, anon;
grant execute on function public.soft_delete(uuid) to authenticated;

revoke execute on function public.purge(uuid) from public, anon;
grant execute on function public.purge(uuid) to authenticated;

revoke execute on function public.review_delete_request(uuid, boolean) from public, anon;
grant execute on function public.review_delete_request(uuid, boolean) to authenticated;

revoke execute on function public.update_song(uuid, text, text) from public, anon;
grant execute on function public.update_song(uuid, text, text) to authenticated;

revoke execute on function public.create_system_folder(text) from public, anon;
grant execute on function public.create_system_folder(text) to authenticated;

revoke execute on function public.rename_system_folder(uuid, text) from public, anon;
grant execute on function public.rename_system_folder(uuid, text) to authenticated;

revoke execute on function public.delete_system_folder(uuid) from public, anon;
grant execute on function public.delete_system_folder(uuid) to authenticated;

revoke execute on function public.create_tag_category(text, text, int) from public, anon;
grant execute on function public.create_tag_category(text, text, int) to authenticated;

revoke execute on function public.update_tag_category(uuid, text, text, int) from public, anon;
grant execute on function public.update_tag_category(uuid, text, text, int) to authenticated;

revoke execute on function public.delete_tag_category(uuid) from public, anon;
grant execute on function public.delete_tag_category(uuid) to authenticated;

revoke execute on function public.create_tag(uuid, text, text) from public, anon;
grant execute on function public.create_tag(uuid, text, text) to authenticated;

revoke execute on function public.update_tag(uuid, uuid, text, text) from public, anon;
grant execute on function public.update_tag(uuid, uuid, text, text) to authenticated;

revoke execute on function public.delete_tag(uuid) from public, anon;
grant execute on function public.delete_tag(uuid) to authenticated;

revoke execute on function public.update_user_role(uuid, text) from public, anon;
grant execute on function public.update_user_role(uuid, text) to authenticated;

revoke execute on function public.update_user_status(uuid, text) from public, anon;
grant execute on function public.update_user_status(uuid, text) to authenticated;

revoke execute on function public.admin_list_scores(int, int) from public, anon;
grant execute on function public.admin_list_scores(int, int) to authenticated;

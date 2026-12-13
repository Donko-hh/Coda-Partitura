-- ============================================================================
-- Coda - Migracion 0009
-- PDF publico sin sesion, multiples instrumentos por partitura y limpieza del
-- tag "Otro / General".
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Elimina "Otro / General" (slug otro-general). Las partituras que solo
--    tenian ese tag quedan sin instrumentos y se muestran como "—".
-- ---------------------------------------------------------------------------
delete from public.score_tags st
using public.tags t
join public.tag_categories c on c.id = t.category_id
where st.tag_id = t.id
  and c.slug = 'instrumentos'
  and t.slug = 'otro-general';

delete from public.tags t
using public.tag_categories c
where t.category_id = c.id
  and c.slug = 'instrumentos'
  and t.slug = 'otro-general';

-- ---------------------------------------------------------------------------
-- 2. get_file_for_download: accesible para anonimos.
--    - Solo exige que la partitura exista, este publicada y no borrada.
--    - Admin conserva acceso a retiradas/borradas.
--    - El limite de 100 aperturas por hora se mantiene por usuario con sesion.
--    - Los anonimos no generan download_events (user_id es NOT NULL), pero el
--      bucket sigue privado y solo se sirve por el proxy de service role.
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
  v_admin        boolean := false;
  v_status       text;
  v_deleted_at   timestamptz;
  v_display_name text;
  v_count        int;
  v_file_count   int;
begin
  if v_uid is not null then
    select exists (
      select 1
      from public.profiles p
      where p.id = v_uid
        and p.status = 'active'
        and p.role = 'admin'
    )
    into v_admin;
  end if;

  select s.status, s.deleted_at, s.display_name
    into v_status, v_deleted_at, v_display_name
  from public.scores s
  where s.id = p_score_id;

  if not found then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  if v_deleted_at is not null then
    if not v_admin then
      raise exception 'score_not_found' using errcode = 'P0002';
    end if;
  elsif v_status <> 'published' and not v_admin then
    raise exception 'score_not_found' using errcode = 'P0002';
  end if;

  select count(*)
    into v_file_count
  from public.score_files sf
  where sf.score_id = p_score_id;

  if v_file_count = 0 then
    raise exception 'file_not_found' using errcode = 'P0002';
  end if;

  if v_uid is not null
     and exists (select 1 from public.profiles p where p.id = v_uid) then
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
  end if;

  return query
  select sf.r2_key, sf.original_filename, v_display_name
  from public.score_files sf
  where sf.score_id = p_score_id;
end;
$fn$;

revoke execute on function public.get_file_for_download(uuid) from public;
grant execute on function public.get_file_for_download(uuid) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. search_scores: devuelve todos los instrumentos separados por "·" y un
--    indicador can_edit (admin o editor dueno) para el enlace Editar.
--    Cambia el tipo de retorno, por eso se elimina antes de recrear.
-- ---------------------------------------------------------------------------
drop function if exists public.search_scores(text, uuid[], int);

create function public.search_scores(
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
  v_pattern text;
  v_offset  int := (greatest(coalesce(p_page, 1), 1) - 1) * 30;
  v_uid     uuid := (select auth.uid());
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
  order by private.natural_sort_key(s.display_name), s.display_name, s.id
  limit 30
  offset v_offset;
end;
$fn$;

revoke execute on function public.search_scores(text, uuid[], int) from public, anon;
grant execute on function public.search_scores(text, uuid[], int) to anon, authenticated;

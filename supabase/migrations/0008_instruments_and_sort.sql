-- ============================================================================
-- Coda - Migracion 0008
-- Catalogo exclusivo de instrumentos + orden natural por nombre.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Categoria unica de instrumentos y su lista base.
-- ---------------------------------------------------------------------------
insert into public.tag_categories (name, slug, display_order)
values ('Instrumentos', 'instrumentos', 0)
on conflict (slug) do update set name = excluded.name;

insert into public.tags (category_id, name, slug)
select c.id, v.name, private.slugify(v.name)
from public.tag_categories c
cross join (
  values
    ('Guitarra'),
    ('Bajo'),
    ('Piano / Teclado'),
    ('Batería / Percusión'),
    ('Violín'),
    ('Flauta'),
    ('Saxofón'),
    ('Trompeta'),
    ('Acordeón'),
    ('Mandolina'),
    ('Ukelele'),
    ('Otro / General')
) as v(name)
where c.slug = 'instrumentos'
on conflict (category_id, slug) do nothing;

-- Quita cualquier categoria/etiqueta de voces heredada del catalogo anterior.
delete from public.tag_categories
where slug in ('voces', 'voz', 'voice', 'voices');

-- ---------------------------------------------------------------------------
-- Clave de orden natural: "1, 2, 10" y "A-Z". Los bloques numericos se
-- rellenan para que la comparacion de texto ordene como numeros.
-- ---------------------------------------------------------------------------
create or replace function private.natural_sort_key(p_text text)
returns text
language sql
immutable
set search_path = ''
as $fn$
  select coalesce(
    string_agg(
      case
        when m.parts[1] ~ '^[0-9]+$' then lpad(m.parts[1], 12, '0')
        else m.parts[1]
      end,
      '' order by m.ord
    ),
    ''
  )
  from regexp_matches(
    lower(extensions.unaccent(coalesce(p_text, ''))),
    '([0-9]+|[^0-9]+)',
    'g'
  ) with ordinality as m(parts, ord);
$fn$;

revoke execute on function private.natural_sort_key(text) from public;
revoke execute on function private.natural_sort_key(text) from anon;
revoke execute on function private.natural_sort_key(text) from authenticated;

-- ---------------------------------------------------------------------------
-- search_scores: agrega el instrumento y ordena por nombre natural.
-- Cambia el tipo de retorno, por eso se elimina antes de recrear.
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
  instrument         text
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
    s.created_at,
    coalesce(
      (
        select string_agg(t.name, ', ' order by t.name)
        from public.score_tags st
        join public.tags t on t.id = st.tag_id
        join public.tag_categories c on c.id = t.category_id
        where st.score_id = s.id
          and c.slug = 'instrumentos'
      ),
      ''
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

-- ---------------------------------------------------------------------------
-- admin_list_scores: agrega instrumento/etiqueta de instrumento y orden natural.
-- ---------------------------------------------------------------------------
drop function if exists public.admin_list_scores(int, int);

create function public.admin_list_scores(
  p_limit  int default 100,
  p_offset int default 0
)
returns table (
  score_id          uuid,
  song_id           uuid,
  song_title        text,
  song_composer     text,
  display_name      text,
  version_label     text,
  score_status      text,
  deleted_at        timestamptz,
  created_at        timestamptz,
  updated_at        timestamptz,
  uploaded_by       uuid,
  uploaded_by_name  text,
  size_bytes        bigint,
  original_filename text,
  instrument        text,
  instrument_tag_id uuid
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
    sf.original_filename,
    coalesce(
      (
        select string_agg(t.name, ', ' order by t.name)
        from public.score_tags st
        join public.tags t on t.id = st.tag_id
        join public.tag_categories c on c.id = t.category_id
        where st.score_id = s.id
          and c.slug = 'instrumentos'
      ),
      ''
    ),
    (
      select st.tag_id
      from public.score_tags st
      join public.tags t on t.id = st.tag_id
      join public.tag_categories c on c.id = t.category_id
      where st.score_id = s.id
        and c.slug = 'instrumentos'
      order by t.name
      limit 1
    )
  from public.scores s
  join public.songs so on so.id = s.song_id
  left join public.score_files sf on sf.score_id = s.id
  left join public.profiles p on p.id = sf.uploaded_by
  order by private.natural_sort_key(s.display_name), s.display_name, s.id
  limit greatest(coalesce(p_limit, 100), 1)
  offset greatest(coalesce(p_offset, 0), 0);
end;
$fn$;

revoke execute on function public.admin_list_scores(int, int) from public, anon;
grant execute on function public.admin_list_scores(int, int) to authenticated;

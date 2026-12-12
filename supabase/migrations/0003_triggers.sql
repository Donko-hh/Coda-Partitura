-- ============================================================================
-- Coda - Fase 1 - Migracion 0003
-- Triggers: perfil automatico, busqueda normalizada y updated_at.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- updated_at en scores
-- ---------------------------------------------------------------------------
create or replace function private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $fn$
begin
  new.updated_at := now();
  return new;
end;
$fn$;

drop trigger if exists scores_set_updated_at on public.scores;
create trigger scores_set_updated_at
  before update on public.scores
  for each row
  execute function private.set_updated_at();

-- ---------------------------------------------------------------------------
-- search_text de scores
-- lower(unaccent(display_name + version_label + titulo + compositor))
-- ---------------------------------------------------------------------------
create or replace function private.scores_set_search_text()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_title    text;
  v_composer text;
begin
  select s.title, s.composer
    into v_title, v_composer
  from public.songs s
  where s.id = new.song_id;

  new.search_text := lower(
    extensions.unaccent(
      concat_ws(' ', new.display_name, new.version_label, v_title, v_composer)
    )
  );

  return new;
end;
$fn$;

drop trigger if exists scores_set_search_text on public.scores;
create trigger scores_set_search_text
  before insert or update of display_name, version_label, song_id
  on public.scores
  for each row
  execute function private.scores_set_search_text();

-- ---------------------------------------------------------------------------
-- Cuando cambia el titulo/compositor de una obra, refrescar sus partituras.
-- ---------------------------------------------------------------------------
create or replace function private.songs_refresh_scores_search()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  update public.scores s
     set search_text = lower(
           extensions.unaccent(
             concat_ws(' ', s.display_name, s.version_label, new.title, new.composer)
           )
         )
   where s.song_id = new.id;

  return new;
end;
$fn$;

drop trigger if exists songs_refresh_scores_search on public.songs;
create trigger songs_refresh_scores_search
  after update of title, composer
  on public.songs
  for each row
  execute function private.songs_refresh_scores_search();

-- ---------------------------------------------------------------------------
-- Perfil automatico al crear un usuario en auth.users
-- ---------------------------------------------------------------------------
create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.email)
  )
  on conflict (id) do nothing;

  return new;
end;
$fn$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row
  execute function private.handle_new_user();

-- Los triggers no se invocan directamente: cerramos EXECUTE.
revoke execute on function private.set_updated_at() from public;
revoke execute on function private.set_updated_at() from anon;
revoke execute on function private.set_updated_at() from authenticated;

revoke execute on function private.scores_set_search_text() from public;
revoke execute on function private.scores_set_search_text() from anon;
revoke execute on function private.scores_set_search_text() from authenticated;

revoke execute on function private.songs_refresh_scores_search() from public;
revoke execute on function private.songs_refresh_scores_search() from anon;
revoke execute on function private.songs_refresh_scores_search() from authenticated;

revoke execute on function private.handle_new_user() from public;
revoke execute on function private.handle_new_user() from anon;
revoke execute on function private.handle_new_user() from authenticated;

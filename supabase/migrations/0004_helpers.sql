-- ============================================================================
-- Coda - Fase 1 - Migracion 0004
-- Helpers internos. SECURITY DEFINER + search_path vacio.
-- El rol nunca se lee del JWT: se lee siempre de public.profiles.
-- ============================================================================

create or replace function private.is_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.status = 'active'
  );
$fn$;

create or replace function private.is_editor()
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.status = 'active'
      and p.role in ('editor', 'admin')
  );
$fn$;

create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.status = 'active'
      and p.role = 'admin'
  );
$fn$;

-- Escapa comodines de LIKE para que el termino de busqueda sea literal.
create or replace function private.escape_like(p_text text)
returns text
language sql
immutable
set search_path = ''
as $fn$
  select replace(
           replace(
             replace(coalesce(p_text, ''), E'\\', E'\\\\'),
             '%', E'\\%'
           ),
           '_', E'\\_'
         );
$fn$;

-- Nadie debe ejecutar los helpers por API salvo lo estrictamente necesario.
revoke execute on function private.is_active() from public;
revoke execute on function private.is_active() from anon;
grant execute on function private.is_active() to authenticated;

revoke execute on function private.is_editor() from public;
revoke execute on function private.is_editor() from anon;
grant execute on function private.is_editor() to authenticated;

revoke execute on function private.is_admin() from public;
revoke execute on function private.is_admin() from anon;
grant execute on function private.is_admin() to authenticated;

revoke execute on function private.escape_like(text) from public;
revoke execute on function private.escape_like(text) from anon;
revoke execute on function private.escape_like(text) from authenticated;

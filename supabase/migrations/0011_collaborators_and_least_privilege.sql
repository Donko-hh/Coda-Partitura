-- ============================================================================
-- Coda - Migracion 0011
-- Colaboradores publicos y refuerzo de minimo privilegio.
--
-- - Tabla public.collaborators con lectura publica y escritura solo admin.
-- - RLS activo en todas las tablas publicas.
-- - profiles: ningun rol de API escribe directamente (solo RPC admin).
-- - audit_logs: lectura exclusiva para admin, sin escritura de cliente.
-- - RPCs: REVOKE ALL FROM PUBLIC y EXECUTE solo para anon/authenticated segun
--   corresponda. service_role conserva sus privilegios internos.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Colaboradores
-- ---------------------------------------------------------------------------
create table if not exists public.collaborators (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  church     text not null,
  created_at timestamptz not null default now()
);

alter table public.collaborators enable row level security;

drop policy if exists collaborators_select_public on public.collaborators;
create policy collaborators_select_public
  on public.collaborators
  for select
  to anon, authenticated
  using (true);

drop policy if exists collaborators_insert_admin on public.collaborators;
create policy collaborators_insert_admin
  on public.collaborators
  for insert
  to authenticated
  with check (private.is_admin());

drop policy if exists collaborators_update_admin on public.collaborators;
create policy collaborators_update_admin
  on public.collaborators
  for update
  to authenticated
  using (private.is_admin())
  with check (private.is_admin());

drop policy if exists collaborators_delete_admin on public.collaborators;
create policy collaborators_delete_admin
  on public.collaborators
  for delete
  to authenticated
  using (private.is_admin());

-- Lectura para todos; escritura directa solo para authenticated y, por RLS,
-- exclusivamente si el perfil activo tiene rol admin.
revoke all on public.collaborators from anon, authenticated;
grant select on public.collaborators to anon, authenticated;
grant insert, update, delete on public.collaborators to authenticated;

create index if not exists collaborators_created_at_idx
  on public.collaborators (created_at desc);

-- ---------------------------------------------------------------------------
-- 2. RLS activo en todas las tablas publicas, sin excepciones.
-- ---------------------------------------------------------------------------
do $$
declare
  t record;
begin
  for t in
    select tablename
    from pg_tables
    where schemaname = 'public'
  loop
    execute format('alter table public.%I enable row level security', t.tablename);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 3. profiles: nadie de la API modifica role/status directamente.
--    Los cambios pasan por update_user_role / update_user_status, que exigen
--    admin activo en el servidor.
-- ---------------------------------------------------------------------------
revoke insert, update, delete, truncate, references, trigger
  on public.profiles
  from anon, authenticated;

drop policy if exists profiles_insert_self on public.profiles;
drop policy if exists profiles_update_self on public.profiles;
drop policy if exists profiles_delete_self on public.profiles;

-- ---------------------------------------------------------------------------
-- 4. audit_logs: lectura solo admin, escritura solo interna/servidor.
-- ---------------------------------------------------------------------------
revoke all on public.audit_logs from anon, authenticated;
grant select on public.audit_logs to authenticated;

drop policy if exists audit_logs_select_admin on public.audit_logs;
create policy audit_logs_select_admin
  on public.audit_logs
  for select
  to authenticated
  using (private.is_admin());

-- No debe existir ninguna politica de escritura para roles de API.
drop policy if exists audit_logs_insert_admin on public.audit_logs;
drop policy if exists audit_logs_update_admin on public.audit_logs;
drop policy if exists audit_logs_delete_admin on public.audit_logs;

-- ---------------------------------------------------------------------------
-- 5. RPCs: revoca EXECUTE de PUBLIC/anon/authenticated y concede solo lo
--    estrictamente necesario.
--    - anon: busqueda publica y apertura de PDF publico.
--    - authenticated: resto de RPCs (cada una vuelve a validar sesion/rol).
--    - service_role: conserva sus privilegios para tareas internas.
-- ---------------------------------------------------------------------------
do $$
declare
  fn record;
begin
  for fn in
    select p.oid, p.proname
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
  loop
    execute format(
      'revoke all on function %s from public, anon, authenticated',
      fn.oid::regprocedure
    );

    if fn.proname in ('search_scores', 'get_file_for_download') then
      execute format(
        'grant execute on function %s to anon, authenticated',
        fn.oid::regprocedure
      );
    else
      execute format(
        'grant execute on function %s to authenticated',
        fn.oid::regprocedure
      );
    end if;
  end loop;
end $$;

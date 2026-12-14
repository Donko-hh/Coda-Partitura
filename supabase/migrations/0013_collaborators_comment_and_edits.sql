-- ============================================================================
-- Coda - Migracion 0013
-- Comentario opcional en colaboradores, edicion de colaboradores e
-- instrumentos desde /admin y auditoria de colaboradores.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Comentario opcional del colaborador.
-- ---------------------------------------------------------------------------
alter table public.collaborators
  add column if not exists comment text;

-- ---------------------------------------------------------------------------
-- 2. RLS de colaboradores: lectura publica, escritura solo admin.
--    Se recrean las politicas para garantizar que UPDATE quede restringido.
-- ---------------------------------------------------------------------------
alter table public.collaborators enable row level security;

revoke all on public.collaborators from anon, authenticated;
grant select on public.collaborators to anon, authenticated;
grant insert, update, delete on public.collaborators to authenticated;

do $$
declare
  p record;
begin
  for p in
    select policyname
    from pg_policies
    where schemaname = 'public'
      and tablename = 'collaborators'
  loop
    execute format('drop policy if exists %I on public.collaborators', p.policyname);
  end loop;
end;
$$;

create policy collaborators_select_public
  on public.collaborators
  for select
  to anon, authenticated
  using (true);

create policy collaborators_insert_admin
  on public.collaborators
  for insert
  to authenticated
  with check (private.is_admin());

create policy collaborators_update_admin
  on public.collaborators
  for update
  to authenticated
  using (private.is_admin())
  with check (private.is_admin());

create policy collaborators_delete_admin
  on public.collaborators
  for delete
  to authenticated
  using (private.is_admin());

-- ---------------------------------------------------------------------------
-- 3. RLS de etiquetas (instrumentos): lectura publica, escritura solo admin.
--    Se recrean las politicas para confirmar que INSERT/UPDATE/DELETE son
--    exclusivos de administradores.
-- ---------------------------------------------------------------------------
alter table public.tags enable row level security;

revoke all on public.tags from anon, authenticated;
grant select on public.tags to anon, authenticated;
grant insert, update, delete on public.tags to authenticated;

do $$
declare
  p record;
begin
  for p in
    select policyname
    from pg_policies
    where schemaname = 'public'
      and tablename = 'tags'
  loop
    execute format('drop policy if exists %I on public.tags', p.policyname);
  end loop;
end;
$$;

create policy tags_select_all
  on public.tags
  for select
  to anon, authenticated
  using (true);

create policy tags_insert_admin
  on public.tags
  for insert
  to authenticated
  with check (private.is_admin());

create policy tags_update_admin
  on public.tags
  for update
  to authenticated
  using (private.is_admin())
  with check (private.is_admin());

create policy tags_delete_admin
  on public.tags
  for delete
  to authenticated
  using (private.is_admin());

-- ---------------------------------------------------------------------------
-- 4. Auditoria: collaborator.updated.
-- ---------------------------------------------------------------------------
create or replace function private.audit_collaborator_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  insert into public.audit_logs (actor_id, action, target_type, target_id, details)
  values (
    (select auth.uid()),
    'collaborator.updated',
    'collaborator',
    new.id,
    jsonb_build_object(
      'name', new.name,
      'church', new.church,
      'comment', new.comment
    )
  );

  return null;
end;
$fn$;

drop trigger if exists audit_collaborator_update on public.collaborators;
create trigger audit_collaborator_update
  after update on public.collaborators
  for each row
  execute function private.audit_collaborator_update();

revoke execute on function private.audit_collaborator_update() from public;
revoke execute on function private.audit_collaborator_update() from anon;
revoke execute on function private.audit_collaborator_update() from authenticated;

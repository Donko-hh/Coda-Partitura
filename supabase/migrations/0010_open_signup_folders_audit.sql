-- ============================================================================
-- Coda - Migracion 0010
-- Registro abierto, carpetas personales sin limite artificial y trazabilidad
-- legible para administradores.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Registro abierto
--    Cualquier alta en auth.users crea un perfil activo con rol base "viewer".
--    Solo editor y admin pueden subir/editar partituras (helpers existentes).
-- ---------------------------------------------------------------------------
create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  insert into public.profiles (id, role, status, display_name)
  values (
    new.id,
    'viewer',
    'active',
    coalesce(
      nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''),
      nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
      new.email
    )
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

revoke execute on function private.handle_new_user() from public;
revoke execute on function private.handle_new_user() from anon;
revoke execute on function private.handle_new_user() from authenticated;

-- ---------------------------------------------------------------------------
-- 2. Carpetas personales
--    Se elimina el limite fijo de dos carpetas. El slot sigue siendo unico por
--    usuario para que las creaciones simultaneas no colisionen.
-- ---------------------------------------------------------------------------
alter table public.folders
  drop constraint if exists folders_type_owner_slot_chk;

alter table public.folders
  add constraint folders_type_owner_slot_chk check (
    (type = 'personal' and owner_id is not null and slot is not null and slot > 0)
    or
    (type = 'system' and owner_id is null and slot is null)
  );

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
  v_uid  uuid := (select auth.uid());
  v_slot smallint;
  v_id   uuid;
  v_try  int;
begin
  if v_uid is null or not private.is_active() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  if p_name is null or btrim(p_name) = '' then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  for v_try in 1..5 loop
    select coalesce(max(f.slot), 0) + 1
      into v_slot
    from public.folders f
    where f.type = 'personal'
      and f.owner_id = v_uid;

    begin
      insert into public.folders (name, type, owner_id, slot)
      values (btrim(p_name), 'personal', v_uid, v_slot)
      returning id into v_id;

      return query select v_id, v_slot;
      return;
    exception
      when unique_violation then
        v_slot := null;
    end;
  end loop;

  raise exception 'folder_conflict' using errcode = 'P0001';
end;
$fn$;

revoke execute on function public.create_folder(text) from public, anon;
grant execute on function public.create_folder(text) to authenticated;

-- RLS de escritura directa: cada usuario solo puede tocar sus carpetas.
drop policy if exists folders_insert_own on public.folders;
create policy folders_insert_own
  on public.folders
  for insert
  to authenticated
  with check (
    type = 'personal'
    and owner_id = (select auth.uid())
    and slot is not null
    and slot > 0
    and private.is_active()
  );

drop policy if exists folders_update_own on public.folders;
create policy folders_update_own
  on public.folders
  for update
  to authenticated
  using (
    type = 'personal'
    and owner_id = (select auth.uid())
    and private.is_active()
  )
  with check (
    type = 'personal'
    and owner_id = (select auth.uid())
    and slot is not null
    and slot > 0
    and private.is_active()
  );

drop policy if exists folders_delete_own on public.folders;
create policy folders_delete_own
  on public.folders
  for delete
  to authenticated
  using (
    type = 'personal'
    and owner_id = (select auth.uid())
    and private.is_active()
  );

grant insert, update, delete on public.folders to authenticated;

-- Cada usuario solo gestiona partituras dentro de sus propias carpetas y solo
-- puede anadir partituras visibles para el (RLS de scores).
drop policy if exists folder_scores_insert_own on public.folder_scores;
create policy folder_scores_insert_own
  on public.folder_scores
  for insert
  to authenticated
  with check (
    exists (
      select 1
      from public.folders f
      where f.id = folder_scores.folder_id
        and f.type = 'personal'
        and f.owner_id = (select auth.uid())
        and private.is_active()
    )
    and exists (
      select 1
      from public.scores s
      where s.id = folder_scores.score_id
    )
  );

drop policy if exists folder_scores_update_own on public.folder_scores;
create policy folder_scores_update_own
  on public.folder_scores
  for update
  to authenticated
  using (
    exists (
      select 1
      from public.folders f
      where f.id = folder_scores.folder_id
        and f.type = 'personal'
        and f.owner_id = (select auth.uid())
        and private.is_active()
    )
  )
  with check (
    exists (
      select 1
      from public.folders f
      where f.id = folder_scores.folder_id
        and f.type = 'personal'
        and f.owner_id = (select auth.uid())
        and private.is_active()
    )
    and exists (
      select 1
      from public.scores s
      where s.id = folder_scores.score_id
    )
  );

drop policy if exists folder_scores_delete_own on public.folder_scores;
create policy folder_scores_delete_own
  on public.folder_scores
  for delete
  to authenticated
  using (
    exists (
      select 1
      from public.folders f
      where f.id = folder_scores.folder_id
        and f.type = 'personal'
        and f.owner_id = (select auth.uid())
        and private.is_active()
    )
  );

grant insert, update, delete on public.folder_scores to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Trazabilidad
--    Se normaliza audit_logs para que la UI pueda mostrar actor, tipo, detalle
--    y fecha sin depender de auth.users desde el navegador.
-- ---------------------------------------------------------------------------
alter table public.audit_logs
  add column if not exists actor_email text;

alter table public.audit_logs
  add column if not exists target_type text;

alter table public.audit_logs
  add column if not exists details jsonb;

update public.audit_logs
set details = detail
where details is null
  and detail is not null;

update public.audit_logs a
set actor_email = u.email
from auth.users u
where a.actor_email is null
  and a.actor_id = u.id;

-- Normaliza los eventos historicos al vocabulario nuevo.
update public.audit_logs
set
  action = case action
    when 'create_score' then 'score.uploaded'
    when 'update_score' then 'score.updated'
    when 'replace_score_file' then 'score.updated'
    when 'soft_delete' then 'score.deleted'
    when 'purge' then 'score.deleted'
    when 'update_user_role' then 'user.role_changed'
    else action
  end,
  target_type = case action
    when 'create_score' then 'score'
    when 'update_score' then 'score'
    when 'replace_score_file' then 'score'
    when 'soft_delete' then 'score'
    when 'purge' then 'score'
    when 'update_user_role' then 'user'
    else target_type
  end
where action in (
  'create_score',
  'update_score',
  'replace_score_file',
  'soft_delete',
  'purge',
  'update_user_role'
);

-- Los RPC existentes siguen insertando con su vocabulario interno; este trigger
-- completa actor_email/target_type y traduce la accion sin tocarlos uno a uno.
create or replace function private.audit_logs_prepare()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_email text;
begin
  if new.actor_email is null and new.actor_id is not null then
    select u.email
      into v_email
    from auth.users u
    where u.id = new.actor_id;

    new.actor_email := v_email;
  end if;

  new.action := case new.action
    when 'create_score' then 'score.uploaded'
    when 'update_score' then 'score.updated'
    when 'replace_score_file' then 'score.updated'
    when 'soft_delete' then 'score.deleted'
    when 'purge' then 'score.deleted'
    when 'update_user_role' then 'user.role_changed'
    else new.action
  end;

  if new.target_type is null then
    new.target_type := case new.action
      when 'score.uploaded' then 'score'
      when 'score.updated' then 'score'
      when 'score.deleted' then 'score'
      when 'user.role_changed' then 'user'
      else null
    end;
  end if;

  if new.details is null and new.detail is not null then
    new.details := new.detail;
  end if;

  return new;
end;
$fn$;

drop trigger if exists audit_logs_prepare on public.audit_logs;
create trigger audit_logs_prepare
  before insert on public.audit_logs
  for each row
  execute function private.audit_logs_prepare();

revoke execute on function private.audit_logs_prepare() from public;
revoke execute on function private.audit_logs_prepare() from anon;
revoke execute on function private.audit_logs_prepare() from authenticated;

create index if not exists audit_logs_created_at_idx
  on public.audit_logs (created_at desc);

-- RLS: solo admin puede leer. Ningun rol de API escribe directamente.
drop policy if exists audit_logs_select_admin on public.audit_logs;
create policy audit_logs_select_admin
  on public.audit_logs
  for select
  to authenticated
  using (private.is_admin());

revoke insert, update, delete on public.audit_logs from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. RPC del panel de administracion
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_users()
returns table (
  user_id      uuid,
  email        text,
  role         text,
  status       text,
  display_name text,
  created_at   timestamptz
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
    p.id,
    u.email::text,
    p.role,
    p.status,
    p.display_name,
    p.created_at
  from public.profiles p
  left join auth.users u on u.id = p.id
  order by p.created_at desc, p.id;
end;
$fn$;

revoke execute on function public.admin_list_users() from public, anon;
grant execute on function public.admin_list_users() to authenticated;

create or replace function public.admin_list_audit_logs(p_limit int default 100)
returns table (
  id           uuid,
  actor_id     uuid,
  actor_email  text,
  action       text,
  target_type  text,
  target_id    uuid,
  details      jsonb,
  created_at   timestamptz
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
    a.id,
    a.actor_id,
    a.actor_email,
    a.action,
    a.target_type,
    a.target_id,
    a.details,
    a.created_at
  from public.audit_logs a
  order by a.created_at desc, a.id
  limit greatest(least(coalesce(p_limit, 100), 500), 1);
end;
$fn$;

revoke execute on function public.admin_list_audit_logs(int) from public, anon;
grant execute on function public.admin_list_audit_logs(int) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. update_user_role: guarda rol anterior y nuevo. El trigger de audit_logs
--    lo publica como user.role_changed.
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
  v_uid      uuid := (select auth.uid());
  v_old_role text;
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

  select p.role
    into v_old_role
  from public.profiles p
  where p.id = p_user_id;

  if not found then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  update public.profiles
     set role = p_role
   where id = p_user_id;

  insert into public.audit_logs (actor_id, action, target_id, detail)
  values (
    v_uid,
    'update_user_role',
    p_user_id,
    jsonb_build_object('old_role', v_old_role, 'new_role', p_role)
  );
end;
$fn$;

revoke execute on function public.update_user_role(uuid, text) from public, anon;
grant execute on function public.update_user_role(uuid, text) to authenticated;

-- ============================================================================
-- Coda - Fase 1 - Pruebas pgTAP
-- Se ejecuta desde el SQL Editor de Supabase Cloud con:
--   select * from extensions.runtests('tests'::name, '^test');
--
-- runtests() crea una subtransaccion por prueba y la revierte, por lo que
-- los usuarios y datos de prueba NO quedan guardados en la base.
-- runtests() tambien ejecuta tests.setup() automaticamente antes de cada
-- prueba; las funciones test_* lo llaman otra vez para poder ejecutarse sueltas.
-- ============================================================================

create extension if not exists pgtap with schema extensions;

create schema if not exists tests;

-- ---------------------------------------------------------------------------
-- Identificadores fijos de prueba
-- ---------------------------------------------------------------------------
create or replace function tests.viewer_id() returns uuid
language sql immutable as $fn$ select '11111111-1111-1111-1111-111111111111'::uuid $fn$;

create or replace function tests.editor_id() returns uuid
language sql immutable as $fn$ select '22222222-2222-2222-2222-222222222222'::uuid $fn$;

create or replace function tests.admin_id() returns uuid
language sql immutable as $fn$ select '33333333-3333-3333-3333-333333333333'::uuid $fn$;

create or replace function tests.suspended_id() returns uuid
language sql immutable as $fn$ select '44444444-4444-4444-4444-444444444444'::uuid $fn$;

create or replace function tests.anon_claims() returns text
language sql immutable as $fn$ select '{"role":"anon"}'::text $fn$;

create or replace function tests.viewer_claims() returns text
language sql immutable
as $fn$
  select json_build_object('sub', tests.viewer_id()::text, 'role', 'authenticated')::text;
$fn$;

create or replace function tests.editor_claims() returns text
language sql immutable
as $fn$
  select json_build_object('sub', tests.editor_id()::text, 'role', 'authenticated')::text;
$fn$;

create or replace function tests.admin_claims() returns text
language sql immutable
as $fn$
  select json_build_object('sub', tests.admin_id()::text, 'role', 'authenticated')::text;
$fn$;

create or replace function tests.suspended_claims() returns text
language sql immutable
as $fn$
  select json_build_object('sub', tests.suspended_id()::text, 'role', 'authenticated')::text;
$fn$;

-- ---------------------------------------------------------------------------
-- Listas de ids de prueba. Se usan para que las cuentas no dependan de si el
-- proyecto ya tiene otros usuarios, partituras o carpetas reales.
-- ---------------------------------------------------------------------------
create or replace function tests.score_array() returns text
language sql immutable
as $fn$
  select $ids$ARRAY[
    'b0000000-0000-0000-0000-000000000001'::uuid,
    'b0000000-0000-0000-0000-000000000002'::uuid,
    'b0000000-0000-0000-0000-000000000003'::uuid,
    'b0000000-0000-0000-0000-000000000004'::uuid,
    'b0000000-0000-0000-0000-000000000005'::uuid
  ]$ids$;
$fn$;

create or replace function tests.song_array() returns text
language sql immutable
as $fn$
  select $ids$ARRAY[
    'a0000000-0000-0000-0000-000000000001'::uuid,
    'a0000000-0000-0000-0000-000000000002'::uuid,
    'a0000000-0000-0000-0000-000000000003'::uuid
  ]$ids$;
$fn$;

create or replace function tests.folder_array() returns text
language sql immutable
as $fn$
  select $ids$ARRAY[
    'c0000000-0000-0000-0000-000000000001'::uuid,
    'c0000000-0000-0000-0000-000000000011'::uuid,
    'c0000000-0000-0000-0000-000000000021'::uuid
  ]$ids$;
$fn$;

create or replace function tests.profile_array() returns text
language sql immutable
as $fn$
  select $ids$ARRAY[
    '11111111-1111-1111-1111-111111111111'::uuid,
    '22222222-2222-2222-2222-222222222222'::uuid,
    '33333333-3333-3333-3333-333333333333'::uuid,
    '44444444-4444-4444-4444-444444444444'::uuid
  ]$ids$;
$fn$;

create or replace function tests.tag_array() returns text
language sql immutable
as $fn$
  select $ids$ARRAY[
    'd0000000-0000-0000-0000-000000000011'::uuid
  ]$ids$;
$fn$;

create or replace function tests.category_array() returns text
language sql immutable
as $fn$
  select $ids$ARRAY[
    'd0000000-0000-0000-0000-000000000001'::uuid
  ]$ids$;
$fn$;

-- ---------------------------------------------------------------------------
-- Helpers de ejecucion como rol. Devuelven el SQLSTATE de la operacion.
-- ---------------------------------------------------------------------------
create or replace function tests.set_claims(p_claims text)
returns void
language plpgsql
as $fn$
begin
  perform set_config('request.jwt.claims', p_claims, true);
  if (p_claims::jsonb ? 'sub') then
    perform set_config('request.jwt.claim.sub', p_claims::jsonb ->> 'sub', true);
  else
    perform set_config('request.jwt.claim.sub', '', true);
  end if;
end;
$fn$;

create or replace function tests.expect_sqlstate(
  p_role   text,
  p_claims text,
  p_sql    text
)
returns text
language plpgsql
as $fn$
declare
  v_state text := '00000';
begin
  perform tests.set_claims(p_claims);
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
  exception when others then
    v_state := sqlstate;
  end;
  reset role;
  return v_state;
end;
$fn$;

create or replace function tests.count_as(
  p_role   text,
  p_claims text,
  p_sql    text
)
returns bigint
language plpgsql
as $fn$
declare
  v_count bigint;
begin
  perform tests.set_claims(p_claims);
  execute format('set local role %I', p_role);
  execute p_sql into v_count;
  reset role;
  return v_count;
end;
$fn$;

create or replace function tests.scalar_as(
  p_role   text,
  p_claims text,
  p_sql    text
)
returns text
language plpgsql
as $fn$
declare
  v_value text;
begin
  perform tests.set_claims(p_claims);
  execute format('set local role %I', p_role);
  execute p_sql into v_value;
  reset role;
  return v_value;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- setup: se ejecuta antes de cada prueba y se revierte con ella.
-- ---------------------------------------------------------------------------
create or replace function tests.setup()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
begin
  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
    confirmation_token, recovery_token, email_change_token_new, email_change,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    phone_change, phone_change_token, email_change_token_current,
    email_change_confirm_status, reauthentication_token, is_sso_user, is_anonymous
  )
  values
    (tests.viewer_id(), '00000000-0000-0000-0000-000000000000',
     'authenticated', 'authenticated', 'phase1.viewer@example.test', null, now(),
     '', '', '', '', '{"provider":"email","providers":["email"]}'::jsonb,
     '{}'::jsonb, now(), now(), '', '', '', 0, '', false, false),
    (tests.editor_id(), '00000000-0000-0000-0000-000000000000',
     'authenticated', 'authenticated', 'phase1.editor@example.test', null, now(),
     '', '', '', '', '{"provider":"email","providers":["email"]}'::jsonb,
     '{}'::jsonb, now(), now(), '', '', '', 0, '', false, false),
    (tests.admin_id(), '00000000-0000-0000-0000-000000000000',
     'authenticated', 'authenticated', 'phase1.admin@example.test', null, now(),
     '', '', '', '', '{"provider":"email","providers":["email"]}'::jsonb,
     '{}'::jsonb, now(), now(), '', '', '', 0, '', false, false),
    (tests.suspended_id(), '00000000-0000-0000-0000-000000000000',
     'authenticated', 'authenticated', 'phase1.suspended@example.test', null, now(),
     '', '', '', '', '{"provider":"email","providers":["email"]}'::jsonb,
     '{}'::jsonb, now(), now(), '', '', '', 0, '', false, false)
  on conflict (id) do nothing;

  insert into public.profiles (id, role, status, display_name)
  values
    (tests.viewer_id(),    'viewer', 'active',    'Viewer'),
    (tests.editor_id(),    'editor', 'active',    'Editor'),
    (tests.admin_id(),     'admin',  'active',    'Admin'),
    (tests.suspended_id(), 'viewer', 'suspended', 'Suspendido')
  on conflict (id) do update
    set role         = excluded.role,
        status       = excluded.status,
        display_name = excluded.display_name;

  -- Obras
  insert into public.songs (id, title, composer, created_by) values
    ('a0000000-0000-0000-0000-000000000001', 'Canción Uno', 'Autor A', tests.editor_id()),
    ('a0000000-0000-0000-0000-000000000002', 'Solo Publicada', 'Autor B', tests.admin_id()),
    ('a0000000-0000-0000-0000-000000000003', 'Solo Retirada', 'Autor C', tests.editor_id())
  on conflict (id) do nothing;

  -- Partituras: 2 visibles al publico (s1, s4)
  insert into public.scores (id, song_id, display_name, version_label, status, deleted_at) values
    ('b0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001',
     'Canción Uno SATB', null, 'published', null),
    ('b0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001',
     'Canción Uno Coro', 'v2', 'retired', null),
    ('b0000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-000000000001',
     'Canción Uno Borrada', null, 'published', now()),
    ('b0000000-0000-0000-0000-000000000004', 'a0000000-0000-0000-0000-000000000002',
     'Solo Publicada', null, 'published', null),
    ('b0000000-0000-0000-0000-000000000005', 'a0000000-0000-0000-0000-000000000003',
     'Solo Retirada', null, 'retired', null)
  on conflict (id) do nothing;

  -- Archivos (1:1)
  insert into public.score_files (
    score_id, r2_key, sha256, size_bytes, original_filename, uploaded_by
  ) values
    ('b0000000-0000-0000-0000-000000000001', 'e0000000-0000-0000-0000-000000000001',
     repeat('a', 63) || '1', 1001, 'cancion-uno.pdf', tests.editor_id()),
    ('b0000000-0000-0000-0000-000000000002', 'e0000000-0000-0000-0000-000000000002',
     repeat('a', 63) || '2', 1002, 'cancion-uno-coro.pdf', tests.editor_id()),
    ('b0000000-0000-0000-0000-000000000003', 'e0000000-0000-0000-0000-000000000003',
     repeat('a', 63) || '3', 1003, 'cancion-uno-borrada.pdf', tests.editor_id()),
    ('b0000000-0000-0000-0000-000000000004', 'e0000000-0000-0000-0000-000000000004',
     repeat('a', 63) || '4', 1004, 'solo-publicada.pdf', tests.admin_id()),
    ('b0000000-0000-0000-0000-000000000005', 'e0000000-0000-0000-0000-000000000005',
     repeat('a', 63) || '5', 1005, 'solo-retirada.pdf', tests.editor_id())
  on conflict (score_id) do nothing;

  -- Carpetas
  insert into public.folders (id, name, type, owner_id, slot) values
    ('c0000000-0000-0000-0000-000000000001', 'Himnario', 'system', null, null),
    ('c0000000-0000-0000-0000-000000000011', 'Carpeta del editor', 'personal', tests.editor_id(), 1),
    ('c0000000-0000-0000-0000-000000000021', 'Carpeta del viewer', 'personal', tests.viewer_id(), 1)
  on conflict (id) do nothing;

  insert into public.folder_scores (folder_id, score_id, position) values
    ('c0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 1),
    ('c0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000004', 2),
    ('c0000000-0000-0000-0000-000000000011', 'b0000000-0000-0000-0000-000000000001', 1),
    ('c0000000-0000-0000-0000-000000000021', 'b0000000-0000-0000-0000-000000000001', 1)
  on conflict (folder_id, score_id) do nothing;

  -- Etiquetas
  insert into public.tag_categories (id, name, slug, display_order) values
    ('d0000000-0000-0000-0000-000000000001', 'Tema', 'tema', 1)
  on conflict (id) do nothing;

  insert into public.tags (id, category_id, name, slug) values
    ('d0000000-0000-0000-0000-000000000011', 'd0000000-0000-0000-0000-000000000001',
     'Adoración', 'adoracion')
  on conflict (id) do nothing;

  insert into public.score_tags (score_id, tag_id) values
    ('b0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000011')
  on conflict do nothing;

  return next pass('setup: usuarios, obras, partituras, carpetas y etiquetas creados');
end;
$fn$;

-- ===========================================================================
-- 1. Nadie escribe directo ni cambia su rol
-- ===========================================================================
create or replace function tests.test_direct_writes()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
begin
  perform tests.setup();

  return next is(
    tests.expect_sqlstate('anon', tests.anon_claims(),
      $sql$insert into public.songs (title) values ('hack')$sql$),
    '42501', 'anon no puede insertar en songs');

  return next is(
    tests.expect_sqlstate('authenticated', tests.viewer_claims(),
      $sql$insert into public.folders (name, type) values ('hack', 'system')$sql$),
    '42501', 'viewer no puede insertar en folders');

  return next is(
    tests.expect_sqlstate('authenticated', tests.editor_claims(),
      format($sql$update public.profiles set role = 'admin' where id = %L$sql$, tests.editor_id())),
    '42501', 'editor no puede cambiar su propio rol');

  return next is(
    tests.expect_sqlstate('authenticated', tests.suspended_claims(),
      format($sql$update public.profiles set status = 'active' where id = %L$sql$, tests.suspended_id())),
    '42501', 'suspendido no puede reactivarse a si mismo');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.folders (name, type) values ('hack', 'system')$sql$),
    '42501', 'admin no puede insertar directo en folders');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$delete from public.scores$sql$),
    '42501', 'admin no puede borrar directo en scores');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$update public.score_files set size_bytes = 1$sql$),
    '42501', 'admin no puede escribir directo en score_files');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.audit_logs (action) values ('hack')$sql$),
    '42501', 'admin no puede escribir directo en audit_logs');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.folder_scores (folder_id, score_id)
           values ('c0000000-0000-0000-0000-000000000001',
                   'b0000000-0000-0000-0000-000000000002')$sql$),
    '42501', 'admin no puede escribir directo en folder_scores');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.tag_categories (name, slug) values ('x', 'x')$sql$),
    '42501', 'admin no puede escribir directo en tag_categories');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.tags (category_id, name, slug)
           values ('d0000000-0000-0000-0000-000000000001', 'x', 'x')$sql$),
    '42501', 'admin no puede escribir directo en tags');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.score_tags (score_id, tag_id)
           values ('b0000000-0000-0000-0000-000000000002',
                   'd0000000-0000-0000-0000-000000000011')$sql$),
    '42501', 'admin no puede escribir directo en score_tags');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.delete_requests (score_id, requested_by)
           values ('b0000000-0000-0000-0000-000000000002',
                   '33333333-3333-3333-3333-333333333333')$sql$),
    '42501', 'admin no puede escribir directo en delete_requests');

  return next is(
    tests.expect_sqlstate('authenticated', tests.admin_claims(),
      $sql$insert into public.download_events (user_id, score_id)
           values ('33333333-3333-3333-3333-333333333333',
                   'b0000000-0000-0000-0000-000000000001')$sql$),
    '42501', 'admin no puede escribir directo en download_events');
end;
$fn$;

-- ===========================================================================
-- 2. Nadie lee score_files ni download_events
-- ===========================================================================
create or replace function tests.test_private_tables()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
begin
  perform tests.setup();

  return next is(tests.expect_sqlstate('anon', tests.anon_claims(),
    'select count(*) from public.score_files'), '42501', 'anon no lee score_files');
  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    'select count(*) from public.score_files'), '42501', 'viewer no lee score_files');
  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    'select count(*) from public.score_files'), '42501', 'editor no lee score_files');
  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    'select count(*) from public.score_files'), '42501', 'admin no lee score_files');
  return next is(tests.expect_sqlstate('authenticated', tests.suspended_claims(),
    'select count(*) from public.score_files'), '42501', 'suspendido no lee score_files');

  return next is(tests.expect_sqlstate('anon', tests.anon_claims(),
    'select count(*) from public.download_events'), '42501', 'anon no lee download_events');
  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    'select count(*) from public.download_events'), '42501', 'admin no lee download_events');
end;
$fn$;

-- ===========================================================================
-- 3. Visibilidad de partituras, obras, perfiles y etiquetas
-- ===========================================================================
create or replace function tests.test_visibility()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_sql text;
begin
  perform tests.setup();

  v_sql := 'select count(*) from public.scores where id = any(' || tests.score_array() || ')';

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 2::bigint,
    'anon ve solo las 2 partituras publicadas no borradas');

  return next is(tests.count_as('authenticated', tests.viewer_claims(), v_sql), 2::bigint,
    'viewer ve las mismas 2 publicadas');

  return next is(tests.count_as('authenticated', tests.editor_claims(), v_sql), 2::bigint,
    'editor ve las mismas 2 publicadas');

  return next is(tests.count_as('authenticated', tests.admin_claims(), v_sql), 5::bigint,
    'admin ve todas, incluidas retiradas y borradas');

  return next is(tests.count_as('authenticated', tests.suspended_claims(), v_sql), 2::bigint,
    'suspendido se trata como anonimo y ve las 2 publicadas');

  v_sql := 'select count(*) from public.songs where id = any(' || tests.song_array() || ')';

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 2::bigint,
    'anon solo ve las obras con partitura visible');

  return next is(tests.count_as('authenticated', tests.admin_claims(), v_sql), 3::bigint,
    'admin ve todas las obras');

  v_sql := 'select count(*) from public.profiles where id = any(' || tests.profile_array() || ')';

  return next is(tests.count_as('authenticated', tests.viewer_claims(), v_sql), 1::bigint,
    'viewer solo ve su propio perfil');

  return next is(tests.count_as('authenticated', tests.admin_claims(), v_sql), 4::bigint,
    'admin ve todos los perfiles');

  return next is(tests.expect_sqlstate('anon', tests.anon_claims(),
    'select count(*) from public.profiles'), '42501',
    'anon no puede leer profiles');

  v_sql := 'select count(*) from public.score_tags where score_id = any(' || tests.score_array() || ')';

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'anon solo ve etiquetas de partituras visibles');

  v_sql := 'select count(*) from public.tags where id = any(' || tests.tag_array() || ')';

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'anon ve las etiquetas');

  v_sql := 'select count(*) from public.tag_categories where id = any(' || tests.category_array() || ')';

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'anon ve las categorias');
end;
$fn$;

-- ===========================================================================
-- 4. Busqueda: normalizacion, comodines y filtros por etiqueta
-- ===========================================================================
create or replace function tests.test_search()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_sql text;
begin
  perform tests.setup();

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'cancion', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'busqueda sin acento encuentra "Canción"');

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'canción', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'busqueda con acento tambien encuentra');

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'publicada', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'busqueda por titulo de obra');

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'zzz', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 0::bigint,
    'termino inexistente devuelve 0');

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    '100%', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 0::bigint,
    'el signo % se escapa y no actua como comodin');

  v_sql := format(
    'select count(*) from public.search_scores(null, ARRAY[%L]::uuid[]) where score_id = any(%s)',
    'd0000000-0000-0000-0000-000000000011', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'filtro por etiqueta devuelve la partitura etiquetada');
end;
$fn$;

-- ===========================================================================
-- 5. Carpetas ajenas: no se ven ni se modifican
-- ===========================================================================
create or replace function tests.test_folders()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_sql text;
begin
  perform tests.setup();

  v_sql := 'select count(*) from public.folders where id = any(' || tests.folder_array() || ')';

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'anon solo ve la carpeta del sistema');

  return next is(tests.count_as('authenticated', tests.viewer_claims(), v_sql), 2::bigint,
    'viewer ve sistema + su carpeta personal');

  return next is(tests.count_as('authenticated', tests.editor_claims(), v_sql), 2::bigint,
    'editor ve sistema + su carpeta personal');

  return next is(tests.count_as('authenticated', tests.admin_claims(), v_sql), 3::bigint,
    'admin ve todas las carpetas');

  return next is(tests.count_as('authenticated', tests.suspended_claims(), v_sql), 1::bigint,
    'suspendido solo ve la carpeta del sistema');

  return next is(tests.count_as('authenticated', tests.viewer_claims(),
    format('select count(*) from public.folders where id = %L',
      'c0000000-0000-0000-0000-000000000011')), 0::bigint,
    'viewer no ve la carpeta personal del editor');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.rename_folder(%L::uuid, 'robada')$sql$,
      'c0000000-0000-0000-0000-000000000011')), '42501',
    'viewer no puede renombrar la carpeta del editor');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.delete_folder(%L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000021')), '42501',
    'editor no puede borrar la carpeta del viewer');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.rename_folder(%L::uuid, 'renombrada')$sql$,
      'c0000000-0000-0000-0000-000000000011')), '42501',
    'admin solo puede LEER carpetas personales ajenas');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.rename_folder(%L::uuid, 'Mi carpeta')$sql$,
      'c0000000-0000-0000-0000-000000000021')), '00000',
    'viewer puede renombrar su propia carpeta');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.remove_from_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000021',
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'viewer puede quitar una partitura de su propia carpeta');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.remove_from_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000011',
      'b0000000-0000-0000-0000-000000000001')), '42501',
    'viewer no puede modificar la carpeta del editor');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.add_to_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000021',
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'viewer puede llenar su propia carpeta');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.add_to_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000011',
      'b0000000-0000-0000-0000-000000000001')), '42501',
    'viewer no puede llenar la carpeta del editor');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.add_to_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000001',
      'b0000000-0000-0000-0000-000000000001')), '42501',
    'viewer no puede llenar una carpeta del sistema');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.add_to_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000001',
      'b0000000-0000-0000-0000-000000000002')), '00000',
    'admin puede llenar una carpeta del sistema');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.add_to_folder(%L::uuid, %L::uuid)$sql$,
      'c0000000-0000-0000-0000-000000000021',
      'b0000000-0000-0000-0000-000000000002')), 'P0002',
    'viewer no puede agregar una partitura retirada');
end;
$fn$;

-- ===========================================================================
-- 6. Maximo dos carpetas personales + indice unico ante carrera
-- ===========================================================================
create or replace function tests.test_folder_limit()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_count int;
begin
  perform tests.setup();

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    $sql$select public.create_folder('Segunda carpeta')$sql$), '00000',
    'viewer crea su segunda carpeta');

  select count(*)
    into v_count
  from public.folders f
  where f.type = 'personal'
    and f.owner_id = tests.viewer_id();

  return next is(v_count, 2, 'viewer queda con exactamente 2 carpetas');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    $sql$select public.create_folder('Tercera carpeta')$sql$), 'P0001',
    'la tercera carpeta personal falla');

  return next is(tests.expect_sqlstate('postgres', '{}',
    format($sql$insert into public.folders (name, type, owner_id, slot)
                 values ('Carrera', 'personal', %L, 2)$sql$,
      tests.viewer_id())), '23505',
    'el indice unico impide dos carpetas con el mismo slot (carrera simultanea)');
end;
$fn$;

-- ===========================================================================
-- 7. Ciclo de vida: retirada y borrado no se ven ni se descargan
-- ===========================================================================
create or replace function tests.test_lifecycle()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_count int;
  v_r2    text;
  v_sql   text;
begin
  perform tests.setup();

  v_r2 := tests.scalar_as('authenticated', tests.viewer_claims(),
    format($sql$select r2_key::text from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001'));

  return next is(v_r2, 'e0000000-0000-0000-0000-000000000001',
    'get_file_for_download devuelve la r2_key correcta');

  v_sql := 'select count(*) from public.scores where id = any(' || tests.score_array() || ')';
  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'viewer activo abre una partitura publicada');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000002')), 'P0002',
    'viewer no descarga una partitura retirada');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000003')), 'P0002',
    'viewer no descarga una partitura borrada');

  return next is(tests.expect_sqlstate('anon', tests.anon_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '42501',
    'anon no descarga ningun PDF');

  return next is(tests.expect_sqlstate('authenticated', tests.suspended_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '42501',
    'suspendido no descarga ningun PDF');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000002')), '00000',
    'admin si puede abrir una retirada');

  return next is(tests.count_as('authenticated', tests.viewer_claims(),
    format($sql$select count(*) from public.scores where id in (%L, %L)$sql$,
      'b0000000-0000-0000-0000-000000000002',
      'b0000000-0000-0000-0000-000000000003')), 0::bigint,
    'viewer no ve retiradas ni borradas');

  return next is(tests.count_as('authenticated', tests.admin_claims(),
    format($sql$select count(*) from public.scores where id in (%L, %L)$sql$,
      'b0000000-0000-0000-0000-000000000002',
      'b0000000-0000-0000-0000-000000000003')), 2::bigint,
    'admin si ve retiradas y borradas');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.retire(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'admin retira una partitura');

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'al retirar, desaparece del publico');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.restore(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'admin restaura una partitura');

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 2::bigint,
    'al restaurar, vuelve a aparecer');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.soft_delete(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'admin aplica borrado logico');

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'al borrar, desaparece del publico');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.purge(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000002')), 'P0001',
    'no se puede purgar una partitura no borrada');

  v_r2 := tests.scalar_as('authenticated', tests.admin_claims(),
    format($sql$select public.purge(%L::uuid)::text$sql$,
      'b0000000-0000-0000-0000-000000000001'));

  return next is(v_r2, 'e0000000-0000-0000-0000-000000000001',
    'purge elimina filas y devuelve la r2_key para borrar el objeto');

  return next is(tests.count_as('authenticated', tests.admin_claims(), v_sql), 4::bigint,
    'tras purgar quedan 4 partituras');

  select count(*)
    into v_count
  from public.score_files sf
  where sf.score_id = 'b0000000-0000-0000-0000-000000000001';

  return next is(v_count, 0, 'purge borro el score_file en cascada');

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'cancion', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 0::bigint,
    'la partitura purgada ya no aparece en la busqueda');
end;
$fn$;

-- ===========================================================================
-- 7b. Limite de 100 aperturas por hora
-- ===========================================================================
create or replace function tests.test_rate_limit()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
begin
  perform tests.setup();

  insert into public.download_events (user_id, score_id, created_at)
  select tests.viewer_id(), 'b0000000-0000-0000-0000-000000000001',
         now() - interval '30 minutes'
  from generate_series(1, 100);

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), 'P0001',
    'el limite de 100 aperturas por hora bloquea al viewer');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '00000',
    'el limite es por usuario y no afecta al admin');
end;
$fn$;

-- ===========================================================================
-- 8. Suspender o degradar tiene efecto en la siguiente solicitud
-- ===========================================================================
create or replace function tests.test_suspension_degradation()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_sql text;
begin
  perform tests.setup();

  update public.profiles set status = 'suspended' where id = tests.viewer_id();

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'cancion', tests.score_array());

  return next is(tests.count_as('authenticated', tests.viewer_claims(), v_sql), 1::bigint,
    'suspendido sigue viendo el catalogo publicado (como anonimo)');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select count(*) from public.get_file_for_download(%L::uuid)$sql$,
      'b0000000-0000-0000-0000-000000000001')), '42501',
    'suspender bloquea la descarga en la siguiente solicitud');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    $sql$select public.create_folder('Bloqueada')$sql$), '42501',
    'suspender bloquea crear carpetas en la siguiente solicitud');

  update public.profiles set status = 'active' where id = tests.viewer_id();

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    $sql$select public.create_folder('Permitida')$sql$), '00000',
    'al reactivar, puede crear carpetas otra vez');

  update public.profiles set role = 'viewer' where id = tests.editor_id();

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.create_score(
      'Degradada', 'Autor X', 'Degradada SATB', null,
      %L::uuid, repeat('d', 64), 500, 'degradada.pdf', '{}'::uuid[])$sql$,
      'e0000000-0000-0000-0000-000000000091')), '42501',
    'degradar a viewer bloquea create_score en la siguiente solicitud');

  update public.profiles set role = 'editor' where id = tests.editor_id();

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.create_score(
      'Restaurada', 'Autor Y', 'Restaurada SATB', null,
      %L::uuid, repeat('d', 64), 600, 'restaurada.pdf', '{}'::uuid[])$sql$,
      'e0000000-0000-0000-0000-000000000092')), '00000',
    'al restaurar editor, create_score vuelve a funcionar');
end;
$fn$;

-- ===========================================================================
-- 9. Capacidades de editor y admin
-- ===========================================================================
create or replace function tests.test_roles_capabilities()
returns setof text
language plpgsql
set search_path = public, extensions, tests
as $fn$
declare
  v_new_score uuid;
  v_request   text;
  v_category  text;
  v_sql       text;
begin
  perform tests.setup();

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.create_score(
      'Nueva Canción', 'Nuevo Autor', 'Nueva Canción SATB', 'v1',
      %L::uuid, repeat('f', 64), 1024, 'nueva.pdf', '{}'::uuid[])$sql$,
      'e0000000-0000-0000-0000-000000000099')), '00000',
    'editor crea una partitura');

  select s.id
    into v_new_score
  from public.scores s
  where s.display_name = 'Nueva Canción SATB';

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.update_score(%L::uuid, 'Nueva Canción Editada', 'v2', '{}'::uuid[])$sql$,
      v_new_score)), '00000',
    'editor edita su propia partitura');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.update_score(%L::uuid, 'Hackeada', null, null)$sql$,
      'b0000000-0000-0000-0000-000000000004')), '42501',
    'editor no edita la partitura de otro');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.update_song(%L::uuid, 'Hackeada', null)$sql$,
      'a0000000-0000-0000-0000-000000000001')), '42501',
    'editor no edita titulo/compositor de la obra');

  v_request := tests.scalar_as('authenticated', tests.editor_claims(),
    format($sql$select public.request_delete(%L::uuid, 'motivo')::text$sql$,
      'b0000000-0000-0000-0000-000000000001'));

  return next ok(v_request is not null, 'editor solicita el borrado de una partitura');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    format($sql$select public.request_delete(%L::uuid, 'otra vez')$sql$,
      'b0000000-0000-0000-0000-000000000001')), '23505',
    'no puede haber dos solicitudes pendientes para la misma partitura');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.review_delete_request(%L::uuid, true)$sql$,
      v_request)), '00000',
    'admin aprueba la solicitud');

  v_sql := format(
    'select count(*) from public.scores where (id = any(%s) or id = %L::uuid)',
    tests.score_array(), v_new_score);

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 2::bigint,
    'la solicitud aprobada aplica borrado logico');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.update_song(%L::uuid, 'Otra Publicada', 'Autor B')$sql$,
      'a0000000-0000-0000-0000-000000000002')), '00000',
    'admin edita titulo/compositor de la obra');

  v_sql := format(
    'select count(*) from public.search_scores(%L) where score_id = any(%s)',
    'otra', tests.score_array());

  return next is(tests.count_as('anon', tests.anon_claims(), v_sql), 1::bigint,
    'el trigger refresca search_text al cambiar la obra');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    $sql$select public.create_system_folder('Coro')$sql$), '00000',
    'admin crea carpeta del sistema');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    $sql$select public.create_system_folder('Coro prohibido')$sql$), '42501',
    'editor no crea carpetas del sistema');

  v_category := tests.scalar_as('authenticated', tests.admin_claims(),
    $sql$select public.create_tag_category('Momento', 'momento', 2)::text$sql$);

  return next ok(v_category is not null, 'admin crea categoria de etiqueta');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.create_tag(%L::uuid, 'Ofertorio', 'ofertorio')$sql$,
      v_category)), '00000',
    'admin crea etiqueta');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    $sql$select public.create_tag_category('Prohibida', 'prohibida', 9)$sql$), '42501',
    'editor no administra etiquetas');

  v_sql := format(
    'select count(*) from public.admin_list_scores(10000, 0) where (score_id = any(%s) or score_id = %L::uuid)',
    tests.score_array(), v_new_score);

  return next is(tests.count_as('authenticated', tests.admin_claims(), v_sql), 6::bigint,
    'admin_list_scores incluye todas las partituras');

  return next is(tests.expect_sqlstate('authenticated', tests.editor_claims(),
    'select count(*) from public.admin_list_scores()'), '42501',
    'editor no puede usar admin_list_scores');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.update_user_role(%L::uuid, 'editor')$sql$,
      tests.viewer_id())), '00000',
    'admin asciende viewer a editor');

  return next is(tests.expect_sqlstate('authenticated', tests.viewer_claims(),
    format($sql$select public.create_score(
      'Tras ascenso', 'Autor Z', 'Tras ascenso SATB', null,
      %L::uuid, repeat('d', 64), 700, 'ascenso.pdf', '{}'::uuid[])$sql$,
      'e0000000-0000-0000-0000-000000000093')), '00000',
    'el ascenso tiene efecto en la siguiente solicitud');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.update_user_role(%L::uuid, 'viewer')$sql$,
      tests.admin_id())), 'P0001',
    'el admin no puede quitarse el rol a si mismo');

  return next is(tests.expect_sqlstate('authenticated', tests.admin_claims(),
    format($sql$select public.update_user_status(%L::uuid, 'suspended')$sql$,
      tests.admin_id())), 'P0001',
    'el admin no puede suspenderse a si mismo');
end;
$fn$;

-- ===========================================================================
-- Ejecutar todas las pruebas
-- ===========================================================================
select * from extensions.runtests('tests'::name, '^test');

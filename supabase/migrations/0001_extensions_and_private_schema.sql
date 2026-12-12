-- ============================================================================
-- Coda - Fase 1 - Migracion 0001
-- Extensiones y esquema privado.
-- Ejecutar en el SQL Editor de Supabase Cloud, en orden.
-- ============================================================================

-- Esquema que aloja helpers internos. No se expone en la API.
create schema if not exists private;

-- Esquema estandar de Supabase para extensiones.
create schema if not exists extensions;

-- Busqueda sin acentos y por trigramas.
create extension if not exists unaccent with schema extensions;
create extension if not exists pg_trgm with schema extensions;

-- El esquema private no debe ser usable por los roles de la API.
revoke all on schema private from public;
revoke all on schema private from anon;
revoke all on schema private from authenticated;

-- Los usuarios autenticados necesitan USAGE para que las politicas RLS
-- puedan invocar private.is_active(), private.is_editor() y private.is_admin().
grant usage on schema private to authenticated;

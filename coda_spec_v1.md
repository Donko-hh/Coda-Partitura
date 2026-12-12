# Coda: SPEC v1

Fecha: 12-12-2026. Este documento reemplaza todos los briefings anteriores. Si algo contradice una propuesta previa, manda este archivo.

## 0. Instrucciones para el agente de IA

- El propietario no programa. Explica cada paso manual (paneles, comandos) sin dar nada por sabido.
- Construye **una fase a la vez** (§12). No avances hasta que sus pruebas pasen.
- No cambies reglas de seguridad para que algo "funcione". Detente y pregunta.
- No agregues funciones, tablas ni servicios que no estén aquí.
- Antes de usar una API de Astro, Supabase o Cloudflare, revisa su documentación vigente.

## 1. Producto

Catálogo web responsive de partituras cristianas en PDF (~300 en la carga inicial, ~500 proyectadas).

- Buscar y ver el listado: **público**.
- Abrir, descargar o imprimir un PDF: **requiere cuenta**.
- Cuentas: **solo por invitación**.
- Coste objetivo: **$0**.
- Prioridad: seguridad, velocidad de búsqueda, simplicidad. Diseño limpio después.

Fuera de v1: multitenant, subcarpetas, favoritos, miniaturas, login con Google, dashboard, mostrar al público quién subió, seed de etiquetas.

## 2. Stack

| Pieza | Elección |
|---|---|
| Web | Astro SSR + islas React, TypeScript estricto, Tailwind, shadcn/ui |
| Hosting | Cloudflare Workers, dominio `*.workers.dev` |
| Base de datos y Auth | Supabase Free |
| Archivos | Cloudflare R2, bucket privado, sin `r2.dev` ni dominio público |
| Respaldo | GitHub Actions en repositorio privado |

No se usan Supabase Storage, Edge Functions ni URLs firmadas.

**Sobre el coste $0:** activar R2 exige registrar tarjeta o PayPal. Dentro de la cuota gratuita no se cobra, pero si se supera, se factura y no hay tope automático. Configurar una alerta de facturación.

## 3. Roles y permisos

Cuentas con `status = 'suspended'` se tratan como anónimas.

| Acción | Anónimo | Viewer | Editor | Admin |
|---|---|---|---|---|
| Ver y buscar partituras publicadas | Sí | Sí | Sí | Sí |
| Ver carpetas del sistema | Sí | Sí | Sí | Sí |
| Abrir PDF publicado | No | Sí | Sí | Sí |
| Ver partituras retiradas o borradas | No | No | No | Sí |
| Carpetas personales: crear (máx. 2), renombrar, borrar, llenar | No | Propias | Propias | Propias |
| Ver carpetas personales ajenas | No | No | No | Sí (solo lectura) |
| Subir partituras | No | No | Sí | Sí |
| Editar `display_name`, `version_label`, etiquetas | No | No | Propias | Todas |
| Editar título y compositor de la obra | No | No | No | Sí |
| Solicitar borrado | No | No | Propias y ajenas | No aplica |
| Retirar, restaurar, borrar, purgar | No | No | No | Sí |
| Carpetas del sistema, etiquetas, usuarios | No | No | No | Sí |
| Ver quién subió | No | No | No | Sí |

## 4. Modelo de datos

Todos los `id` son `uuid` generados por la base. Todas las fechas son `timestamptz default now()`.

### profiles
- `id` PK, FK a `auth.users`
- `role` text, `viewer | editor | admin`, default `viewer`
- `status` text, `active | suspended`, default `active`
- `display_name` text

Un trigger en `auth.users` crea el perfil. El primer admin se asigna a mano en el editor SQL de Supabase.

### songs
- `id`, `title` (obligatorio), `composer`, `created_by`, `created_at`

### scores
- `id`, `song_id` FK
- `display_name` (nombre visible, obligatorio), `version_label`
- `status` text, `published | retired`, default `published`
- `search_text` (calculado por trigger)
- `deleted_at`, `created_at`, `updated_at`

### score_files (1:1 con scores)
- `score_id` PK, FK `ON DELETE CASCADE`
- `r2_key` UNIQUE (UUID aleatorio, nunca el nombre original)
- `sha256` UNIQUE
- `size_bytes`, `original_filename`
- `uploaded_by` FK `ON DELETE SET NULL`, `created_at`

### folders
- `id`, `name`, `type` (`system | personal`)
- `owner_id` FK `ON DELETE CASCADE`, `slot` smallint, `created_at`
- CHECK: si `personal`, `owner_id` y `slot` son NOT NULL y `slot IN (1,2)`. Si `system`, ambos son NULL.
- Índice único parcial: `(owner_id, slot) WHERE type = 'personal'`

### folder_scores
- `folder_id` FK CASCADE, `score_id` FK CASCADE, `position` int
- PK `(folder_id, score_id)`

### tag_categories, tags, score_tags
- `tag_categories`: `id`, `name`, `slug` UNIQUE, `display_order`
- `tags`: `id`, `category_id` FK CASCADE, `name`, `slug`, UNIQUE `(category_id, slug)`
- `score_tags`: PK `(score_id, tag_id)`, ambas FK CASCADE

### delete_requests
- `id`, `score_id` FK CASCADE, `requested_by`, `reason`
- `status` (`pending | approved | rejected`), `reviewed_by`, `reviewed_at`, `created_at`
- Índice único parcial: `(score_id) WHERE status = 'pending'`

### audit_logs
- `id`, `actor_id` (sin FK), `action`, `target_id`, `detail` jsonb, `created_at`

### download_events
- `id`, `user_id`, `score_id`, `created_at`
- Índice `(user_id, created_at)`

### Búsqueda
- Extensiones `unaccent` y `pg_trgm`.
- `scores.search_text = lower(unaccent(display_name, version_label, título, compositor))`, mantenido por triggers en `scores` y en `songs`.
- Índice GIN `gin_trgm_ops` sobre `search_text`.
- La función de búsqueda normaliza el término igual, escapa `%` y `_`, y pagina de a 30.
- Filtros: OR dentro de una categoría, AND entre categorías.

## 5. Seguridad en la base

Regla única: **el navegador y el Worker leen con RLS; toda escritura pasa por funciones RPC.**

1. RLS activado en todas las tablas, sin excepciones.
2. `REVOKE INSERT, UPDATE, DELETE` en todas las tablas a `anon` y `authenticated`. `GRANT SELECT` explícito solo donde la tabla de abajo lo indica. Así nadie puede cambiar su propio `role` o `status`.
3. Los helpers `is_active()`, `is_editor()` e `is_admin()` son `SECURITY DEFINER`, viven en un esquema `private` no expuesto y leen `profiles`. El rol **no** va en el JWT.
4. Toda función `SECURITY DEFINER` fija `search_path = ''`, comprueba `auth.uid()`, estado y rol en su primera línea, y revoca `EXECUTE` a `PUBLIC` y `anon` antes de concederlo.

| Tabla | SELECT permitido |
|---|---|
| scores | Publicadas y sin `deleted_at`: todos. Resto: admin |
| songs | Si tiene alguna partitura visible: todos. Resto: admin |
| tag_categories, tags | Todos |
| score_tags | Solo de partituras visibles |
| folders | `system`: todos. `personal`: dueño activo y admin |
| folder_scores | Si la carpeta y la partitura son visibles para quien consulta |
| profiles | La fila propia. Admin: todas |
| delete_requests | Solicitante: las suyas. Admin: todas |
| audit_logs | Admin |
| score_files, download_events | Nadie (solo vía RPC) |

### RPC
- Cualquier cuenta activa: `search_scores` (también anónimo, solo publicadas), `get_file_for_download`, `create_folder`, `rename_folder`, `delete_folder`, `add_to_folder`, `remove_from_folder`.
- Editor y admin: `create_score` (crea obra si hace falta, partitura, archivo y etiquetas en una transacción), `update_score`, `request_delete`.
- Admin: `retire`, `restore`, `soft_delete`, `purge`, `review_delete_request`, `update_song`, gestión de carpetas del sistema, etiquetas, roles y estados, `admin_list_scores` (incluye quién subió).

`create_folder` toma el primer slot libre; el índice único garantiza el máximo ante solicitudes simultáneas.

El admin no puede quitarse el rol ni suspenderse a sí mismo.

## 6. Archivos PDF

### Lectura: `GET /partitura/[id]`
1. Sin sesión: redirigir a `/login?next=...`. Aceptar en `next` solo rutas internas.
2. Llamar `get_file_for_download(id)` con la sesión del usuario. Valida cuenta activa, partitura visible y límite de **100 aperturas por hora**, registra el evento y devuelve `r2_key`.
3. Leer de R2 y transmitir **sin cargar en memoria**.
4. Cabeceras: `Content-Type: application/pdf`, `Content-Disposition: inline; filename="..."` (nombre saneado), `Cache-Control: private, no-store`, `X-Content-Type-Options: nosniff`.

El botón "Abrir" usa `target="_blank"`: el PDF se abre en otra pestaña con el visor del navegador. Sin iframe.

### Subida: `POST /api/scores`
1. Un archivo por solicitud, máximo 25 MB, 3 en paralelo.
2. El navegador calcula el SHA-256 y lo envía.
3. El Worker verifica sesión y rol **antes** de recibir el archivo.
4. Guarda el cuerpo como stream en R2 con la opción `sha256`, para que R2 compruebe la integridad sin gastar CPU del Worker.
5. Lee los primeros 5 bytes. Si no son `%PDF-`, borra el objeto y rechaza.
6. Llama `create_score`. Si falla, borra el objeto.
7. Si el hash ya existe, avisar cuál es la partitura (o que está borrada y puede restaurarse).

### Carga masiva
Selección múltiple, barra de progreso y resultado por archivo, con reintento de los fallidos. Cada partitura entra con el nombre del archivo como `display_name`. Los demás metadatos se completan después en una tabla editable.

## 7. Borrado y ciclo de vida

| Acción | Efecto |
|---|---|
| Retirar | `status = retired`. Desaparece del público. Reversible |
| Borrar del general | `deleted_at = now()`. Deja de verse en todas las carpetas. Reversible |
| Purgar (solo borradas, con confirmación) | Elimina las filas en cascada y el objeto en R2. Irreversible |
| Quitar de una carpeta | Solo borra la relación |
| Borrar una carpeta | Borra carpeta y relaciones, nunca partituras |
| Solicitud aprobada | Aplica borrado lógico, no purga |

Las carpetas se borran físicamente; el borrado lógico aplica solo a partituras.

Las cuentas no se eliminan en v1: se suspenden.

## 8. Cuentas

1. En Supabase, **desactivar el registro público**. Ocultar el botón no basta.
2. El admin invita desde el panel. El Worker genera el enlace con la API de administración (`generateLink`, tipo `invite`), que **no envía correo**, y el admin lo copia y lo manda por WhatsApp. No se necesita SMTP ni dominio.
3. El enlace abre `/aceptar`, que exige pulsar un botón antes de canjear el token (las vistas previas de chat pueden consumirlo).
4. El usuario define su contraseña (mínimo 12 caracteres).
5. Contraseña olvidada: el admin genera un enlace `recovery` del mismo modo.
6. La clave secreta de Supabase se usa **solo** para estos enlaces y vive como secreto del Worker.

Las cuentas de admin de Supabase, Cloudflare y GitHub llevan 2FA.

## 9. Interfaz

- `/`: búsqueda fija arriba, filtros por categoría (panel desplegable en móvil), lista o grilla de partituras. Sin etiquetas creadas, ocultar los filtros sin mostrar errores.
- `/carpetas` y `/carpetas/[id]`: del sistema y propias. `position` permite ordenar el Himnario.
- `/admin`: tablas simples de partituras, carpetas, etiquetas, usuarios y solicitudes. Sin dashboard.
- "Himnario" es una carpeta del sistema.
- Estilo: fondo claro cálido, un solo color de acento, tipografía legible, contraste AA, navegable con teclado.

## 10. Operación

- **Respaldo:** GitHub Actions cada 3 días exporta la base (incluidas las cuentas), la cifra y la guarda en un repositorio privado. La actividad ayuda a evitar la pausa de Supabase Free, **sin garantizarlo**.
- Probar una restauración antes de publicar y luego cada 6 meses.
- Conservar los PDF originales fuera de R2.
- **CPU:** Workers Free permite 10 ms por solicitud. Medir el listado SSR en la fase 2. Si lo excede, reducir el trabajo del servidor antes de considerar el plan pago.
- **Derechos:** antes de publicar cada partitura, confirmar que se puede distribuir (autoría propia, dominio público, licencia o permiso). Exigir login no otorga ese derecho. Incluir un contacto para pedir la retirada.

## 11. Pruebas

### pgTAP
Probar cada fila de §3 como anónimo, viewer, editor, admin y suspendido. Como mínimo:
- Nadie puede escribir directo en una tabla ni cambiar su rol.
- Nadie puede leer `score_files`.
- Un usuario no ve ni modifica carpetas ajenas.
- Una tercera carpeta personal falla, también con dos solicitudes simultáneas.
- Retirada o borrada: no aparece ni se descarga.
- Suspender o degradar tiene efecto en la siguiente solicitud.

### SAST (ESLint, Semgrep, escaneo de secretos, auditoría de dependencias)
- Prohibido: clave secreta fuera del módulo de invitaciones; `getPublicUrl`; `createSignedUrl`; `set:html` y `dangerouslySetInnerHTML`; usar `getSession()` para autorizar en el servidor.

### DAST (OWASP ZAP y pruebas manuales)
- IDOR en partituras y carpetas, llamadas directas a la API de Supabase con token de viewer, CSRF (verificar `Origin` en toda escritura), redirección abierta en `next`, subida de un archivo que no es PDF, cabeceras CSP.

## 12. Fases

| Fase | Entrega | Se aprueba cuando |
|---|---|---|
| 1 | Esquema, RLS, RPC y pgTAP | Todas las pruebas pasan |
| 2 | Catálogo público y búsqueda con datos falsos, desplegado | "cancion" encuentra "Canción"; CPU medida |
| 3 | Login, invitaciones, lectura de PDF | Anónimo y suspendido no obtienen el archivo |
| 4 | Subida individual y masiva | 20 archivos de prueba; rechaza uno falso |
| 5 | Carpetas, etiquetas, panel, solicitudes | Matriz de §3 verificada en la web |
| 6 | Respaldo, SAST, DAST | Restauración probada, sin hallazgos altos |
| 7 | Carga real de ~300 PDFs | Derechos revisados y tamaño total bajo 10 GB |
# Auditoría de seguridad de Coda

**Proyecto:** Coda: archivo digital de partituras  
**Fecha:** 18 de diciembre de 2026  
**Clasificación:** Confidencial - uso interno  
**Estado DAST:** PENDIENTE DE AUTORIZACIÓN

> La fuente única de este informe es `hallazgos.json`. El informe detallado y el resumen HTML se derivan de él.

## Resumen ejecutivo

Revisión estática de código, Supabase y dependencias. 10 hallazgos confirmados: 2 de severidad alta, 3 de severidad media, 3 de severidad baja y 2 informativas. Las pruebas dinámicas siguen pendientes de autorización.

| Severidad | Hallazgos |
| --- | ---: |
| Crítica | 0 |
| Alta | 2 |
| Media | 3 |
| Baja | 3 |
| Informativa | 2 |
| **Total** | **10** |

**Estado:** 10 confirmadas, 0 probables, 0 informativas, 0 falsos positivos.  
**Prioridad:** 2 P1, 3 P2, 5 P3.

### Prioridad inmediata

- **CODA-001 (Alta, P1):** Descarga de PDFs accesible sin sesión y sin límite de tasa para anónimos.
- **CODA-002 (Alta, P1):** Clave secreta de Supabase almacenada en texto plano en el workspace local.

### Controles que ya funcionan

- Cookies de sesión gestionadas con HttpOnly, Secure y SameSite=Lax en src/lib/supabase.ts.
- Verificación isSameOrigin en los POST revisados: login, registro, logout, aceptación de invitación, scores, batch y acciones del panel admin.
- Redirecciones posteriores al login pasan por safeNext y evitan open redirects.
- RLS habilitada en las tablas principales y uso de funciones SECURITY DEFINER con search_path = '' y comprobaciones de auth.uid().
- La service role solo se usa en servidor; el bucket partituras es privado y el PDF se sirve mediante proxy.
- No se encontraron sinks de HTML peligrosos (set:html, innerHTML, dangerouslySetInnerHTML) ni eval o new Function.
- Las consultas de sesión usan getUser() en lugar de confiar en getSession().
- El nombre de descarga del PDF se sanea y las respuestas de PDF/API fuerzan X-Content-Type-Options: nosniff y Cache-Control: private, no-store.
- Los endpoints de invitación y aceptación fijan Referrer-Policy: no-referrer y Cache-Control: no-store.

## Metodología y alcance

Revisión estática y configuracional del proyecto Astro SSR, endpoints API, Supabase (migraciones, RLS, RPCs, Auth y Storage), gestión de secretos, dependencias y cabeceras. No se ejecutaron pruebas dinámicas.

### Metodología

- Revisión manual de estructura, configuración, páginas, endpoints, librerías y scripts.
- Revisión de las migraciones 0001 a 0013, políticas RLS, privilegios y funciones SECURITY DEFINER.
- Comparación entre SPEC.md, coda_spec_v1.md y la implementación actual.
- Búsqueda de patrones de riesgo: secretos, sinks HTML peligrosos, validación de origen, cabeceras y controles de sesión.
- SCA con npm audit --json sobre una copia temporal, sin modificar el repositorio.
- Inspección de .gitignore, estado e historial de Git, build de Cloudflare y trazas locales sin copiar valores sensibles.
- No se ejecutó DAST ni ninguna prueba activa, autenticada o destructiva.

### Limitaciones

- DAST no ejecutado: pendiente de autorización explícita del usuario.
- No se verificó la configuración efectiva de Supabase Cloud (Auth, confirmaciones, RLS desplegada, Storage ni claves).
- No se levantó la aplicación ni se hicieron pruebas de navegador, fuzzing, escaneo de puertos o pruebas autenticadas.
- No se ejecutó supabase db reset ni las pruebas pgTAP; además, phase1_test.sql está desactualizado.
- No hay herramientas SAST/DAST dedicadas instaladas: semgrep, gitleaks, trivy, osv-scanner, checkov, nuclei y zap. Se compensó con revisión manual y npm audit.
- Los archivos de secretos locales se detectaron sin extraer, copiar ni reproducir sus valores.
- No se pudo verificar la existencia de respaldos o CI/CD fuera del repositorio; no hay workflows en .github.
- El estado real de la base de datos desplegada puede diferir del esquema reconstruible desde las migraciones.

### Herramientas utilizadas

- Revisión manual de código y configuración
- npm audit --json (copia temporal C:\Users\Donko\AppData\Local\Temp\opencode\coda-sca)
- git status, git log, git check-ignore, git grep y búsqueda en historial
- PowerShell Select-String y Get-ChildItem para inventario y búsquedas
- Inspección de .cloudflare/output y .cloudflare/state/v3/observability sin copiar datos crudos

## Hallazgos

| ID | Hallazgo | Severidad | Prioridad | Estado |
| --- | --- | --- | --- | --- |
| CODA-001 | Descarga de PDFs accesible sin sesión y sin límite de tasa para anónimos | Alta | P1 | Confirmada |
| CODA-002 | Clave secreta de Supabase almacenada en texto plano en el workspace local | Alta | P1 | Confirmada |
| CODA-003 | Registro público abierto sin confirmación de correo, contrario al modelo de invitación | Media | P2 | Confirmada |
| CODA-004 | Editores pueden alterar asignaciones de colecciones de partituras ajenas | Media | P2 | Confirmada |
| CODA-005 | Ausencia de cabeceras de seguridad globales en respuestas de la aplicación | Media | P2 | Confirmada |
| CODA-006 | Enumeración de cuentas y mensajes internos expuestos en el registro | Baja | P3 | Confirmada |
| CODA-007 | Política de contraseñas inconsistente entre registro e invitación/recuperación | Baja | P3 | Confirmada |
| CODA-008 | Dependencias de compilación con avisos moderados sin parche disponible | Baja | P3 | Confirmada |
| CODA-009 | Falta migración para collections.parent_id (deriva de esquema) | Informativa | P3 | Confirmada |
| CODA-010 | Pruebas pgTAP desactualizadas respecto a las migraciones 0009 a 0013 | Informativa | P3 | Confirmada |

### CODA-001 - Alta - P1 - Confirmada

**Descarga de PDFs accesible sin sesión y sin límite de tasa para anónimos**

- **Categoría:** Control de acceso
- **CWE:** `CWE-862`, `CWE-306`
- **Componentes:** `src/pages/api/partitura/[id]/pdf.ts`, `supabase/migrations/0009_public_pdf_and_multi_instruments.sql`, `src/pages/partitura/[id].astro`
- **Resumen:** El proxy y la RPC de descarga permiten a visitantes anónimos abrir PDFs publicados sin cuenta y sin límite de aperturas, aunque el SPEC y la interfaz prometen lo contrario.

**Descripción**

El endpoint `GET /api/partitura/[id]/pdf` no obtiene ni valida la sesión: crea un cliente SSR y llama a `get_file_for_download`. La migración 0009 concede EXECUTE a `anon` y `authenticated` y elimina la comprobación de cuenta activa para quien no es admin; solo la rama de usuarios con perfil aplica el límite de 100 aperturas por hora y registra `download_events`. Los anónimos no tienen tope ni dejan traza. Como el catálogo es público y expone los UUID de las partituras, la URL directa del PDF funciona sin cuenta aunque la ficha muestre un botón de login. El endpoint descarga el objeto con service role en cada petición. El cambio es deliberado según el comentario de `pdf.ts` y la migración 0009, pero contradice el SPEC y la interfaz; si se decide mantenerlo, debe formalizarse y mitigarse el abuso.

**Ubicaciones**

- src/pages/api/partitura/[id]/pdf.ts:47-74 (GET sin comprobación de sesión; RPC y proxy con service role)
- src/pages/api/partitura/[id]/pdf.ts:82-96 (descarga con service role)
- supabase/migrations/0009_public_pdf_and_multi_instruments.sql:24-112 (RPC pública; límite solo para usuarios con perfil)
- supabase/migrations/0009_public_pdf_and_multi_instruments.sql:112 (GRANT EXECUTE a anon y authenticated)
- src/pages/partitura/[id].astro:223-254 (la UI pide iniciar sesión y anuncia 100 aperturas por hora)
- SPEC.md:18-19,47,157 (requiere cuenta y cuenta activa)

**Evidencia**

- `src/pages/api/partitura/[id]/pdf.ts:54-60` declara que el PDF es público y llama a `get_file_for_download` sin usar `getAuth` ni comprobar `profiles.status`.
- `0009:51-60`: la comprobación de perfil activo solo se usa para decidir si el usuario es admin; no bloquea a suspendidos ni a anónimos.
- `0009:88-102`: el límite de 100/h y el insert en `download_events` solo se ejecutan si `v_uid is not null` y existe perfil. No hay límite por IP ni global.
- `0009:111-112`: `revoke execute ... from public` y `grant execute ... to anon, authenticated`.
- `src/pages/partitura/[id].astro:223-254` exige sesión en la UI y muestra el texto de 100 aperturas; `SPEC.md:47` marca Abrir PDF publicado como No para público.
- `supabase/tests/phase1_test.sql:734-741` aún espera que anónimos y suspendidos no descarguen, pero no se ejecutaron y están desactualizadas.
- No se ejecutó una descarga real; la conclusión se basa en el flujo de código y permisos SQL.

**Impacto**

Cualquier visitante con un UUID publicado puede abrir y descargar PDFs sin cuenta, eludiendo el control de acceso documentado y el límite de 100 aperturas por hora. Permite raspado masivo y consumo de egress/CPU en Workers y Supabase Storage. También quedan cubiertas las cuentas suspendidas, que conservan el acceso propio de un usuario autenticado sin comprobación de estado activo.

**Explotabilidad**

Alta si se mantiene el requisito del SPEC: no requiere credenciales y el UUID se obtiene del catálogo público. No se demostró explotación en un entorno desplegado por la restricción de DAST. Si el equipo acepta PDFs públicos, el riesgo residual es el abuso de recursos y la ausencia de control de tasa anónimo.

**Remediación**

1. Si los PDFs deben requerir cuenta, revocar EXECUTE de `get_file_for_download` a `anon`, exigir sesión en `pdf.ts` y comprobar `private.is_active()` antes de servir, incluso para usuarios no admin.
2. Mantener el límite de 100 aperturas por hora en la RPC para toda cuenta activa y no registrar ni servir descargas de cuentas suspendidas.
3. Si se decide que los PDFs sean públicos, actualizar SPEC y UI, eliminar el mensaje de login y añadir rate limiting anónimo por IP y global en el Worker/Cloudflare, además de alertas de egress.
4. Añadir pruebas de regresión: anónimo sin sesión, cuenta suspendida, límite alcanzado y descarga directa del endpoint.
5. Verificar el comportamiento con DAST cuando se autorice.

**Criterios de aceptación**

- La política de acceso vigente coincide en SPEC, UI, endpoint y RPC.
- Ninguna petición anónima o de cuenta suspendida obtiene el PDF si el modelo sigue siendo privado.
- Existe un límite efectivo y monitorizado para cualquier descarga permitida.

---

### CODA-002 - Alta - P1 - Confirmada

**Clave secreta de Supabase almacenada en texto plano en el workspace local**

- **Categoría:** Gestión de secretos
- **CWE:** `CWE-312`, `CWE-522`
- **Componentes:** `.secrets`, `.dev.vars`, `.secrets.deploy.json`, `scripts/validate-secrets.mjs`, `cloudflare.config.ts`
- **Resumen:** Tres archivos locales contienen la service role key de Supabase en claro. Están ignorados por Git, pero no tienen protección de permisos efectiva en Windows y uno de ellos se genera para cada despliegue.

**Descripción**

El workspace contiene tres archivos con credenciales de Supabase en texto plano, incluida `SUPABASE_SERVICE_ROLE_KEY`, que permite saltar RLS y operar contra Auth, base de datos y Storage. `scripts/validate-secrets.mjs` genera `.secrets.deploy.json` con los valores de URL, anon key y service role key e intenta protegerlo con `mode: 0o600`; en Windows ese modo no equivale a una ACL restrictiva. Los archivos están en `.gitignore` y no se encontraron versionados ni en el historial, pero cualquier copia del directorio, backup, sincronización en nube, herramienta de soporte o malware local puede leerlos.

**Ubicaciones**

- .secrets (clave real; valor no mostrado)
- .dev.vars (clave real; valor no mostrado)
- .secrets.deploy.json (clave real; valor no mostrado)
- scripts/validate-secrets.mjs:257-267 (escritura de los tres valores y mode 0o600)
- .gitignore:15,17,50 (archivos ignorados)

**Evidencia**

- `scripts/validate-secrets.mjs:257-267` escribe `SUPABASE_URL`, `SUPABASE_ANON_KEY` y `SUPABASE_SERVICE_ROLE_KEY` en `.secrets.deploy.json`; `mode: 0o600` no aplica ACL de Windows.
- Inventario local: `.secrets` (186 bytes), `.dev.vars` (186 bytes) y `.secrets.deploy.json` (214 bytes), todos con atributo Archive.
- `git check-ignore -v` confirma que los tres están ignorados por `.gitignore` (líneas 15, 17 y 50).
- `git grep` y la búsqueda en `git log --all -p` no devolvieron valores reales versionados; `.env.example` solo contiene placeholders y `scripts/validate-secrets.mjs` contiene patrones de validación.
- El bundle de `.cloudflare/output` no contiene claves reales y `worker.config.json` declara las variables como secretos sin valores.
- No se copiaron ni imprimieron los valores en este informe ni en los artefactos de evidencia.

**Impacto**

La service role key comprometida permite acceso administrativo total a Supabase: lectura y escritura de datos saltando RLS, gestión de usuarios y acceso a objetos del bucket. En un equipo de desarrollo o en copias de seguridad el riesgo aumenta porque el archivo se sincroniza, comparte o persiste sin control.

**Explotabilidad**

Media. No hay indicios de filtración externa ni de commits con secretos; la explotación requiere acceso al filesystem local, a una copia del workspace o a un backup. Si el equipo o los backups se compartieron, debe asumirse compromiso. No se probó ningún uso de la clave.

**Remediación**

1. Rotar inmediatamente la service role key si el proyecto o el dispositivo se compartieron o existió algún backup no cifrado; idealmente rotarla igualmente por higiene.
2. Eliminar `.secrets.deploy.json` y no generar archivos temporales con secretos; cargar los valores directamente como secretos del Worker mediante el gestor de secretos o CLI.
3. Retirar la service role key del entorno de desarrollo local; usar Supabase local o un proyecto de pruebas con privilegios mínimos.
4. Proteger los archivos restantes con ACL de Windows o un almacén cifrado, y excluirlos de sincronización en nube y copias no cifradas.
5. Añadir un escáner de secretos en pre-commit y CI (gitleaks, trufflehog o equivalente) y bloquear archivos con secretos.
6. Verificar en Cloudflare que el valor desplegado es el rotado.

**Criterios de aceptación**

- La clave anterior ya no es válida en Supabase.
- No hay service role key en archivos planos del workspace ni en backups accesibles.
- El despliegue usa secretos del Worker y existe control automatizado contra commits de secretos.

---

### CODA-003 - Media - P2 - Confirmada

**Registro público abierto sin confirmación de correo, contrario al modelo de invitación**

- **Categoría:** Control de acceso
- **CWE:** `CWE-284`
- **Componentes:** `supabase/migrations/0010_open_signup_folders_audit.sql`, `supabase/config.jsonc`, `src/pages/api/auth/register.ts`, `src/pages/registro.astro`
- **Resumen:** El código y la configuración local habilitan autorregistro sin confirmación de correo, con un trigger que crea un perfil viewer activo; esto contradice el requisito de cuentas solo por invitación.

**Descripción**

La migración 0010 reemplaza `private.handle_new_user()` para crear un perfil activo con rol viewer para cualquier nueva fila en `auth.users`. La configuración local de Supabase tiene `enable_signup: true` y `enable_confirmations: false`, y la aplicación expone `/registro` y `POST /api/auth/register`. Esto contradice el modelo de cuentas solo por invitación del SPEC. La configuración local no demuestra por sí sola el estado de Supabase Cloud; debe verificarse en el panel o con una prueba autorizada.

**Ubicaciones**

- supabase/migrations/0010_open_signup_folders_audit.sql:8-36 (trigger de alta que crea viewer activo)
- supabase/config.jsonc:206,212,261 (enable_signup true, minimum_password_length 6, enable_confirmations false)
- src/pages/api/auth/register.ts:10-79 (POST público de registro)
- src/pages/registro.astro (página de registro)
- SPEC.md:19,192 (cuentas solo por invitación y desactivar registro público)

**Evidencia**

- `0010:8-36` define el alta automática de perfil viewer activo y registra el cambio como registro abierto.
- `supabase/config.jsonc:206` enable_signup true; `:212` minimum_password_length 6; `:261` enable_confirmations false.
- `src/pages/api/auth/register.ts:42-51` usa `supabase.auth.signUp` sin invitación previa y `src/pages/registro.astro` expone el formulario.
- `SPEC.md:19` exige cuentas solo por invitación; `SPEC.md:192` indica desactivar el registro público.
- El commit 393939b y la migración 0010 documentan la apertura como decisión intencional, pero el SPEC y la UI de invitación no se actualizaron.
- No se creó ninguna cuenta real durante la auditoría.

**Impacto**

Si Supabase Cloud mantiene el registro abierto, cualquier persona puede crear cuentas viewer activas sin invitación, abusar del almacenamiento de carpetas o de funciones autenticadas y automatizar altas. Esto facilita el spam y amplía la superficie de ataque. Si el registro en la nube está cerrado, los endpoints quedan latentes y una futura habilitación accidental no tendría control de invitación.

**Explotabilidad**

Depende de la configuración efectiva de Supabase Cloud. En local está habilitado y el código lo soporta; en producción no se verificó. No se realizó una prueba de alta.

**Remediación**

1. Si el modelo debe ser por invitación, desactivar el registro en Supabase Cloud (Auth > Providers / Signups) y en `supabase/config.jsonc`, y retirar `/registro` y `/api/auth/register` o restringirlos a admin.
2. Verificar que la invitación administrativa y la aceptación siguen funcionando con el registro desactivado.
3. Añadir limitación de tasa y CAPTCHA si excepcionalmente se mantiene el registro abierto, además de confirmación de correo obligatoria.
4. Actualizar el SPEC, la UI y las pruebas para reflejar la decisión.

**Criterios de aceptación**

- La configuración de Auth en producción coincide con la política documentada.
- No es posible crear una cuenta fuera del flujo de invitación aprobado.
- Existe una prueba que lo verifica en cada despliegue.

---

### CODA-004 - Media - P2 - Confirmada

**Editores pueden alterar asignaciones de colecciones de partituras ajenas**

- **Categoría:** Control de acceso
- **CWE:** `CWE-269`, `CWE-862`
- **Componentes:** `supabase/migrations/0012_admin_ui_collections_instruments.sql`, `supabase/migrations/0011_collaborators_and_least_privilege.sql`
- **Resumen:** Las políticas RLS de collection_scores solo comprueban private.is_editor(), sin propietario ni admin. Un editor puede insertar, mover o borrar asociaciones de cualquier partitura mediante la API REST.

**Descripción**

La migración 0012 permite a cualquier editor escribir directamente en `collection_scores`. Las policies de INSERT, UPDATE y DELETE solo verifican `private.is_editor()` y que la partitura exista; no limitan la operación a partituras propias ni a administradores. La UI de colecciones está reservada a admin y la edición de partituras a su propietario o admin, pero la API REST de Supabase permite saltar la UI con la anon key pública y el JWT del editor.

**Ubicaciones**

- supabase/migrations/0012_admin_ui_collections_instruments.sql:65-67 (GRANT de escritura a authenticated)
- supabase/migrations/0012_admin_ui_collections_instruments.sql:82-94 (policy insert con private.is_editor())
- supabase/migrations/0012_admin_ui_collections_instruments.sql:96-109 (policy update con private.is_editor())
- supabase/migrations/0012_admin_ui_collections_instruments.sql:111-116 (policy delete con private.is_editor())

**Evidencia**

- `0012:65-67`: `grant select ... to anon, authenticated` y `grant insert, update, delete on public.collection_scores to authenticated`.
- `0012:82-94`: el WITH CHECK del insert solo exige `private.is_editor()` y la existencia de la partitura.
- `0012:96-109`: update usa `using (private.is_editor())`; cualquier editor puede modificar cualquier asociación.
- `0012:111-116`: delete usa `using (private.is_editor())`; cualquier editor puede desasignar cualquier partitura.
- `0011` y `0013` mantienen escrituras directas para varias tablas, aunque en su mayoría con controles de admin o propietario; este es el caso con impacto concreto.
- No se ejecutó ninguna petición REST autenticada; la conclusión es estática.

**Impacto**

Un editor de bajo privilegio puede alterar la organización del catálogo: mover partituras ajenas entre colecciones o quitarlas de ellas, incluyendo partituras de otros usuarios. Esto rompe el modelo de propiedad y puede causar pérdida de organización o manipulación de contenido sin ser admin. No permite leer PDFs privados ni modificar el PDF, pero sí la integridad del catálogo.

**Explotabilidad**

Requiere un JWT de editor válido. En el modelo Supabase, la anon key es pública y la API REST acepta el JWT del usuario; no se requiere acceso a la UI. No se probó en vivo.

**Remediación**

1. Restringir INSERT, UPDATE y DELETE de `collection_scores` a administradores con `private.is_admin()` en USING y WITH CHECK, o como mínimo exigir que `score.uploaded_by = auth.uid()` para editores.
2. Si la gestión de colecciones es solo admin, hacer que el grant de escritura se limite a admin mediante políticas y valorar moverla a RPC.
3. Añadir pruebas pgTAP negativas: editor no puede insertar, actualizar ni borrar asociaciones de partituras ajenas ni de colecciones que no gestiona.
4. Verificar que la UI y el SPEC describen el mismo modelo de permisos.

**Criterios de aceptación**

- Un editor no puede modificar asociaciones fuera de su ámbito mediante REST.
- Un admin conserva la gestión de colecciones.
- Las pruebas negativas cubren insert, update y delete.

---

### CODA-005 - Media - P2 - Confirmada

**Ausencia de cabeceras de seguridad globales en respuestas de la aplicación**

- **Categoría:** Configuración y defensa en profundidad
- **CWE:** `CWE-1021`, `CWE-693`
- **Componentes:** `src/layouts/BaseLayout.astro`, `public/_headers (ausente)`, `.cloudflare/output/v1/workers/default/assets/_headers`, `astro.config.mjs`
- **Resumen:** No hay middleware ni configuración global de CSP, frame-ancestors/X-Frame-Options, HSTS, Permissions-Policy ni Referrer-Policy. El panel admin es enmarcable y la defensa en profundidad frente a XSS es mínima.

**Descripción**

La aplicación SSR no define cabeceras de seguridad globales. El archivo `_headers` generado solo aplica caché a activos estáticos y no cubre documentos HTML ni respuestas de API. Faltan CSP, `frame-ancestors` o X-Frame-Options, HSTS, Permissions-Policy y cabeceras globales de tipo de contenido y referrer. Hay excepciones puntuales en aceptar, invitar y en las respuestas de PDF/API, pero no protegen el resto, incluido el panel admin.

**Ubicaciones**

- src/layouts/BaseLayout.astro:28 (script inline de tema)
- src/layouts/BaseLayout.astro:40-48 (Google Fonts; sin meta CSP)
- public/_headers (no existe)
- .cloudflare/output/v1/workers/default/assets/_headers (solo regla de caché para /_astro/*)
- src/pages/aceptar.astro:8-9 y src/pages/admin/invitar.astro:15-16 (Referrer-Policy puntual)

**Evidencia**

- El `_headers` compilado contiene únicamente `/_astro/*` con `Cache-Control: public, max-age=31536000, immutable`.
- No existe `public/_headers` ni middleware de cabeceras en `src/`.
- `BaseLayout.astro:28` contiene un script inline de tema y `:40-48` carga hojas de Google Fonts; no hay meta CSP.
- No se encontraron `Content-Security-Policy`, `X-Frame-Options`, `Strict-Transport-Security` ni `Permissions-Policy` en el proyecto.
- `aceptar.astro:8-9` y `admin/invitar.astro:15-16` sí fijan `Cache-Control` y `Referrer-Policy`, y `pdf.ts` fija `nosniff` y `no-store`; son coberturas parciales.
- No se consultó un despliegue real; el análisis se basa en el código y el build local.
- SPEC.md:232 incluye las cabeceras CSP entre las pruebas de seguridad esperadas.

**Impacto**

Un sitio atacante puede incrustar el panel admin en un iframe y superponer controles para inducir acciones con la sesión de un administrador. La verificación isSameOrigin no impide el clickjacking porque la petición dentro del iframe conserva el origen legítimo. La falta de CSP elimina una barrera clave frente a XSS e inyección de recursos; la falta de HSTS y de cabeceras globales reduce la defensa en profundidad.

**Explotabilidad**

Media. El clickjacking requiere que la víctima visite una página atacante y complete una acción en el iframe; las acciones admin relevantes usan POST y Origin check, pero el clic fraudulento puede generarse desde el propio iframe. No se probó en navegador. La explotación de XSS no está demostrada porque no se encontraron sinks peligrosos.

**Remediación**

1. Añadir un middleware de Astro o una capa en el Worker que aplique a todas las respuestas HTML/API: CSP, frame-ancestors none, X-Frame-Options DENY, X-Content-Type-Options nosniff, Referrer-Policy strict-origin-when-cross-origin y Permissions-Policy restrictiva.
2. Activar HSTS en el dominio y subdominios cuando todo el tráfico sea HTTPS.
3. Definir la CSP con nonces o hashes para el script inline de tema; evitar unsafe-inline en scripts y, si se mantienen Google Fonts, incluirlas explícitamente o autoalojarlas.
4. Aplicar no-store en respuestas autenticadas sensibles y mantener las excepciones actuales de aceptar e invitar.
5. Verificar las cabeceras reales en el despliegue y con DAST tras autorización.

**Criterios de aceptación**

- Todas las respuestas HTML incluyen CSP, frame-ancestors/X-Frame-Options, nosniff, Referrer-Policy y Permissions-Policy.
- El dominio responde con HSTS en producción.
- La CSP no usa unsafe-inline para scripts y el tema sigue funcionando.

---

### CODA-006 - Baja - P3 - Confirmada

**Enumeración de cuentas y mensajes internos expuestos en el registro**

- **Categoría:** Manejo de errores y privacidad
- **CWE:** `CWE-204`, `CWE-209`
- **Componentes:** `src/pages/api/auth/register.ts`
- **Resumen:** El registro responde que un correo ya está registrado y, en otros errores, devuelve el mensaje original de Supabase.

**Descripción**

`POST /api/auth/register` distingue explícitamente el caso de correo ya registrado y lo muestra en la URL de vuelta. En errores no cubiertos, devuelve `error.message` de Supabase, que puede revelar detalles internos o de rate limiting. El endpoint de login revisado sí usa un mensaje genérico.

**Ubicaciones**

- src/pages/api/auth/register.ts:53-68

**Evidencia**

- `register.ts:56-60`: si el estado es 422 o el mensaje coincide con already registered, already exists o user already, redirige con «Ese correo ya está registrado. Prueba a iniciar sesión.».
- `register.ts:67`: en otros casos devuelve `error.message` sin filtrar.
- `register.ts:54` registra el error completo en el log del servidor.

**Impacto**

Un atacante puede comprobar si un correo tiene cuenta, facilitando phishing o fuerza bruta dirigida. Los mensajes internos pueden revelar detalles de implementación. El impacto se reduce si el registro se desactiva.

**Explotabilidad**

Alta si el registro está abierto; el mensaje es directamente observable en la redirección. No se realizó la prueba dinámica.

**Remediación**

1. Usar un mensaje genérico para cualquier fallo de alta y no revelar si el correo existe; registrar el motivo real solo en el servidor.
2. No devolver `error.message` al usuario; mapear a mensajes controlados.
3. Aplicar rate limiting y CAPTCHA al registro si se mantiene abierto.

**Criterios de aceptación**

- La respuesta pública del registro es indistinguible para correo nuevo, existente o inválido.
- Ningún mensaje interno de Supabase llega al usuario.

---

### CODA-007 - Baja - P3 - Confirmada

**Política de contraseñas inconsistente entre registro e invitación/recuperación**

- **Categoría:** Autenticación
- **CWE:** `CWE-521`
- **Componentes:** `src/pages/api/auth/register.ts`, `src/pages/api/auth/accept.ts`, `supabase/config.jsonc`
- **Resumen:** El registro acepta 8 caracteres, la invitación y recuperación exigen 12 y la configuración local de Supabase permite 6. No hay una política única.

**Descripción**

La validación de contraseña no es uniforme. El registro autoasistido acepta desde 8 caracteres; la activación de cuenta y recuperación exigen 12 en la aplicación; la configuración local de Supabase fija el mínimo en 6. Esto permite cuentas más débiles por la vía de registro y genera una expectativa incorrecta en la UI. Si Supabase Cloud tiene un mínimo distinto, el servidor de Auth es la última barrera.

**Ubicaciones**

- src/pages/api/auth/register.ts:31-33 (mínimo 8)
- src/pages/api/auth/accept.ts:39-41 (mínimo 12)
- src/pages/aceptar.astro:59-60 (texto de 12 caracteres)
- supabase/config.jsonc:212 (minimum_password_length 6)
- SPEC.md:195 (mínimo 12)

**Evidencia**

- `register.ts:31-33` rechaza solo contraseñas de menos de 8 caracteres.
- `accept.ts:39-41` exige 12 caracteres.
- `aceptar.astro:59-60` indica 12 caracteres.
- `supabase/config.jsonc:212` fija minimum_password_length en 6.
- `SPEC.md:195` exige mínimo 12 caracteres.

**Impacto**

Las cuentas creadas por registro pueden tener contraseñas más débiles que las invitadas, aumentando el riesgo de fuerza bruta o credential stuffing. La inconsistencia también complica la auditoría y la experiencia de usuario.

**Explotabilidad**

Baja. Requiere interacción de la víctima o reutilización de contraseñas filtradas; el registro abierto es el facilitador principal.

**Remediación**

1. Unificar el mínimo en 12 caracteres en registro, aceptación, recuperación y configuración de Supabase Auth.
2. Alinear el mensaje de la UI y el SPEC con la política única.
3. Opcionalmente, comprobar contraseñas filtradas en el alta si el plan de Supabase lo permite.

**Criterios de aceptación**

- Todas las vías de alta y cambio de contraseña aplican el mismo mínimo.
- La configuración de Supabase Cloud y la del repositorio coinciden.

---

### CODA-008 - Baja - P3 - Confirmada

**Dependencias de compilación con avisos moderados sin parche disponible**

- **Categoría:** Dependencias
- **CWE:** `CWE-116`, `CWE-674`
- **Componentes:** `package.json`, `package-lock.json`
- **Resumen:** npm audit reporta 5 avisos moderados en la cadena astro, svgo, css-select y css-what. No se encontró ruta de ejecución en el Worker ni parche forward; npm solo propone un downgrade mayor de Astro.

**Descripción**

El análisis SCA en una copia temporal reporta 5 vulnerabilidades moderadas, 0 altas y 0 críticas, todas en la cadena de compilación `astro@7.5.1`, `svgo@4.1.0`, `css-select@6.0.0`, `css-what@7.0.0`. Los avisos de `css-what` corresponden a GHSA-4x64-245j-54h4, GHSA-2xp8-p559-r942 y GHSA-9j36-46c5-8qff. npm no ofrece un parche compatible hacia adelante y propone bajar a Astro 5.15.9, un cambio semver-major que no debe aplicarse a ciegas. No se encontraron referencias a svgo o css-what en el bundle de producción del Worker ni en sus sourcemaps.

**Ubicaciones**

- package.json
- package-lock.json
- C:\Users\Donko\AppData\Local\Temp\opencode\coda-sca\audit.json (copia temporal del resultado)

**Evidencia**

- npm audit --json en copia temporal: 5 moderate, 0 high, 0 critical.
- Cadena afectada: astro@7.5.1, svgo@4.1.0, css-select@6.0.0, css-what@7.0.0.
- Advisories: GHSA-4x64-245j-54h4 (CWE-116), GHSA-2xp8-p559-r942 (CWE-674) y GHSA-9j36-46c5-8qff (CWE-674), los tres con severidad moderada.
- La corrección sugerida por npm es astro@5.15.9, un downgrade semver-major; no se aplicó.
- Búsqueda en .cloudflare/output: sin svgo ni css-what en el bundle del Worker ni en sourcemaps.
- Resultado crudo sanitizado en security-audit/raw/npm-audit.json.

**Impacto**

El riesgo se limita al proceso de compilación si se procesan SVG no confiables. Al no existir ruta de ejecución identificada en el Worker desplegado, el impacto en producción parece bajo; una futura actualización de dependencias o un cambio en el pipeline podría cambiar esa exposición.

**Explotabilidad**

Baja en el estado actual: no se encontró una ruta de entrada de SVG no confiable en tiempo de ejecución. El aviso proviene de dependencias transitivas de build.

**Remediación**

1. Seguir los avisos de Astro y actualizar a la primera versión que incluya svgo/css-what corregidos.
2. No aplicar el downgrade a Astro 5.15.9 sin evaluar compatibilidad; no es un parche forward.
3. Evitar procesar SVG de origen no confiable durante el build y revisar si algún activo acepta SVG subido por usuarios.
4. Añadir npm audit o osv-scanner en CI con revisión periódica.

**Criterios de aceptación**

- No hay avisos altos o críticos en producción.
- Existe seguimiento documentado de los avisos moderados y un plan de actualización.
- El pipeline no procesa SVG no confiables.

---

### CODA-009 - Informativa - P3 - Confirmada

**Falta migración para collections.parent_id (deriva de esquema)**

- **Categoría:** Integridad y mantenibilidad
- **CWE:** No aplica
- **Componentes:** `src/lib/catalog.ts`, `src/components/SiteHeader.astro`, `src/pages/admin/index.astro`, `supabase/migrations/0012_admin_ui_collections_instruments.sql`
- **Resumen:** El código usa collections.parent_id para subcarpetas, pero ninguna migración crea la columna. Una base reconstruida desde cero fallaría y el esquema desplegado no es reproducible.

**Descripción**

La UI y el catálogo consultan y escriben `collections.parent_id` para gestionar subcarpetas, pero las migraciones 0001 a 0013 no crean esa columna. Si la base de producción la tiene, fue aplicada por fuera de las migraciones; si no la tiene, esas consultas fallan. En ambos casos hay deriva de esquema y una instalación limpia no reproduce el entorno actual.

**Ubicaciones**

- src/lib/catalog.ts:42
- src/components/SiteHeader.astro:77-79
- src/lib/types.ts:24
- src/pages/admin/index.astro:290,311,370,391,914
- supabase/migrations/ (ninguna migración contiene parent_id en collections)

**Evidencia**

- `src/lib/catalog.ts:42` selecciona `id,name,slug,parent_id` de `collections`.
- `src/components/SiteHeader.astro:77-79` usa `parent_id` para la navegación.
- `src/pages/admin/index.astro:290-311` y `:351-391` leen y escriben `parent_id` al crear y editar carpetas.
- Búsqueda en supabase/migrations: ninguna definición de `parent_id` en `public.collections`.
- No se ejecutó `supabase db reset` ni se inspeccionó la base desplegada.

**Impacto**

No es una vulnerabilidad por sí solo, pero impide reconstruir y probar el esquema, puede romper el catálogo y el panel admin, y dificulta auditar RLS y migraciones. Las pruebas de seguridad sobre una base limpia no cubrirían la estructura real.

**Explotabilidad**

No aplica como vulnerabilidad explotable. Es un defecto de integridad y reproducibilidad.

**Remediación**

1. Crear una migración que añada `parent_id uuid` a `public.collections` con clave foránea, índice y regla de borrado acordada (por ejemplo ON DELETE SET NULL), y validar que solo exista un nivel de anidamiento.
2. Revisar RLS, búsquedas y borrados que dependan de subcarpetas y actualizar el SPEC.
3. Ejecutar `supabase db reset` y pgTAP en una base limpia para confirmar que el esquema se reconstruye.
4. Verificar el esquema real de producción antes de aplicar la migración.

**Criterios de aceptación**

- Una base nueva creada solo con migraciones soporta creación y navegación de subcarpetas.
- El esquema desplegado y el repositorio coinciden.

---

### CODA-010 - Informativa - P3 - Confirmada

**Pruebas pgTAP desactualizadas respecto a las migraciones 0009 a 0013**

- **Categoría:** Aseguramiento
- **CWE:** No aplica
- **Componentes:** `supabase/tests/phase1_test.sql`
- **Resumen:** phase1_test.sql sigue esperando que anónimos y suspendidos no descarguen PDFs y que la tercera carpeta falle. No cubre colecciones, collection_scores ni colaboradores, por lo que no detecta regresiones como CODA-004.

**Descripción**

Las pruebas SQL fueron escritas para un modelo anterior de invitación, límite de carpetas y PDF privado. Las migraciones 0009 y 0010 cambiaron esas reglas y 0011 a 0013 añadieron colaboradores, colecciones, etiquetas y collection_scores sin pruebas equivalentes. Las pruebas actuales no reflejan el comportamiento real y no cubren los permisos nuevos.

**Ubicaciones**

- supabase/tests/phase1_test.sql:684 (tercera carpeta debe fallar)
- supabase/tests/phase1_test.sql:734-741 (anónimo y suspendido no descargan PDF)
- supabase/migrations/0009_public_pdf_and_multi_instruments.sql
- supabase/migrations/0010_open_signup_folders_audit.sql

**Evidencia**

- `phase1_test.sql:734-741` espera que un anónimo y un usuario suspendido no puedan obtener el archivo, en contradicción con 0009.
- `phase1_test.sql:684` espera un error al crear una tercera carpeta, mientras 0010 elimina el límite artificial.
- No se encontraron pruebas para `collection_scores`, `collections`, `collaborators` ni para las policies de 0012.
- No se ejecutaron las pruebas durante esta auditoría.

**Impacto**

Genera falsa confianza: si se ejecutaran, fallarían por expectativas obsoletas, y si se actualizaran solo para pasar, podrían seguir sin cubrir las reglas de seguridad vigentes. Regresiones como CODA-004 o la descarga anónima no serían detectadas.

**Explotabilidad**

No aplica como vulnerabilidad explotable. Es una debilidad de aseguramiento y mantenimiento.

**Remediación**

1. Actualizar phase1_test.sql o reemplazarlo por una suite alineada con 0009 a 0013.
2. Cubrir: descarga anónima/autenticada/suspendida, límite de tasa, registro, permisos de colecciones y collection_scores, colaboradores, etiquetas y subcarpetas.
3. Añadir pruebas negativas para editores y suspendidos, incluyendo CODA-004.
4. Ejecutar la suite en CI sobre una base limpia y mantener SPEC y código sincronizados.

**Criterios de aceptación**

- La suite pasa sobre una base reconstruida con las migraciones actuales.
- Las regresiones de acceso críticas tienen pruebas negativas.
- El SPEC y las pruebas reflejan la política aceptada.

---

## Plan de remediación

Orden propuesto para reducir primero el riesgo explotable y después el riesgo residual.

### Inmediato (P1)

- CODA-002: rotar la service role key, retirarla de archivos locales y usar secretos del Worker.
- CODA-001: decidir si los PDFs requieren cuenta y aplicar la política acordada con límite de tasa y comprobación de cuenta activa.

### Corto plazo (P2)

- CODA-003: verificar Supabase Cloud y cerrar el registro público si el modelo es por invitación.
- CODA-004: restringir collection_scores a admin o al propietario de la partitura y añadir pruebas negativas.
- CODA-005: añadir middleware de cabeceras de seguridad y CSP; verificar en despliegue.

### Planificado (P3)

- CODA-006 y CODA-007: unificar mensajes de error y política de contraseñas en 12 caracteres.
- CODA-008: seguir avisos de dependencias y actualizar Astro cuando haya parche.
- CODA-009 y CODA-010: añadir migración de parent_id y actualizar la suite pgTAP y el SPEC.
- Observaciones: evaluar MFA para admins, limpiar trazas locales y verificar respaldos/CI.

### Antes de cerrar la auditoría

- Solicitar autorización explícita para DAST y ejecutar las pruebas acordadas sobre un entorno autorizado.
- Revisar las cabeceras y la configuración real de Supabase Cloud tras las correcciones.

## Observaciones adicionales

### SPEC y código divergen en varios puntos

SPEC.md y coda_spec_v1.md son idénticos, pero el código incorpora PDF público y registro abierto (0009 y 0010), escribe directamente en tablas en lugar de usar solo RPC (0011 a 0013), cambia R2 por Supabase Storage y añade subcarpetas fuera del alcance inicial. No todo es vulnerabilidad, pero la documentación ya no sirve como fuente fiable de requisitos de seguridad. Hay que decidir el modelo y sincronizar SPEC, UI, migraciones y pruebas.

### Trazas locales de Cloudflare con URL del proyecto Supabase

El almacén local .cloudflare/state/v3/observability contiene trazas con el host del proyecto Supabase (referencia redactada como <project-ref>.supabase.co). No se encontraron claves reales ni JWT en esas trazas. .cloudflare/ está ignorado por Git; conviene limpiarlo antes de compartir el workspace o empaquetarlo.

### MFA no exigido para administradores de la aplicación

La configuración local de Supabase tiene MFA TOTP desactivado y el login de la aplicación es solo con contraseña. El SPEC exige 2FA para cuentas de infraestructura, no para admins de la app. Se recomienda MFA o SSO para cuentas admin, especialmente tras el hallazgo CODA-002.

### Escrituras directas a tablas y superficie de API

Las migraciones 0011 a 0013 conceden INSERT, UPDATE y DELETE directos a authenticated en varias tablas. La mayoría de las policies comprueban admin o propietario, pero amplían la superficie frente al modelo RPC-only del SPEC. CODA-004 es el caso concreto de impacto; conviene revisar el resto con pruebas negativas.

### No se encontró automatización de respaldo ni CI/CD en el repositorio

No hay workflows en .github que evidencien el respaldo automático exigido por el SPEC. Puede existir una configuración externa no versionada; debe verificarse fuera del repositorio y documentarse.

### Observabilidad habilitada

Cloudflare observability está habilitado en la configuración local. Los logs de errores de Supabase pueden contener detalles útiles para depurar; conviene revisar retención, acceso y que no se registren secretos ni datos personales innecesarios.

## Pruebas dinámicas pendientes de autorización

**Estado:** PENDIENTE DE AUTORIZACIÓN

No se ejecutaron pruebas activas sin autorización explícita.

### Datos necesarios para DAST

- URL o URLs objetivo y confirmación de que se puede atacar ese entorno.
- Método para arrancar la aplicación (comando, puerto, variables necesarias) y si se usará Cloudflare, Supabase local o un entorno de staging.
- Infraestructura y base de datos: si se permiten inserciones, modificaciones o borrado de datos, y si existe backup restaurable.
- Credenciales de prueba para viewer, editor y admin, o instrucciones para crearlas.
- Ventana horaria, límites de carga y contacto de emergencia.
- Alcance permitido: autenticación, IDOR/acceso a PDFs, RLS vía REST, CSRF, cabeceras, clickjacking, enumeración y fuzzing de parámetros.

## Evidencia y reproducibilidad

Artefactos de la auditoría:

- [hallazgos.json](hallazgos.json): fuente única de datos, conteos, hallazgos, controles, observaciones y plan.
- [INFORME-DETALLADO.md](INFORME-DETALLADO.md): este informe.
- [RESUMEN-EJECUTIVO.html](RESUMEN-EJECUTIVO.html): resumen visual autocontenido.
- [raw/npm-audit.json](raw/npm-audit.json): salida de `npm audit` en copia temporal, normalizada a UTF-8.
- [raw/sca-resumen.txt](raw/sca-resumen.txt): resumen de SCA y herramientas disponibles.
- [raw/secretos-detectados.txt](raw/secretos-detectados.txt): inventario de secretos sin valores.
- [raw/cabeceras.txt](raw/cabeceras.txt): evidencia de cabeceras y `_headers` compilado.
- [raw/contexto-git.txt](raw/contexto-git.txt): estado, historial reciente e ignores.
- [raw/.gitignore](raw/.gitignore): ignora todo el contenido crudo local.

Los valores reales de las claves no se copiaron en ningún artefacto. Las trazas locales de `.cloudflare` no se incluyeron; solo se documentó que contienen la URL del proyecto Supabase.

*Informe generado el 18 de diciembre de 2026 a partir de hallazgos.json.*

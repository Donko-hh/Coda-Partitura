# Progreso de la auditoría

**Proyecto:** Coda, archivo digital de partituras  
**Fecha:** 2026-12-18  
**Fase actual:** entrega de artefactos estáticos completada; DAST pendiente de autorización explícita.

## Estado

| Fase | Estado | Notas |
| --- | --- | --- |
| Reconocimiento de repositorio y dependencias | Completada | Estructura, stack, Git, SPEC, configuración local y Cloudflare. |
| Revisión estática de código y APIs | Completada | Sesiones, autorización, validación de origen, redirecciones, HTML, cabeceras y manejo de errores. |
| Revisión de Supabase | Completada a nivel de repositorio | Migraciones 0001 a 0013, RLS, privilegios, RPCs, Auth y Storage. La configuración efectiva de Supabase Cloud no se verificó. |
| SCA | Completada | `npm audit` en copia temporal: 5 avisos moderados, 0 altos y 0 críticos. |
| Revisión de secretos | Completada | Archivos locales detectados sin copiar valores; sin secretos reales en Git ni en el bundle. |
| Revisión de cabeceras y build | Completada | Sin cabeceras de seguridad globales; `_headers` solo cubre activos estáticos. |
| Hallazgos y remediación | Completada | 10 hallazgos confirmados en `hallazgos.json`. |
| Informe detallado y resumen HTML | Completado | Generados desde `hallazgos.json`. |
| DAST | Pendiente de autorización | No se ejecutaron pruebas activas. |

## Hallazgos registrados

| ID | Severidad | Prioridad | Estado | Título |
| --- | --- | --- | --- | --- |
| CODA-001 | ALTA | P1 | CONFIRMADA | Descarga de PDFs accesible sin sesión y sin límite de tasa para anónimos |
| CODA-002 | ALTA | P1 | CONFIRMADA | Clave secreta de Supabase almacenada en texto plano en el workspace local |
| CODA-003 | MEDIA | P2 | CONFIRMADA | Registro público abierto sin confirmación de correo, contrario al modelo de invitación |
| CODA-004 | MEDIA | P2 | CONFIRMADA | Editores pueden alterar asignaciones de colecciones de partituras ajenas |
| CODA-005 | MEDIA | P2 | CONFIRMADA | Ausencia de cabeceras de seguridad globales en respuestas de la aplicación |
| CODA-006 | BAJA | P3 | CONFIRMADA | Enumeración de cuentas y mensajes internos expuestos en el registro |
| CODA-007 | BAJA | P3 | CONFIRMADA | Política de contraseñas inconsistente entre registro e invitación/recuperación |
| CODA-008 | BAJA | P3 | CONFIRMADA | Dependencias de compilación con avisos moderados sin parche disponible |
| CODA-009 | INFORMATIVA | P3 | CONFIRMADA | Falta migración para `collections.parent_id` (deriva de esquema) |
| CODA-010 | INFORMATIVA | P3 | CONFIRMADA | Pruebas pgTAP desactualizadas respecto a las migraciones 0009 a 0013 |

Resumen: 10 hallazgos confirmados (2 ALTA, 3 MEDIA, 3 BAJA, 2 INFORMATIVA; 0 CRÍTICA). Prioridad: 2 P1, 3 P2, 5 P3.

## Artefactos

- `security-audit/hallazgos.json`: fuente única con metadatos, hallazgos, controles observados, observaciones, plan y estado DAST.
- `security-audit/INFORME-DETALLADO.md`: informe completo derivado de `hallazgos.json`.
- `security-audit/RESUMEN-EJECUTIVO.html`: resumen autocontenido, responsive, accesible y con tema claro/oscuro.
- `security-audit/raw/.gitignore`: ignora todo el contenido crudo local.
- `security-audit/raw/npm-audit.json`: salida de `npm audit` en copia temporal, normalizada a UTF-8 y sin secretos.
- `security-audit/raw/sca-resumen.txt`: resumen de SCA y herramientas.
- `security-audit/raw/secretos-detectados.txt`: inventario y búsquedas de secretos sin valores.
- `security-audit/raw/cabeceras.txt`: evidencia de cabeceras y `_headers` compilado.
- `security-audit/raw/contexto-git.txt`: estado, historial reciente e ignores.

## Verificaciones realizadas

- Conteos de severidad, estado y prioridad validados con Node contra `meta.resumen`; 10 artículos y 10 filas de índice en HTML y Markdown.
- Sin valores de secretos en los artefactos; `.secrets`, `.dev.vars` y `.secrets.deploy.json` siguen ignorados por Git.
- Sin cambios fuera de `security-audit/`; los cambios preexistentes (`src/layouts/BaseLayout.astro`, `src/pages/index.astro`, `Descargas - Acceso directo.lnk`) no se tocaron.
- HTML revisado con Chrome headless/CDP a 390 px, 768 px y 1440 px: sin desbordamiento horizontal (scrollWidth igual al viewport), índice apilado en móvil, tema claro/oscuro y botón de cambio comprobados.
- `raw/` contiene solo evidencia sanitizada; las trazas SQLite de `.cloudflare` no se copiaron.

## Pendiente

- DAST: requiere autorización explícita del usuario, URL y método de arranque, infraestructura y base de datos, credenciales de prueba, ventana y alcance permitido.
- Verificación de la configuración efectiva de Supabase Cloud y de las cabeceras del despliegue real.
- Revisión de respaldos y CI/CD fuera del repositorio.

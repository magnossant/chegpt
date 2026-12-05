# CHEGPT

Chat privado de solicitudes respondidas manualmente. No hay generación de respuestas por IA ni registro público. El código está preparado para Next.js, TypeScript, Supabase (Auth/Postgres/Realtime/Storage) y Vercel.

## Arquitectura

- **Next.js App Router + TypeScript + Tailwind CSS**: rutas privadas, interfaz adaptable y endpoints de servidor.
- **Supabase Auth**: aprovisionamiento manual de las dos cuentas; no se implementa signup. Roles en `profiles`, inaccesibles para autoasignación.
- **Postgres + RLS**: conversaciones y mensajes vinculados a los dos roles. Funciones SQL transaccionales hacen cumplir una solicitud por conversación incluso tras recargar.
- **Supabase Realtime**: suscripción a cambios en mensajes y conversaciones para ambas interfaces.
- **Supabase Storage**: bucket privado y descargas con URLs firmadas temporales.
- **Vercel**: alojamiento Next.js. No se usa un generador externo ni se almacena el contenido de mensajes fuera de Supabase.

### Datos

`profiles` extiende `auth.users` con rol; `conversations` contiene propietario, título, estado y el bloqueo persistente; `messages` guarda contenido y autor; `attachments` almacena metadatos de objetos privados; `reactions` registra la valoración única por persona/mensaje; `terms_acceptances` conserva la versión y fecha de aceptación. Migración SQL versionada en `supabase/migrations/`.

### Realtime

El cliente escucha eventos Postgres para la conversación seleccionada. Cambios de mensajes recargan historial y adjuntos; cambios de conversación actualizan estado. Los eventos no sustituyen autorización: las lecturas siempre están sujetas a RLS. Realtime está habilitado para las tablas necesarias en la migración.

### Interfaces

`/chat` es el espacio del usuario (historial, conversación, archivos, valoraciones y términos). `/admin` es una ruta independiente, autorizada en servidor por rol; incluye bandeja, búsqueda, estado de atención y editor Markdown. Las API vuelven a verificar sesión y rol; RLS es la última barrera.

## Requisitos/costos

Node.js 20+, una instancia Supabase y un proyecto Vercel. Supabase y Vercel tienen planes gratuitos sujetos a límites, retención y disponibilidad que pueden cambiar; verificar sus precios y cuotas actuales antes de producción. Storage, tráfico de realtime, backups/retención y funciones de Auth pueden requerir un plan pago según uso. Dominio personalizado es opcional. No hay credenciales incluidas.

## Instalar y configurar

1. Cloná el repositorio y ejecutá `npm install`.
2. Creá un proyecto Supabase. En **Authentication → Providers / Sign in**, habilitá Email, deshabilitá nuevos registros y configurá URLs de redirección para desarrollo y producción. No habilites signup público.
3. En **Project Settings → API**, copiá Project URL y publishable/anon key; creá `.env.local` basado en `.env.example`. La service role key solo es necesaria para tareas administrativas manuales y nunca debe exponerse al navegador.
4. Aplicá `supabase/migrations/202612050001_chegpt.sql` con Supabase CLI (`supabase link` y `supabase db push`) o SQL Editor.
5. En Authentication → Users, creá las dos cuentas con correos controlados por ustedes y contraseñas seguras. No se proveen credenciales. Confirmá los usuarios y luego asigná sus roles como se indica abajo.
6. Ejecutá localmente: `npm run dev`. Para validación: `npm run typecheck` y `npm run build`.

### Asignar las dos cuentas

Después de crear usuarios en Supabase Auth, ejecutá como propietario en SQL Editor, sustituyendo ambos UUID por los IDs reales que aparecen en Authentication → Users. No compartas service role key ni contraseñas. El trigger crea el perfil con rol `user`; la segunda instrucción promueve únicamente la cuenta designada.

```sql
-- Encontrá UUIDs con: SELECT id, email FROM auth.users;
UPDATE public.profiles SET role = 'admin' WHERE id = 'UUID-DE-LA-CUENTA-ADMIN';
-- La cuenta del usuario permanece en role='user'.
```

La aplicación no incluye una ruta de alta. Añadí solo las dos cuentas permitidas; deshabilitá el alta en Auth y protegé el acceso al dashboard Supabase.

### Variables

`NEXT_PUBLIC_SUPABASE_URL` y `NEXT_PUBLIC_SUPABASE_ANON_KEY` se usan en cliente bajo RLS. `SUPABASE_SERVICE_ROLE_KEY` es secreto de servidor y no se utiliza en rutas de navegador; nunca debe publicarse ni subirse al repositorio. La creación/provisión se realiza desde el panel de Supabase, no desde CHEGPT.

### Archivos privados

La migración crea el bucket privado `private-files`. Solo JPG/JPEG, PNG, WEBP, PDF, DOCX, XLSX y TXT con máximo 10 MiB por objeto; hasta cinco adjuntos por envío en UI. Storage valida MIME y tamaño y limita el path al ID autenticado. Configurá análisis antimalware externo antes de permitir archivos no confiables en producción; Supabase Storage no sustituye un antivirus. Los enlaces de descarga expiran en una hora.

### Desplegar en Vercel

Importá el repo en Vercel, establecé las tres variables de entorno por ambiente y desplegá. Agregá el dominio de Vercel en Supabase Auth → URL Configuration (Site URL y Redirect URLs). Ejecutá migraciones contra el proyecto de producción antes de enviar tráfico. No es posible publicar desde este repositorio sin acceso y configuración de las cuentas externas.

## Pruebas de aceptación

Con dos sesiones/navegadores separados y las dos cuentas provisionadas:

- Usuario entra, acepta términos, crea conversaciones, renombra/elimina, envía texto y adjuntos; el envío único bloquea el composer en esa conversación después de recarga.
- Admin abre `/admin`, ve la solicitud por Realtime, cambia estado a atención, escribe varias respuestas Markdown y adjunta archivos; el usuario ve los cambios en tiempo real y puede reaccionar.
- Verificá que el usuario recibe 403 en `/admin` y no puede consultar conversaciones ajenas; intentá operaciones no autorizadas directamente contra PostgREST/Storage como comprobación de RLS.
- Probá recuperación de contraseña con el enlace de correo, conexión caída/restablecida, móvil, límites/formato de archivos y enlaces firmados vencidos.

## Alcance y operación pendiente

La integración real requiere crear el proyecto Supabase, aplicar migración, provisionar identidades, configurar secretos y ejecutar el despliegue. No se afirma que estas acciones externas hayan ocurrido ni que se hayan ejecutado pruebas de integración desde este entorno. Para producción, activar backups según el plan, configurar monitoreo y añadir escaneo antivirus de adjuntos. No hay cobro, suscripción ni respuesta automática; la frase Cena Romántica es únicamente texto.

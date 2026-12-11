# EducFlow AI

Aplicación Flutter de gestión académica personal para Android y web/PWA. Firebase Authentication mantiene las sesiones; Firebase AI Logic, Firestore, Supabase y las Edge Functions cubren partes distintas del funcionamiento actual.

## Requisitos e instalación

- Flutter con Dart compatible con `^3.13.1` (véase `pubspec.yaml`).
- Android Studio y Android SDK para Android; Java 17 para la configuración Gradle actual.
- Firebase CLI para publicar Hosting y acceso autorizado a los proyectos externos.
- Configuración de Firebase, Supabase y secretos de backend existentes. Las credenciales administrativas no forman parte del repositorio.

Desde la raíz del repositorio:

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d <device-id>
```

`pubspec.lock` fija las versiones resueltas. Las pruebas de `test/` se conservan localmente durante la preparación Git, pero no forman parte del conjunto previsto para GitHub; en un clon sin ellas, `flutter test` no valida la suite histórica.

## Configuración de servicios

`lib/firebase_options.dart`, `firebase.json`, `.firebaserc` y `android/app/google-services.json` contienen la configuración cliente del proyecto principal Firebase `educflow-ai`. `lib/main.dart` inicializa el proyecto principal de Supabase y utiliza tokens de Firebase Authentication para el cliente Supabase. Las claves cliente son publicables; nunca se debe añadir una clave de servicio ni un secreto de firma.

El código actual no exige variables de entorno para iniciar Flutter: los identificadores y claves publicables están en la configuración cliente. El backend depende de configuración externa: Firebase Authentication, App Check, políticas de Storage para `ocr-temp`, funciones `ocr-process` y `chat-crypto`, secretos de cifrado de chat, y esquema/RLS de Supabase. No se documentan aquí valores secretos. La importación OCR usa el bucket `ocr-temp`.

El cliente productivo invoca `ocr-process`. La fuente de referencia recuperada se conserva en `supabase/functions/ocr-process/`, pero su presencia local no sustituye la comparación con la versión desplegada ni la verificación de secretos de Google Cloud Vision, identidad Firebase y cuotas del entorno remoto.

`config/ocr_integrated_production.json` habilita la sesión diferenciada, Realtime sin DELETE, el modo de piloto privado y los OCR integrados. Es el perfil de la candidata `0.1.3+7` para APK y PWA. La transición y su autorización están descritas en la [entrega de la fase 2.8](docs/fase_2_8_correcciones_consolidadas.md).

```sh
flutter build apk --release --flavor production --dart-define-from-file=config/ocr_integrated_production.json
flutter build web --release --dart-define-from-file=config/ocr_integrated_production.json
```

Los flags del cliente no omiten los controles del backend. Toda cuenta Firebase válida con rol `authenticated` puede importar horarios automáticamente; el UID se deriva del JWT y la tabla administrativa se conserva únicamente para bloqueos excepcionales, temporales o permanentes. Ambos OCR mantienen autenticación Firebase, aislamiento por UID, RLS, cuotas y validación del proyecto esperado. Para Testing, copie `config/android_testing.example.json` a `config/android_testing.local.json`, complete únicamente la clave publicable y compile el flavor `validation`. El entorno Testing está limitado deliberadamente a Android.

La entrada `lib/testing/` y el proyecto `testing_runner/` son laboratorios locales separados de `lib/main.dart` y se excluyen del conjunto productivo.

### Deuda técnica de recuperación del OCR de horarios (BUG-009)

Flutter permite repetir manualmente un intento invalidado antes de enviar el
OCR y conserva la protección por UID cuando el estado remoto es incierto.
La protección queda en memoria y no se comparte entre procesos ni dispositivos.
Si un temporal se confirma después de cambiar de sesión, el cliente evita
borrarlo con la sesión nueva. Un objeto huérfano podría requerir revisión en
Storage.

Queda pendiente un identificador persistente de intento, vinculado al UID y al
documento, y una consulta de estado autenticada. Edge/Vision debe poder recibir
de nuevo el mismo identificador sin volver a reservar cuota ni lanzar otro OCR,
y ofrecer el estado o resultado existente. Gemini necesita un mecanismo
equivalente para consultar o recuperar su propio resultado. Una pérdida de
respuesta, un reinicio o el vencimiento de un plazo no demuestran que el
procesamiento remoto terminó.

Como deuda operativa de Producción, permanecen pendientes de limpieza
controlada 20 archivos temporales antiguos del bucket privado `ocr-temp`,
creados entre el 21 de septiembre y el 2 de octubre de 2026. Esta observación
no autoriza su eliminación automática: antes de retirarlos se debe comprobar
su pertenencia, estado y ausencia de operaciones vigentes.

También se conserva como antecedente histórico una diferencia de una unidad
reservada en septiembre sin el registro de uso correspondiente. La revisión
de conciliación y cualquier ajuste deben realizarse de forma controlada en el
backend; el cliente Flutter no debe inferir ni corregir ese estado.

### Deuda técnica del coordinador de escrituras de malla (BUG-005)

El coordinador de Flutter mantiene la protección en memoria por proyecto, UID
y malla. El bloqueo sobrevive al cierre y reapertura de la pantalla y a la
recreación del servicio dentro del mismo proceso.

Si se pierde la respuesta y el resultado remoto queda incierto, la edición
puede permanecer bloqueada indefinidamente durante ese proceso. La malla
sigue disponible para consulta. Una lectura exitosa muestra el estado
disponible, pero no demuestra que la escritura original haya terminado.

La recuperación de una operación no está garantizada después de reiniciar la
aplicación ni desde otro dispositivo. Quedan pendientes identificadores
persistentes de operación, una consulta de estado autenticada y versionado
transaccional en Supabase para verificar el resultado de cada escritura.

## Android y web

`android/app/build.gradle.kts` carga `android/key.properties` para la firma Android. Prepare ese archivo localmente con `keyAlias`, `keyPassword`, `storeFile` y `storePassword`, apuntando a un keystore autorizado. El archivo y el keystore están ignorados por Git. La configuración Gradle actual también lee esos valores al configurar builds de desarrollo; obtenga los valores de desarrollo apropiados antes de compilar. No copie secretos de producción al repositorio.

La preparación de APK y PWA usa los comandos del perfil integrado de la sección anterior.

Firebase Hosting publica `build/web` y redirige las rutas a `index.html` según `firebase.json`. La publicación requiere autorización y destino explícito:

```sh
firebase deploy --only hosting --project educflow-ai
```

Ese comando no despliega Supabase ni las Edge Functions.

## Estado del backend reproducible

`supabase/migrations/` conserva las migraciones SQL productivas disponibles. `202611040001_malla_curricular.sql` y `202611050001_editar_ramo_malla.sql` corresponden al módulo aplicado y validado en Supabase principal. Los archivos anteriores de notas, asignaturas, evaluaciones, tareas y cálculo de notas forman parte del historial local.

`202610280001_chat_ia_rpc_preparada.sql` es un borrador no verificado ubicado en `supabase/proposals/`, fuera de la cadena oficial. `20261101_chat_produccion_candidata.sql` tampoco se ha contrastado aquí con las definiciones desplegadas. Flutter utiliza las RPC de chat, pero su correspondencia exacta con producción requiere inspección autorizada del esquema remoto. No aplique estas propuestas como migraciones.

El repositorio no contiene una reconstrucción completa verificada del backend desde una base vacía: faltan por documentar dependencias previas de identidad Firebase, tablas y políticas históricas, configuración de Storage, Edge Functions desplegadas y secretos administrados fuera de Git. Antes de desplegar en otro proyecto, compare el esquema y los permisos en un entorno de ensayo y obtenga la configuración externa autorizada. No ejecute migraciones en producción por seguir esta guía.

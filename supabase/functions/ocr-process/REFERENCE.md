# Procedencia de la fuente OCR

- Referencia recibida: `ocr_process_produccion_referencia_20261118.ts`.
- Origen declarado: copia manual desde el Dashboard de Supabase Producción.
- Fecha del archivo: 2026-11-18 15:03:28 (America/Santiago).
- SHA-256 del archivo recibido:
  `440B7E9128090A4A495AF8ECD78EBB7B5BDFD926B1CE3A479D1331071969F215`.

La copia permite preparar y probar cambios locales, pero no certifica por sí
sola que sea idéntica a la versión actualmente desplegada. Antes de desplegar se
debe volver a comparar con el Dashboard o con metadatos de la versión remota.
`index.ts` conserva el procesamiento y la limpieza del objeto temporal. La
integración verifica Firebase Auth, App Check y la admisión al
piloto antes de acceder a Storage y a la caché.

## Identidad Firebase por entorno

`ocr-process` acepta exactamente un proyecto Firebase por despliegue mediante
`EDUFLOW_FIREBASE_PROJECT_ID`:

- Producción: `educflow-ai`. Si la variable no existe se conserva este valor
  histórico, por compatibilidad y para que Producción nunca admita Testing por
  omisión.
- Testing: `eduflow-ai-testing`. Debe configurarse explícitamente antes del
  despliegue de la función en el proyecto Supabase Testing.

La lista es cerrada. Los valores vacíos, múltiples o desconocidos impiden que
la función se inicie. Además, la función cruza esa identidad con el project ref
de `SUPABASE_URL`: Testing y Producción no pueden intercambiar sus identidades
aunque el secreto se configure incorrectamente.

## Configuración requerida por entorno

Para desplegar el endpoint cerrado, confirmar:

- secretos automáticos `SUPABASE_URL` y `SUPABASE_SERVICE_ROLE_KEY`;
- `EDUFLOW_FIREBASE_PROJECT_ID=educflow-ai` en Producción y `eduflow-ai-testing` en Testing;
- `ocr_estudiante_piloto_actual()` de la migración `202612040022`. El RPC
  requiere la identidad académica vigente y el piloto restringido activo;
- la atestación de App Check para los App IDs Android y Web del mismo proyecto.
  `app_check.ts` valida firma, emisor, audiencia, vigencia y App ID con
  las claves públicas rotativas de Firebase;
- bucket privado `ocr-temp` y políticas de carga/borrado que limiten la primera
  carpeta al UID Firebase autenticado;
- tablas `ocr_cache` y `ocr_usage`, migración `202612040020` para los límites
  y migración `202612040029` para `ocr_reservar_documento_piloto`. Una reserva
  persistida impide que la misma huella vuelva a obtener cupo en ese proyecto
  consumidor. Si el resultado queda incierto y no existe caché, reconciliar
  primero los registros con Google Cloud antes de considerar otro intento;
- `EDUFLOW_VISION_PILOT_ENABLED` ausente o `false`. La activación requiere una
  ventana autorizada, las credenciales de Vision y presupuesto vigente.
- `EDUFLOW_VISION_DOCUMENTOS_ORIGINALES` ausente o `false` hasta autorizar una
  ventana con horarios y mallas originales. La autorización de la importación
  exige además la identidad, App Check, la admisión al piloto y la reserva
  compartida de Vision. Un PDF se contabiliza por todas sus páginas cuando no
  existe un resultado en caché.

La app entrega el archivo original únicamente al flujo privado de Cloud
Vision. `gemini-academico` admite referencias numéricas reconstruidas en la app
para las importaciones. Su puerta `EDUFLOW_GEMINI_DOCUMENTOS_DEPURADOS` requiere
una activación independiente y la acreditación Free del proyecto. La respuesta
se vincula a los datos OCR en la revisión de la app.
La [ampliación de la ventana puntual](../../production/20261209_ventana_importacion_documentos.sql)
permite reservar una sola operación de importación por autorización, usando
la misma cuenta, vigencia y controles de la prueba existente.

El gateway del destino autorizado debe entregar el token Firebase a Edge con
`verify_jwt=false` para esta función. La función autentica antes de procesar.

Comprobar `verify_jwt=false` en el inventario remoto y HTTP 401 desde Edge
ante credenciales ausentes o inválidas. La sonda autenticada puede usar un
bucket deliberadamente inválido y esperar 400 tras pasar los controles, sin
leer Storage, reservar ni llamar a Vision.

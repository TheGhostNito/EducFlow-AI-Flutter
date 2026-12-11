import { cert, getApps, initializeApp } from "npm:firebase-admin@13.5.0/app";
import { getAuth } from "npm:firebase-admin@13.5.0/auth";
import { initializeFirestore } from "npm:firebase-admin@13.5.0/firestore";
import { timingSafeEqual } from "node:crypto";
import { studentAccessConfiguration } from "../_shared/student_access.ts";
import {
  controlMantenimiento,
  coordinarMantenimiento,
  type OperacionMantenimiento,
} from "./mantenimiento.ts";
import {
  assertDeploymentIdentity,
  assertFirebaseClaimsIdentity,
  resolveFirebaseIdentity,
  TESTING_FIREBASE_PROJECT_ID,
} from "../ocr-process/firebase_identity.ts";
import {
  ejecutarTrabajo,
  type FirebaseIdentidad,
  IdentidadError,
  type Trabajo,
} from "./workflow.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, apikey, x-client-info, content-type",
  "Cache-Control": "no-store",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(status: number, body: object) {
  return Response.json(body, { status, headers: cors });
}

function entorno() {
  const project = Deno.env.get("EDUFLOW_FIREBASE_PROJECT_ID");
  if (
    !project ||
    Deno.env.get("FIREBASE_AUTH_EMULATOR_HOST") ||
    Deno.env.get("FIRESTORE_EMULATOR_HOST")
  ) {
    throw new IdentidadError("ejecutor_cerrado", 503);
  }
  const identidad = resolveFirebaseIdentity(project);
  const { url, key } = studentAccessConfiguration();
  assertDeploymentIdentity(identidad, url);
  const origin = new URL(url);
  if (
    origin.protocol !== "https:" ||
    !/^[a-z0-9]+\.supabase\.co$/.test(origin.hostname) ||
    origin.port || origin.username || origin.password ||
    origin.pathname !== "/" || origin.search || origin.hash
  ) {
    throw new IdentidadError("entorno_invalido", 503);
  }
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const secretoEjecutor = Deno.env.get("EDUFLOW_IDENTITY_EXECUTOR_SECRET");
  const encoded = Deno.env.get("EDUFLOW_IDENTITY_SERVICE_ACCOUNT_B64");
  if (
    !serviceKey || !encoded || !secretoEjecutor ||
    !/^[0-9a-f]{64}$/.test(secretoEjecutor)
  ) {
    throw new IdentidadError("ejecutor_sin_configuracion", 503);
  }

  const raw = Uint8Array.from(atob(encoded), (ch) => ch.charCodeAt(0));
  const datos = JSON.parse(new TextDecoder().decode(raw));
  if (
    datos.project_id !== project || typeof datos.client_email !== "string" ||
    typeof datos.private_key !== "string"
  ) throw new IdentidadError("entorno_invalido", 503);
  const credencial = cert({
    projectId: project,
    clientEmail: datos.client_email,
    privateKey: datos.private_key,
  });
  const nombreApp = "educflow-identity-" + project;
  const app = getApps().find((item) => item.name === nombreApp) ??
    initializeApp({ credential: credencial, projectId: project }, nombreApp);
  const auth = getAuth(app);
  const firestore = initializeFirestore(app, { preferRest: true });
  const marca = (uid: string) =>
    firestore.collection("educflowAccesoEstudiantil").doc(uid);

  async function guardarMarca(
    uid: string,
    nueva: {
      estado: string;
      version: number;
      tokensDesde?: number;
      epoch?: string;
    },
  ) {
    const ref = marca(uid);
    await firestore.runTransaction(async (tx) => {
      const actual = (await tx.get(ref)).data();
      const versionAnterior = actual?.version ?? 0;
      if (actual && versionAnterior >= nueva.version) {
        if (
          versionAnterior !== nueva.version || actual.estado !== nueva.estado ||
          actual.tokensDesde !== nueva.tokensDesde ||
          actual.epoch !== nueva.epoch
        ) throw new IdentidadError("marca_firestore_en_conflicto");
        return;
      }
      tx.set(ref, nueva);
    });
  }

  const firebase: FirebaseIdentidad = {
    async buscar(uid) {
      try {
        return await auth.getUser(uid);
      } catch (error) {
        if (
          typeof error === "object" && error && "code" in error &&
          error.code === "auth/user-not-found"
        ) return null;
        throw error;
      }
    },
    async crearDeshabilitada(uid, email, displayName) {
      // La clave aleatoria nunca sale del servidor. El titular de la cuenta
      // establece su clave mediante el flujo existente de Firebase.
      await auth.createUser({
        uid,
        email,
        displayName,
        disabled: true,
        password: crypto.randomUUID(),
      });
    },
    async ajustarRol(uid, otrasClaims) {
      await auth.setCustomUserClaims(uid, {
        ...otrasClaims,
        role: "authenticated",
      });
    },
    async habilitar(uid, habilitada) {
      await auth.updateUser(uid, { disabled: !habilitada });
    },
    async revocar(uid) {
      await auth.revokeRefreshTokens(uid);
    },
    async restringirFirestore(uid, version = 0) {
      await guardarMarca(uid, { estado: "restringido", version });
    },
    async firestoreRestringido(uid, version) {
      const datos = (await marca(uid).get()).data();
      return datos?.estado === "restringido" && datos.version === version;
    },
    async restaurarFirestore(uid, nueva) {
      await guardarMarca(uid, nueva);
    },
    async firestoreReactivado(uid, esperada) {
      const datos = (await marca(uid).get()).data();
      return datos?.estado === "reactivado" &&
        datos.tokensDesde === esperada.tokensDesde &&
        datos.version === esperada.version && datos.epoch === esperada.epoch;
    },
    async publicarReactivacion(uid, epoch) {
      const cuenta = await auth.getUser(uid);
      if (cuenta.disabled) throw new IdentidadError("auth_deshabilitada");
      if (cuenta.customClaims?.educflow_access_epoch !== epoch) {
        await auth.setCustomUserClaims(uid, {
          ...cuenta.customClaims,
          educflow_access_epoch: epoch,
        });
      }
    },
    async firestoreSinDatos(uid) {
      const perfil = firestore.collection("usuarios").doc(uid);
      const [documento, subcolecciones] = await Promise.all([
        perfil.get(),
        perfil.listCollections(),
      ]);
      return !documento.exists && subcolecciones.length === 0;
    },
    async eliminar(uid) {
      try {
        await auth.deleteUser(uid);
      } catch (error) {
        if (
          typeof error !== "object" || !error || !("code" in error) ||
          error.code !== "auth/user-not-found"
        ) throw error;
      }
    },
    async solicitarRecuperacion(email) {
      const token = await credencial.getAccessToken();
      const response = await fetch(
        `https://identitytoolkit.googleapis.com/v1/projects/${project}/accounts:sendOobCode`,
        {
          method: "POST",
          redirect: "error",
          signal: AbortSignal.timeout(10_000),
          headers: {
            Authorization: `Bearer ${token.access_token}`,
            "Content-Type": "application/json",
            "X-Firebase-Locale": "es",
          },
          body: JSON.stringify({
            email,
            requestType: "PASSWORD_RESET",
            returnOobLink: false,
          }),
        },
      );
      await response.body?.cancel().catch(() => {});
      if (!response.ok) {
        const rechazo = [400, 401, 403, 404, 429].includes(response.status);
        throw new IdentidadError(
          rechazo ? "proveedor_rechazo" : "envio_incierto",
          rechazo ? 409 : 503,
        );
      }
    },
  };
  return {
    origin,
    key,
    serviceKey,
    secretoEjecutor,
    auth,
    identidad,
    firebase,
    marca,
    mantenimiento: firestore.collection("educflowControl").doc("piloto"),
  };
}

type Datos = Record<string, unknown>;
type Entorno = ReturnType<typeof entorno>;

function exigirEjecutor() {
  if (Deno.env.get("EDUFLOW_IDENTITY_EXECUTOR_ENABLED") !== "true") {
    throw new IdentidadError("ejecutor_cerrado", 503);
  }
}

function coincideSecreto(recibido: string, esperado: string): boolean {
  const encoder = new TextEncoder();
  const a = encoder.encode(recibido);
  const b = encoder.encode(esperado);
  return a.length === b.length && timingSafeEqual(a, b);
}

async function rpc<T>(
  origen: URL,
  nombre: string,
  apiKey: string,
  token: string,
  datos: Datos,
): Promise<T> {
  const response = await fetch(new URL("/rest/v1/rpc/" + nombre, origen), {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
    headers: {
      apikey: apiKey,
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(datos),
  });
  if (!response.ok) {
    const causa = await response.json().catch(() => ({}));
    const status = [400, 401, 403, 404, 409, 429].includes(response.status)
      ? response.status
      : 503;
    const codigo = causa.code === "PT503"
      ? "ejecutor_cerrado"
      : causa.code === "PT429"
      ? "temporalmente_limitado"
      : ["22023", "42501", "P0002"].includes(causa.code)
      ? "condiciones_no_cumplidas"
      : "operacion_no_confirmada";
    throw new IdentidadError(codigo, status);
  }
  return response.status === 204 ? null as T : await response.json();
}

function pasos(
  { origin, serviceKey, secretoEjecutor }: Entorno,
  id: string,
  actor: string,
  lease: string,
) {
  return (p_paso: string) =>
    rpc<Trabajo>(origin, "admin_identidad_servicio", serviceKey, serviceKey, {
      p_id: id,
      p_actor: actor,
      p_paso,
      p_lease: lease,
      p_secreto: secretoEjecutor,
    });
}

async function procesar(
  trabajo: Trabajo,
  paso: ReturnType<typeof pasos>,
  firebase: FirebaseIdentidad,
) {
  try {
    await ejecutarTrabajo(trabajo, paso, firebase);
  } finally {
    await paso("liberar").catch(() => {});
  }
}

async function reanudar(token: string, apiKey: string, config: Entorno) {
  const { origin, serviceKey, secretoEjecutor, firebase } = config;
  if (
    !/^[0-9a-f]{64}$/.test(token) ||
    !coincideSecreto(token, secretoEjecutor) ||
    !coincideSecreto(apiKey, serviceKey)
  ) {
    throw new IdentidadError("sesion_invalida", 401);
  }
  exigirEjecutor();
  const lease = crypto.randomUUID();
  const trabajo = await rpc<(Trabajo & { actor: string }) | null>(
    origin,
    "admin_reanudar_identidad",
    serviceKey,
    serviceKey,
    { p_secreto: secretoEjecutor, p_lease: lease },
  );
  if (!trabajo) return json(200, { exito: true, procesadas: 0 });
  await procesar(
    trabajo,
    pasos(config, trabajo.id, trabajo.actor, lease),
    firebase,
  );
  return json(200, { exito: true, procesadas: 1, id: trabajo.id });
}

async function verificarAcceso(token: string, uid: string, config: Entorno) {
  if (config.identidad.projectId !== TESTING_FIREBASE_PROJECT_ID) {
    throw new IdentidadError("solicitud_invalida", 400);
  }
  const contexto = await rpc<Datos | null>(
    config.origin,
    "admin_contexto_actual",
    config.key,
    token,
    {},
  );
  if (
    contexto?.acceso_administrativo !== true || contexto.usuario_uid !== uid ||
    !Array.isArray(contexto.permisos) ||
    !contexto.permisos.includes("usuarios.recuperacion")
  ) {
    throw new IdentidadError("permiso_insuficiente", 403);
  }
  // La verificación con revocación ya consultó Auth. Esta lectura comprueba
  // Firestore con la misma identidad y cliente que usarán las transacciones.
  await config.marca(uid).get();
  return json(200, { exito: true });
}

async function handler(request: Request): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: cors });
  }
  if (request.method !== "POST") return json(405, { exito: false });
  const token = /^Bearer (\S+)$/i.exec(
    request.headers.get("Authorization") ?? "",
  )?.[1];
  if (!token) return json(401, { exito: false, codigo: "sesion_invalida" });
  const body = await request.json().catch(() => null) as Datos | null;
  if (body?.tipo === "reanudar") {
    try {
      const apiKey = request.headers.get("apikey");
      if (!apiKey || !/^[0-9a-f]{64}$/.test(token)) {
        throw new IdentidadError("sesion_invalida", 401);
      }
      return await reanudar(token, apiKey, entorno());
    } catch (error) {
      const salida = error instanceof IdentidadError
        ? error
        : new IdentidadError("operacion_no_confirmada", 503);
      return json(salida.status, { exito: false, codigo: salida.codigo });
    }
  }
  const soloLectura = body?.tipo === "verificar_acceso";
  if (!body) {
    return json(400, { exito: false, codigo: "solicitud_invalida" });
  }

  let verificado: { config: Entorno; uid: string } | undefined;
  try {
    const config = entorno();
    const { origin, serviceKey, secretoEjecutor, auth, identidad, firebase } =
      config;
    const actor = await auth.verifyIdToken(token, true).catch(() => {
      throw new IdentidadError("sesion_invalida", 401);
    });
    try {
      assertFirebaseClaimsIdentity(actor, identidad);
    } catch {
      throw new IdentidadError("sesion_invalida", 401);
    }
    if (soloLectura) return await verificarAcceso(token, actor.uid, config);
    if (body.tipo === "mantenimiento") {
      const coordinador = identidad.projectId === TESTING_FIREBASE_PROJECT_ID
        ? "admin_coordinar_mantenimiento_testing"
        : "admin_coordinar_mantenimiento";
      const reanudar = body.accion === "mantenimiento.reanudar";
      const id = body.id;
      if (
        !reanudar && (typeof id !== "string" || !UUID.test(id) ||
          (body.accion !== "mantenimiento.activar" &&
            body.accion !== "mantenimiento.desactivar"))
      ) {
        throw new IdentidadError("solicitud_invalida", 400);
      }
      const { publicar, retirar } = controlMantenimiento(config.mantenimiento);
      await coordinarMantenimiento(
        reanudar ? null : id as string,
        (paso, operacion) =>
          rpc<OperacionMantenimiento>(
            origin,
            coordinador,
            serviceKey,
            serviceKey,
            {
              p_actor: actor.uid,
              p_id: operacion,
              p_paso: paso,
              ...(paso === "preparar"
                ? { p_accion: body.accion, p_datos: body.datos }
                : {}),
            },
          ),
        publicar,
        retirar,
      );
      return json(200, { exito: true });
    }
    if (
      typeof body.id !== "string" || !UUID.test(body.id) ||
      (body.tipo !== "alta" && body.tipo !== "critica" &&
        body.tipo !== "recuperar") ||
      (body.uid != null && typeof body.uid !== "string") ||
      (body.confirmacion != null && typeof body.confirmacion !== "string")
    ) {
      return json(400, { exito: false, codigo: "solicitud_invalida" });
    }
    exigirEjecutor();
    verificado = { config, uid: actor.uid };
    const preparacion = await rpc<{ fase: string }>(
      origin,
      "admin_preparar_identidad",
      serviceKey,
      serviceKey,
      {
        p_id: body.id,
        p_tipo: body.tipo,
        p_actor: actor.uid,
        p_secreto: secretoEjecutor,
        p_uid: body.uid ?? null,
        p_confirmacion: body.confirmacion ?? null,
      },
    );
    const resultado = {
      exito: true,
      ejecutada: true,
      id: body.id,
      ...((body.tipo === "alta" || body.tipo === "recuperar")
        ? { correo: "solicitud_aceptada" }
        : {}),
    };
    if (preparacion.fase === "completada") return json(200, resultado);
    if (preparacion.fase === "envio_incierto") {
      return json(409, { exito: false, codigo: "envio_incierto", id: body.id });
    }
    const lease = crypto.randomUUID();
    const paso = pasos(config, body.id, actor.uid, lease);
    const trabajo = await paso("arrendar");
    await procesar(trabajo, paso, firebase);
    return json(200, resultado);
  } catch (error) {
    const salida = error instanceof IdentidadError
      ? error
      : new IdentidadError("operacion_no_confirmada", 503);
    if (verificado && (body.tipo === "recuperar" || body.tipo === "critica")) {
      const { origin, serviceKey, secretoEjecutor } = verificado.config;
      await rpc<void>(
        origin,
        "admin_registrar_fallo_identidad",
        serviceKey,
        serviceKey,
        {
          p_id: body.id,
          p_actor: verificado.uid,
          p_tipo: body.tipo,
          p_uid: body.uid ?? null,
          p_codigo: salida.codigo,
          p_secreto: secretoEjecutor,
        },
      ).catch(() => {
        console.warn("No se registró el resultado de identidad.", body.id);
      });
    }
    return json(salida.status, {
      exito: false,
      codigo: salida.codigo,
      id: body.id,
    });
  }
}

export default { fetch: handler };

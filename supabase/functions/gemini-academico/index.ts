import { cert, getApps, initializeApp } from "npm:firebase-admin@13.5.0/app";
import { getAppCheck } from "npm:firebase-admin@13.5.0/app-check";
import { getAuth } from "npm:firebase-admin@13.5.0/auth";
import { studentAccessConfiguration } from "../_shared/student_access.ts";
import {
  assertDeploymentIdentity,
  resolveFirebaseIdentity,
} from "../ocr-process/firebase_identity.ts";
import { verificarIdentidadGemini } from "./firebase_verification.ts";
import {
  identificadorPruebaImportacion,
  type ImportacionAcademica,
} from "./documento_academico.ts";
import { crearHandlerGemini, huellaGemini, URL_GEMINI } from "./handler.ts";

function entorno() {
  const projectId = Deno.env.get("EDUFLOW_FIREBASE_PROJECT_ID");
  const encoded = Deno.env.get("EDUFLOW_GEMINI_FIREBASE_ACCOUNT_B64");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apps = Deno.env.get("EDUFLOW_GEMINI_APP_IDS")?.split(",")
    .map((id) => id.trim()).filter(Boolean);
  if (
    !projectId || !encoded || !serviceKey || !apps?.length ||
    Deno.env.get("FIREBASE_AUTH_EMULATOR_HOST")
  ) {
    throw new Error("Configuración Gemini incompleta");
  }
  const identidad = resolveFirebaseIdentity(projectId);
  const { url, key } = studentAccessConfiguration();
  const origen = new URL(url);
  if (
    origen.protocol !== "https:" || origen.port ||
    !/^[a-z0-9]+\.supabase\.co$/.test(origen.hostname) ||
    origen.pathname !== "/" || origen.username || origen.password ||
    origen.search || origen.hash
  ) {
    throw new Error("Destino Supabase inválido");
  }
  assertDeploymentIdentity(identidad, origen.href);

  const nombre = "educflow-gemini-" + projectId;
  let app = getApps().find((item) => item.name === nombre);
  if (!app) {
    const raw = Uint8Array.from(atob(encoded), (ch) => ch.charCodeAt(0));
    const datos = JSON.parse(new TextDecoder().decode(raw));
    if (
      datos.project_id !== projectId ||
      typeof datos.client_email !== "string" ||
      typeof datos.private_key !== "string"
    ) throw new Error("Credencial ajena al proyecto");
    app = initializeApp({
      projectId,
      credential: cert({
        projectId,
        clientEmail: datos.client_email,
        privateKey: datos.private_key,
      }),
    }, nombre);
  }
  return { identidad, app, apps, origen, key, serviceKey };
}

function generacionConfigurada() {
  const proyecto = Deno.env.get("EDUFLOW_FIREBASE_PROJECT_ID");
  return !!proyecto && Deno.env.get("EDUFLOW_GEMINI_ENABLED") === "true" &&
    Deno.env.get("EDUFLOW_GEMINI_FREE_TIER_VERIFIED") === proyecto;
}

function huellaReserva(huella: string, importacion?: ImportacionAcademica) {
  return importacion && !generacionConfigurada()
    ? huellaGemini(identificadorPruebaImportacion(importacion))
    : huella;
}

async function pruebaVigente(huella?: string): Promise<boolean> {
  const { origen, serviceKey } = entorno();
  return await rpc(
    origen,
    "gemini_prueba_vigente",
    serviceKey,
    serviceKey,
    huella ? { p_huella: huella } : {},
  ) === true;
}

async function rpc(
  origen: URL,
  funcion: string,
  apikey: string,
  token: string,
  datos: object,
) {
  const response = await fetch(new URL("/rest/v1/rpc/" + funcion, origen), {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(5_000),
    headers: {
      apikey,
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(datos),
  });
  if ([401, 403].includes(response.status)) {
    await response.body?.cancel();
    return null;
  }
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error("Control Supabase no disponible");
  }
  return await response.json();
}

const handler = crearHandlerGemini({
  verificar(token, attestation) {
    const { app, apps, identidad } = entorno();
    return verificarIdentidadGemini(
      token,
      attestation,
      identidad,
      apps,
      getAuth(app),
      getAppCheck(app),
    );
  },
  generacionHabilitada: () => generacionConfigurada() || pruebaVigente(),
  importacionesHabilitadas: () => {
    const proyecto = Deno.env.get("EDUFLOW_FIREBASE_PROJECT_ID");
    return !!proyecto &&
      Deno.env.get("EDUFLOW_GEMINI_FREE_TIER_VERIFIED") === proyecto &&
      Deno.env.get("EDUFLOW_GEMINI_DOCUMENTOS_DEPURADOS") === "true";
  },
  async estudiante(token, uid) {
    const { origen, key } = entorno();
    return await rpc(origen, "gemini_estudiante_actual", key, token, {}) ===
      uid;
  },
  async reservar(uid, tokens, huella, importacion) {
    const { origen, serviceKey } = entorno();
    const reserva = await rpc(
      origen,
      "gemini_reservar_solicitud_piloto",
      serviceKey,
      serviceKey,
      {
        p_uid: uid,
        p_tokens: tokens,
        p_huella: await huellaReserva(huella, importacion),
      },
    );
    return typeof reserva === "string" ? reserva : null;
  },
  async liberar(reserva) {
    const { origen, serviceKey } = entorno();
    await rpc(origen, "gemini_liberar_piloto", serviceKey, serviceKey, {
      p_reserva: reserva,
    });
  },
  async generar(body, signal, importacion) {
    const apiKey = Deno.env.get("EDUFLOW_GEMINI_API_KEY");
    if (!apiKey) {
      throw new Error("Generación de IA deshabilitada");
    }
    if (!generacionConfigurada()) {
      const huella = await huellaReserva(await huellaGemini(body), importacion);
      if (!await pruebaVigente(huella)) {
        throw new Error("La reserva temporal de Gemini no está vigente");
      }
    }
    return fetch(URL_GEMINI, {
      method: "POST",
      headers: { "x-goog-api-key": apiKey, "Content-Type": "application/json" },
      redirect: "error",
      signal,
      body,
    });
  },
});

export default { fetch: handler };

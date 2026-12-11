import { construirCaso } from "./casos_piloto.ts";
import {
  construirDocumentoAcademico,
  type ImportacionAcademica,
  limiteSolicitudDocumento,
} from "./documento_academico.ts";
import { construirChatPrivado } from "./chat_privado.ts";

export const MODELO = "gemini-3.5-flash-lite";
export const URL_GEMINI =
  `https://generativelanguage.googleapis.com/v1beta/models/${MODELO}:generateContent`;

export async function huellaGemini(peticion: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(peticion),
  );
  return Array.from(
    new Uint8Array(digest),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
}
type Dependencias = {
  verificar: (token: string, attestation: string) => Promise<string | null>;
  estudiante: (token: string, uid: string) => Promise<boolean>;
  generacionHabilitada: () => boolean | Promise<boolean>;
  importacionesHabilitadas?: () => boolean;
  reservar: (
    uid: string,
    tokens: number,
    huella: string,
    importacion?: ImportacionAcademica,
  ) => Promise<string | null>;
  liberar: (reserva: string) => Promise<void>;
  generar: (
    body: string,
    signal: AbortSignal,
    importacion?: ImportacionAcademica,
  ) => Promise<Response>;
};

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info, x-firebase-appcheck, x-educflow-ai",
  "Cache-Control": "no-store",
};

function error(status: number, code: string, message: string) {
  return Response.json({ error: { code: status, status: code, message } }, {
    status,
    headers: cors,
  });
}

async function leerJson(req: Request, limite: number): Promise<unknown> {
  if (Number(req.headers.get("content-length")) > limite || !req.body) {
    throw new RangeError();
  }
  const reader = req.body.getReader();
  const piezas: Uint8Array<ArrayBuffer>[] = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > limite) {
        await reader.cancel();
        throw new RangeError();
      }
      piezas.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  return JSON.parse(await new Blob(piezas).text());
}

export function crearHandlerGemini(deps: Dependencias) {
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: cors });
    }
    const url = new URL(req.url);
    if (
      req.method !== "POST" || url.search ||
      !url.pathname.endsWith("/gemini-academico")
    ) {
      return error(405, "INVALID_ARGUMENT", "Operación no disponible.");
    }
    const token = /^Bearer (\S+)$/i.exec(req.headers.get("authorization") ?? "")
      ?.[1];
    const attestation = req.headers.get("x-firebase-appcheck");
    if (
      !token || !attestation || token.length > 8192 || attestation.length > 8192
    ) {
      return error(401, "UNAUTHENTICATED", "Sesión de IA sin verificar.");
    }
    const operacion = req.headers.get("x-educflow-ai");
    if (
      operacion !== "chat" && operacion !== "horario" && operacion !== "malla"
    ) {
      return error(400, "INVALID_ARGUMENT", "Operación de IA desconocida.");
    }

    try {
      const uid = await deps.verificar(token, attestation);
      if (!uid) return error(401, "UNAUTHENTICATED", "Sesión de IA inválida.");
      if (!await deps.estudiante(token, uid)) {
        return error(
          403,
          "PERMISSION_DENIED",
          "Acceso estudiantil de IA restringido.",
        );
      }
      if (!await deps.generacionHabilitada()) {
        return error(503, "UNAVAILABLE", "Generación de IA deshabilitada.");
      }
      let solicitud:
        | ReturnType<typeof construirCaso>
        | ReturnType<typeof construirChatPrivado>
        | ReturnType<typeof construirDocumentoAcademico>;
      let importacion: ImportacionAcademica | undefined;
      try {
        const entrada = await leerJson(
          req,
          operacion === "chat" ? 8192 : limiteSolicitudDocumento,
        );
        solicitud = construirCaso(entrada, operacion);
        if (operacion === "chat") {
          solicitud ??= construirChatPrivado(entrada);
        } else if (!solicitud) {
          solicitud = construirDocumentoAcademico(entrada, operacion);
          if (solicitud && !deps.importacionesHabilitadas?.()) {
            return error(
              503,
              "UNAVAILABLE",
              "Importación por IA deshabilitada.",
            );
          }
          if (solicitud) importacion = operacion;
        }
      } catch (e) {
        return e instanceof RangeError
          ? error(
            413,
            "INVALID_ARGUMENT",
            "La solicitud de IA excede el tamaño permitido.",
          )
          : error(400, "INVALID_ARGUMENT", "La solicitud de IA no es válida.");
      }
      if (!solicitud) {
        return error(
          400,
          "INVALID_ARGUMENT",
          operacion === "chat"
            ? "Solicitud no admitida. Revisa el tamaño y retira datos personales o enlaces."
            : "Representación académica no admitida.",
        );
      }
      const peticion = JSON.stringify(solicitud.body);
      const huella = await huellaGemini(peticion);
      const reserva = await deps.reservar(
        uid,
        solicitud.tokens,
        huella,
        importacion,
      );
      if (!reserva) {
        return error(429, "RESOURCE_EXHAUSTED", "Límite de IA alcanzado.");
      }

      let resultadoConocido = true;
      try {
        if (req.signal.aborted || !await deps.estudiante(token, uid)) {
          return error(
            403,
            "PERMISSION_DENIED",
            "El acceso estudiantil de IA cambió.",
          );
        }
        resultadoConocido = false;
        const respuesta = await deps.generar(
          peticion,
          AbortSignal.any([req.signal, AbortSignal.timeout(110_000)]),
          importacion,
        );
        if (!respuesta.ok) {
          await respuesta.body?.cancel();
          resultadoConocido = true;
          if (respuesta.status === 429) {
            return error(429, "RESOURCE_EXHAUSTED", "Gemini alcanzó su cuota.");
          }
          if (respuesta.status === 400) {
            return error(
              400,
              "INVALID_ARGUMENT",
              "Gemini rechazó el contrato de generación.",
            );
          }
          return error(
            503,
            "UNAVAILABLE",
            "No fue posible completar la generación.",
          );
        }
        const body = await respuesta.text();
        resultadoConocido = true;
        if (
          await deps.verificar(token, attestation) !== uid ||
          !await deps.estudiante(token, uid)
        ) {
          return error(
            403,
            "PERMISSION_DENIED",
            "El acceso estudiantil de IA cambió.",
          );
        }
        return new Response(body, {
          headers: {
            ...cors,
            "Content-Type": "application/json; charset=utf-8",
          },
        });
      } finally {
        if (resultadoConocido) await deps.liberar(reserva).catch(() => {});
      }
    } catch {
      return error(
        503,
        "UNAVAILABLE",
        "El servicio autorizado de IA no está disponible.",
      );
    }
  };
}

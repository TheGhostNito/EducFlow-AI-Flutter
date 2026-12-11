import { crearHandlerGemini, URL_GEMINI } from "./handler.ts";
import documentos from "../_shared/documentos_piloto.json" with {
  type: "json",
};

function verificar(actual: unknown, esperado: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(esperado)) {
    throw new Error(
      `Esperado ${JSON.stringify(esperado)}, recibido ${
        JSON.stringify(actual)
      }`,
    );
  }
}

function entorno({
  autenticado = true,
  habilitado = true,
  generacion = true,
  importaciones = true,
  cuota = true,
  upstream = 200,
  pierdeAcceso = false,
} = {}) {
  const enviados: string[] = [];
  const reservas: number[] = [];
  const liberadas: string[] = [];
  const importacionesReservadas: unknown[] = [];
  const atender = crearHandlerGemini({
    verificar: () => Promise.resolve(autenticado ? "estudiante" : null),
    estudiante: () =>
      Promise.resolve(habilitado && !(pierdeAcceso && enviados.length)),
    generacionHabilitada: () => generacion,
    importacionesHabilitadas: () => importaciones,
    reservar: (_, tokens, _huella, importacion) => {
      reservas.push(tokens);
      importacionesReservadas.push(importacion);
      return Promise.resolve(cuota ? "reserva" : null);
    },
    liberar: (id) => {
      liberadas.push(id);
      return Promise.resolve();
    },
    generar: (body) => {
      enviados.push(body);
      return Promise.resolve(Response.json({
        candidates: [],
        privado: upstream === 200 ? undefined : "oculto",
      }, { status: upstream }));
    },
  });
  const enviar = (body: unknown, operacion = "chat", appCheck = "prueba") =>
    atender(
      new Request("https://local.invalid/gemini-academico", {
        method: "POST",
        headers: {
          authorization: "Bearer token-prueba",
          "x-firebase-appcheck": appCheck,
          "x-educflow-ai": operacion,
        },
        body: JSON.stringify(body),
      }),
    );
  return { enviar, enviados, reservas, liberadas, importacionesReservadas };
}

Deno.test("autentica y comprueba admisión con generación cerrada, sin reservar", async () => {
  const prueba = entorno({ generacion: false });
  verificar((await prueba.enviar({ caso: "consulta" })).status, 503);
  verificar(prueba.reservas, []);
  verificar(prueba.enviados, []);
  const sinAdmision = entorno({ generacion: false, habilitado: false });
  verificar((await sinAdmision.enviar({ caso: "consulta" })).status, 403);
});

Deno.test("chat y ambos ejercicios de plan se construyen exclusivamente del catálogo", async () => {
  const prueba = entorno();
  for (const caso of ["consulta", "plan", "ajustar_plan", "plan_en"]) {
    verificar((await prueba.enviar({ caso })).status, 200);
  }
  verificar(prueba.reservas, [6000, 6000, 6000, 6000]);
  verificar(prueba.liberadas.length, 4);
  const [consulta, plan, ajuste] = prueba.enviados.map((body) =>
    JSON.parse(body)
  );
  verificar(consulta.generationConfig.responseMimeType, undefined);
  verificar(plan.generationConfig.responseMimeType, "application/json");
  verificar(ajuste.contents[0].parts[0].text.includes("30 minutos"), true);
  verificar(
    URL_GEMINI,
    "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
  );
});

Deno.test("horario y malla usan únicamente la imagen sintética del servidor", async () => {
  const prueba = entorno();
  for (const operacion of ["malla", "horario"] as const) {
    verificar(
      (await prueba.enviar({ caso: operacion }, operacion)).status,
      200,
    );
    const [respuesta] = prueba.enviados.splice(0);
    const parts = JSON.parse(respuesta).contents[0].parts;
    verificar(parts[1].inlineData, {
      mimeType: "image/png",
      data: documentos[operacion].base64,
    });
    const bytes = Uint8Array.from(
      atob(documentos[operacion].base64),
      (ch) => ch.charCodeAt(0),
    );
    const digest = await crypto.subtle.digest("SHA-256", bytes);
    verificar(new Uint8Array(digest).toHex(), documentos[operacion].sha256);
  }
  verificar(prueba.reservas, [16000, 16000]);
  verificar(prueba.importacionesReservadas, [undefined, undefined]);
});

Deno.test("solo reenvía referencias autorizadas de horario y malla", async () => {
  const prueba = entorno();
  const horario = { documentoAcademico: [[1, 25, 35, 0, 0], [2, 9, 98, 4, 0]] };
  const malla = { documentoAcademico: [[0, 1, 3]] };
  verificar((await prueba.enviar(horario, "horario")).status, 200);
  verificar((await prueba.enviar(malla, "malla")).status, 200);
  for (const [i, entrada] of [horario, malla].entries()) {
    const parts = JSON.parse(prueba.enviados[i]).contents[0].parts;
    verificar(parts.map(Object.keys), [["text"], ["text"]]);
    verificar(JSON.parse(parts[1].text), entrada.documentoAcademico);
  }
  for (
    const documento of [
      { documentoRevisado: { mimeType: "application/pdf", data: "JVBERi0=" } },
      { ...horario, contexto: "privado" },
      { documentoAcademico: [[1, 100, 20, "alumno@example.invalid", 0]] },
      { documentoAcademico: [[1, 256, 0, 1, 0]] },
      { documentoAcademico: [[1, 0, 0, 1.5, 0]] },
      { documentoAcademico: [[]] },
    ]
  ) verificar((await prueba.enviar(documento, "horario")).status, 400);
  verificar(prueba.reservas, [16000, 16000]);
  verificar(prueba.importacionesReservadas, ["horario", "malla"]);
  const cerrada = entorno({ importaciones: false });
  verificar(
    (await cerrada.enviar(malla, "malla")).status,
    503,
  );
  verificar(cerrada.reservas, []);
  verificar(cerrada.enviados, []);
});

Deno.test("rechaza datos agregados a los casos del catálogo", async () => {
  const prueba = entorno();
  for (
    const datos of [
      { caso: "Mi nombre es Estudiante Real" },
      { caso: "consulta", contents: ["real"] },
      { caso: "consulta", perfil: { nota: 4 } },
      { caso: "consulta", inlineData: "original" },
      { caso: "malla" },
      { caso: "constructor" },
    ]
  ) verificar((await prueba.enviar(datos)).status, 400);
  verificar(prueba.enviados, []);
  verificar(prueba.reservas, []);
});

Deno.test("el chat privado admite preguntas y turnos de texto dentro de la reserva", async () => {
  const prueba = entorno();
  const chat = [
    { role: "user", texto: "Explica la búsqueda binaria." },
    { role: "model", texto: "Divide el intervalo en dos." },
    { role: "user", texto: "¿Qué complejidad tiene?" },
  ];
  verificar((await prueba.enviar({ chat })).status, 200);
  verificar(prueba.reservas, [6000]);
  const cuerpo = JSON.parse(prueba.enviados[0]);
  verificar(
    cuerpo.contents,
    chat.map(({ role, texto }) => ({
      role,
      parts: [{ text: texto }],
    })),
  );
  verificar(cuerpo.generationConfig.maxOutputTokens, 2048);
});

Deno.test("el chat privado rechaza identificadores, herramientas y exceso de tamaño antes de reservar", async () => {
  const prueba = entorno();
  for (
    const chat of [
      [{ role: "user", texto: "Contacto: nadie@example.invalid" }],
      [{ role: "user", texto: "17.223.445-K" }],
      [{ role: "user", texto: "a".repeat(3601) }],
      [{ role: "user", texto: "Consulta", tool: { datos: "privados" } }],
      [{ role: "model", texto: "Turno de usuario ausente" }],
    ]
  ) {
    verificar((await prueba.enviar({ chat })).status, 400);
  }
  verificar(prueba.enviados, []);
  verificar(prueba.reservas, []);
});

Deno.test("identidad, mantenimiento y cuotas impiden efectos y se libera la concurrencia", async () => {
  const cuerpo = { caso: "consulta" };
  verificar((await entorno().enviar(cuerpo, "chat", "")).status, 401);
  verificar((await entorno({ autenticado: false }).enviar(cuerpo)).status, 401);
  const cerrado = entorno({ habilitado: false });
  verificar((await cerrado.enviar(cuerpo)).status, 403);
  verificar(cerrado.reservas, []);
  const sinCuota = entorno({ cuota: false });
  verificar((await sinCuota.enviar(cuerpo)).status, 429);
  verificar(sinCuota.enviados, []);
  const posterior = entorno({ pierdeAcceso: true });
  verificar((await posterior.enviar(cuerpo)).status, 403);
  verificar(posterior.liberadas, ["reserva"]);
  const saturado = entorno({ upstream: 429 });
  const respuesta = await saturado.enviar(cuerpo);
  verificar(respuesta.status, 429);
  verificar((await respuesta.text()).includes("oculto"), false);
  verificar(saturado.liberadas, ["reserva"]);
});

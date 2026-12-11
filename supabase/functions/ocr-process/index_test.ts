import {
  createOcrHandler,
  handleOcrRequest,
  validateStoragePath,
} from "./index.ts";
import documentos from "../_shared/documentos_piloto.json" with {
  type: "json",
};

function assert(condition: unknown, message = "La condición no se cumplió") {
  if (!condition) throw new Error(message);
}

function assertEquals(actual: unknown, expected: unknown) {
  if (actual !== expected) {
    throw new Error(`Esperado ${expected}, recibido ${actual}`);
  }
}

function assertThrows(action: () => void) {
  try {
    action();
  } catch (_) {
    return;
  }
  throw new Error("Se esperaba que la operación fallara");
}

Deno.test("acepta únicamente la ruta temporal del UID verificado", () => {
  validateStoragePath("firebase-user/123456.pdf", "firebase-user");
  assertThrows(() =>
    validateStoragePath("otro-usuario/123456.pdf", "firebase-user")
  );
  assertThrows(() =>
    validateStoragePath("firebase-user/../otro.pdf", "firebase-user")
  );
});

Deno.test("OPTIONS conserva el contrato CORS sin autenticar", async () => {
  const response = await handleOcrRequest(
    new Request("https://testing.invalid/ocr-process", { method: "OPTIONS" }),
  );
  assertEquals(response.status, 200);
  assert(response.headers.has("access-control-allow-origin"));
  assert(response.headers.get("access-control-allow-headers")?.includes(
    "x-firebase-appcheck",
  ));
});

Deno.test("rechaza métodos distintos de POST", async () => {
  const response = await handleOcrRequest(
    new Request("https://testing.invalid/ocr-process", { method: "GET" }),
  );
  assertEquals(response.status, 405);
  const body = await response.json();
  assertEquals(body.ok, false);
});

Deno.test("rechaza POST sin Firebase ID token", async () => {
  const response = await handleOcrRequest(
    new Request("https://testing.invalid/ocr-process", { method: "POST" }),
  );
  assertEquals(response.status, 401);
  const body = await response.json();
  assertEquals(body.ok, false);
});

Deno.test("OCR Testing rechaza credenciales y acceso al piloto antes de Storage o consumo", async () => {
  for (const [auth, app, uid, status, checks] of [
    [undefined, undefined, null, 401, ""],
    [undefined, "app-válida", null, 401, ""],
    ["jwt-válido", undefined, null, 401, ""],
    ["jwt-inválido", "app-válida", null, 401, "auth"],
    ["jwt-válido", "app-inválida", null, 401, "auth,app"],
    ["jwt-válido", "app-válida", null, 403, "auth,app,piloto"],
    ["jwt-válido", "app-válida", "otro-uid", 403, "auth,app,piloto"],
  ] as const) {
    const comprobaciones: string[] = [];
    const handler = createOcrHandler({
      verifyIdentity(token) {
        comprobaciones.push("auth");
        if (token !== "jwt-válido") throw new Error("Token inválido");
        return Promise.resolve({ uid: "firebase-user" });
      },
      verifyAppCheck(token) {
        comprobaciones.push("app");
        if (token !== "app-válida") throw new Error("App Check inválido");
        return Promise.resolve();
      },
      authorizeStudent() {
        comprobaciones.push("piloto");
        return Promise.resolve(uid);
      },
    });
    const headers = new Headers();
    if (auth) headers.set("Authorization", `Bearer ${auth}`);
    if (app) headers.set("X-Firebase-AppCheck", app);
    const response = await handler(
      new Request("https://testing.invalid/ocr-process", {
        method: "POST",
        headers,
        body: JSON.stringify({
          bucket: "ocr-temp",
          path: "firebase-user/documento.png",
          mimeType: "image/png",
        }),
      }),
    );
    assertEquals(response.status, status);
    assertEquals(comprobaciones.join(","), checks);
  }
});

Deno.test("OCR responde 503 si no logra clasificar al llamador", async () => {
  const handler = createOcrHandler({
    verifyIdentity: () => Promise.resolve({ uid: "firebase-user" }),
    verifyAppCheck: () => Promise.resolve(),
    authorizeStudent: () => {
      throw new Error("dependencia caída");
    },
  });
  const response = await handler(
    new Request("https://testing.invalid/ocr-process", {
      method: "POST",
      headers: {
        Authorization: "Bearer jwt-validado",
        "X-Firebase-AppCheck": "app-válida",
      },
      body: "cuerpo deliberadamente inválido",
    }),
  );
  assertEquals(response.status, 503);
});

Deno.test("OCR admite originales en la ventana autorizada y conserva el bloqueo de presupuesto", async () => {
  const env = {
    SUPABASE_URL: "https://testing.invalid",
    SUPABASE_SERVICE_ROLE_KEY: "doble-de-prueba",
    EDUFLOW_VISION_PILOT_ENABLED: "false",
    EDUFLOW_VISION_DOCUMENTOS_ORIGINALES: "true",
  };
  const anterior = Object.keys(env).map((key) =>
    [key, Deno.env.get(key)] as const
  );
  const fetchReal = globalThis.fetch;
  try {
    Object.entries(env).forEach(([key, value]) => Deno.env.set(key, value));
    for (
      const [base64, importacionAcademica, habilitada, permitida] of [
        ["bm8gYXV0b3JpemFkbw==", null, true, false],
        ["bm8gYXV0b3JpemFkbw==", "horario", false, false],
        ["bm8gYXV0b3JpemFkbw==", "horario", true, true],
        ["bm8gYXV0b3JpemFkbw==", "malla", true, true],
        [documentos.horario.base64, null, false, true],
        [documentos.malla.base64, null, false, true],
      ] as const
    ) {
      Deno.env.set("EDUFLOW_VISION_DOCUMENTOS_ORIGINALES", String(habilitada));
      const rutas: string[] = [];
      const bytes = Uint8Array.from(atob(base64), (ch) => ch.charCodeAt(0));
      globalThis.fetch = (target, init) => {
        const url = new URL(String(target));
        assertEquals(url.hostname, "testing.invalid");
        rutas.push(url.pathname);
        if (init?.method === "DELETE") {
          return Promise.resolve(Response.json([]));
        }
        if (url.pathname === "/rest/v1/ocr_cache") {
          return Promise.resolve(Response.json([]));
        }
        assert(url.pathname.startsWith("/storage/v1/object/ocr-temp/"));
        return Promise.resolve(
          new Response(bytes, { headers: { "content-type": "image/png" } }),
        );
      };
      const handler = createOcrHandler({
        verifyIdentity: () => Promise.resolve({ uid: "alumno-piloto" }),
        verifyAppCheck: () => Promise.resolve(),
        authorizeStudent: () => Promise.resolve("alumno-piloto"),
      });
      const respuesta = await handler(
        new Request("https://testing.invalid/ocr-process", {
          method: "POST",
          headers: {
            authorization: "Bearer token-ficticio",
            "X-Firebase-AppCheck": "app-valida",
          },
          body: JSON.stringify({
            bucket: "ocr-temp",
            path: "alumno-piloto/foto.png",
            mimeType: "image/png",
            importacionAcademica,
          }),
        }),
      );
      assertEquals(respuesta.status, permitida ? 503 : 403);
      assertEquals(rutas.includes("/rest/v1/ocr_cache"), permitida);
      assertEquals(rutas.length, permitida ? 3 : 2);
    }

    const repeticiones: string[] = [];
    const bytes = Uint8Array.from(
      atob(documentos.horario.base64),
      (ch) => ch.charCodeAt(0),
    );
    globalThis.fetch = (target, init) => {
      const url = new URL(String(target));
      assertEquals(url.hostname, "testing.invalid");
      if (url.pathname === "/rest/v1/ocr_cache") {
        repeticiones.push(url.searchParams.get("document_hash") ?? "");
        return Promise.resolve(Response.json([{ result: { blocks: [] } }]));
      }
      assert(url.pathname.startsWith("/storage/v1/object/ocr-temp/"));
      return Promise.resolve(
        init?.method === "DELETE"
          ? Response.json([])
          : new Response(bytes, { headers: { "content-type": "image/png" } }),
      );
    };
    const handler = createOcrHandler({
      verifyIdentity: () => Promise.resolve({ uid: "alumno-piloto" }),
      verifyAppCheck: () => Promise.resolve(),
      authorizeStudent: () => Promise.resolve("alumno-piloto"),
    });
    for (const archivo of ["primero.png", "repetido.png"]) {
      const respuesta = await handler(
        new Request("https://testing.invalid/ocr-process", {
          method: "POST",
          headers: {
            authorization: "Bearer token-ficticio",
            "X-Firebase-AppCheck": "app-valida",
          },
          body: JSON.stringify({
            bucket: "ocr-temp",
            path: `alumno-piloto/${archivo}`,
            mimeType: "image/png",
          }),
        }),
      );
      assertEquals(respuesta.status, 200);
      assertEquals((await respuesta.json()).cacheHit, true);
    }
    assertEquals(repeticiones.length, 2);
    for (const filtro of repeticiones) {
      assertEquals(filtro, `eq.${documentos.horario.sha256}`);
    }
  } finally {
    globalThis.fetch = fetchReal;
    for (const [key, value] of anterior) {
      if (value === undefined) Deno.env.delete(key);
      else Deno.env.set(key, value);
    }
  }
});

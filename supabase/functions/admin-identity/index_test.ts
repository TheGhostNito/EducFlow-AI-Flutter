import { generateKeyPairSync, sign } from "node:crypto";
import { cert, deleteApp, initializeApp } from "npm:firebase-admin@13.5.0/app";
import { getAuth } from "npm:firebase-admin@13.5.0/auth";
import identidad from "./index.ts";
import { solicitudReanudar } from "../../tests/reanudar_identidad_testing.ts";

const proyecto = "eduflow-ai-testing";
const uid = "actor-sintetico";
const claveServidor = "clave-servidor-ficticia";
const secreto = "a".repeat(64);
const ruta =
  "https://oxrvksaljxcwdhkeapej.supabase.co/functions/v1/admin-identity";
const issuer = `https://securetoken.google.com/${proyecto}`;

Deno.test("admin-identity verifica Firebase y protege ambas rutas con Edge cerrado", async (t) => {
  const { publicKey, privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    publicKeyEncoding: { type: "spki", format: "pem" },
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
  });
  const cuenta = {
    project_id: proyecto,
    client_email: `identidad-sintetica@${proyecto}.iam.gserviceaccount.com`,
    private_key: privateKey,
  };
  const variables = {
    EDUFLOW_FIREBASE_PROJECT_ID: proyecto,
    EDUFLOW_IDENTITY_EXECUTOR_ENABLED: "false",
    EDUFLOW_IDENTITY_EXECUTOR_SECRET: secreto,
    EDUFLOW_IDENTITY_SERVICE_ACCOUNT_B64: btoa(JSON.stringify(cuenta)),
    SUPABASE_URL: new URL(ruta).origin,
    SUPABASE_ANON_KEY: "clave-publica-ficticia",
    SUPABASE_SERVICE_ROLE_KEY: claveServidor,
  };
  const previas = Object.keys(variables).map((key) =>
    [key, Deno.env.get(key)] as const
  );
  const fetchOriginal = globalThis.fetch;
  for (const [nombre, valor] of Object.entries(variables)) {
    Deno.env.set(nombre, valor);
  }
  const app = initializeApp({
    credential: cert({
      projectId: proyecto,
      clientEmail: cuenta.client_email,
      privateKey,
    }),
    projectId: proyecto,
  }, `educflow-identity-${proyecto}`);

  try {
    const auth = getAuth(app);
    const verifier = auth as unknown as {
      idTokenVerifier: {
        signatureVerifier: {
          keyFetcher: {
            fetchPublicKeys: () => Promise<Record<string, string>>;
          };
        };
      };
    };
    // Se sustituye la fuente de certificados, con la verificación real del SDK.
    verifier.idTokenVerifier.signatureVerifier.keyFetcher.fetchPublicKeys =
      async () => ({ prueba: publicKey });
    const ahora = Math.floor(Date.now() / 1000);
    let validoDesde = ahora - 120;
    const getUserOriginal = auth.getUser;
    auth.getUser = async (solicitado) => {
      if (solicitado !== uid) throw new Error("UID inesperado");
      return {
        uid,
        disabled: false,
        tokensValidAfterTime: new Date(validoDesde * 1000).toUTCString(),
      } as Awaited<ReturnType<typeof getUserOriginal>>;
    };
    let consultas = 0;
    globalThis.fetch = async (entrada, opciones) => {
      if (
        String(entrada) !==
          new URL("/rest/v1/rpc/admin_contexto_actual", ruta).href ||
        new Headers(opciones?.headers).get("apikey") !==
          variables.SUPABASE_ANON_KEY
      ) throw new Error("RPC o credenciales inesperadas");
      consultas++;
      return Response.json({
        acceso_administrativo: true,
        usuario_uid: uid,
        permisos: ["solicitudes.informacion.crear"],
      });
    };

    function jwt(extra: Record<string, unknown> = {}) {
      const encode = (value: object) =>
        new Uint8Array(new TextEncoder().encode(JSON.stringify(value)))
          .toBase64({
            alphabet: "base64url",
            omitPadding: true,
          });
      const mensaje = encode({ alg: "RS256", kid: "prueba" }) + "." + encode({
        aud: proyecto,
        iss: issuer,
        sub: uid,
        auth_time: ahora - 60,
        iat: ahora - 60,
        exp: ahora + 300,
        ...extra,
      });
      return mensaje + "." +
        sign("RSA-SHA256", Buffer.from(mensaje), privateKey)
          .toString("base64url");
    }

    async function esperar(
      status: number,
      codigo: string,
      body: object,
      token?: string,
      apiKey?: string,
    ) {
      const headers = new Headers({ "Content-Type": "application/json" });
      if (token) headers.set("Authorization", `Bearer ${token}`);
      if (apiKey) headers.set("apikey", apiKey);
      const respuesta = await identidad.fetch(
        new Request(ruta, {
          method: "POST",
          body: JSON.stringify(body),
          headers,
        }),
      );
      const datos = await respuesta.json();
      if (respuesta.status !== status || datos.codigo !== codigo) {
        throw new Error(
          `Esperado ${status} ${codigo}, recibido ${respuesta.status} ${datos.codigo}`,
        );
      }
    }

    const comprobar = { tipo: "verificar_acceso" };
    const operacion = {
      tipo: "critica",
      id: "2d957956-a53d-4b2e-9b42-9dcf59af4bd0",
    };
    const legitimo = jwt();
    await t.step("ausente, inválido, firma manipulada", async () => {
      await esperar(401, "sesion_invalida", comprobar);
      await esperar(401, "sesion_invalida", comprobar, "invalido");
      const [header, payload, firma] = legitimo.split(".");
      const cambiada = (firma[0] === "A" ? "B" : "A") + firma.slice(1);
      await esperar(
        401,
        "sesion_invalida",
        comprobar,
        `${header}.${payload}.${cambiada}`,
      );
    });
    await t.step(
      "JWT firmado expirado, revocado y de otro proyecto",
      async () => {
        await esperar(
          401,
          "sesion_invalida",
          comprobar,
          jwt({ exp: ahora - 1 }),
        );
        await esperar(
          401,
          "sesion_invalida",
          comprobar,
          jwt({
            aud: "otro-proyecto",
            iss: "https://securetoken.google.com/otro-proyecto",
          }),
        );
        validoDesde = ahora - 5;
        await esperar(401, "sesion_invalida", comprobar, legitimo);
        validoDesde = ahora - 120;
      },
    );
    await t.step(
      "JWT legítimo, rol insuficiente y puerta operativa",
      async () => {
        await esperar(403, "permiso_insuficiente", comprobar, legitimo);
        await esperar(503, "ejecutor_cerrado", operacion, legitimo);
        if (consultas !== 1) throw new Error("Hubo consultas SQL inesperadas");
      },
    );
    await t.step(
      "reanudar exige las dos credenciales y la puerta Edge",
      async () => {
        const interno = { tipo: "reanudar" };
        await esperar(401, "sesion_invalida", interno, legitimo, claveServidor);
        await esperar(401, "sesion_invalida", interno, secreto);
        await esperar(
          401,
          "sesion_invalida",
          interno,
          secreto,
          variables.SUPABASE_ANON_KEY,
        );
        await esperar(
          401,
          "sesion_invalida",
          interno,
          "b".repeat(64),
          claveServidor,
        );
        await esperar(503, "ejecutor_cerrado", interno, secreto, claveServidor);
        if (consultas !== 1) {
          throw new Error("La reanudación cerrada consultó SQL");
        }
      },
    );
    await t.step(
      "el cliente Testing entrega las dos credenciales y consulta una vez",
      async () => {
        Deno.env.set("EDUFLOW_IDENTITY_EXECUTOR_ENABLED", "true");
        let llamadas = 0;
        globalThis.fetch = async (entrada, opciones) => {
          const cabeceras = new Headers(opciones?.headers);
          const parametros = JSON.parse(String(opciones?.body));
          if (
            String(entrada) !==
              new URL("/rest/v1/rpc/admin_reanudar_identidad", ruta).href ||
            cabeceras.get("apikey") !== claveServidor ||
            cabeceras.get("authorization") !== `Bearer ${claveServidor}` ||
            parametros.p_secreto !== secreto ||
            !/^[0-9a-f-]{36}$/.test(parametros.p_lease)
          ) throw new Error("Contrato interno RPC inesperado");
          llamadas++;
          return Response.json(null);
        };
        const r = await identidad.fetch(
          solicitudReanudar(secreto, claveServidor),
        );
        const respuesta = await r.json();
        if (
          r.status !== 200 || respuesta.exito !== true ||
          respuesta.procesadas !== 0 || llamadas !== 1
        ) {
          throw new Error(
            "La solicitud interna autorizada no consultó el trabajo pendiente",
          );
        }
      },
    );
    await t.step(
      "mantenimiento exige Firebase y la decisión SQL con identidad cerrada",
      async () => {
        Deno.env.set("EDUFLOW_IDENTITY_EXECUTOR_ENABLED", "false");
        const mantenimiento = {
          tipo: "mantenimiento",
          id: operacion.id,
          accion: "mantenimiento.activar",
          datos: { motivo: "Motivo sintético" },
        };
        let llamadas = 0;
        globalThis.fetch = async (entrada, opciones) => {
          const headers = new Headers(opciones?.headers);
          const parametros = JSON.parse(String(opciones?.body));
          if (
            String(entrada) !==
              new URL(
                "/rest/v1/rpc/admin_coordinar_mantenimiento_testing",
                ruta,
              ).href ||
            headers.get("authorization") !== `Bearer ${claveServidor}` ||
            parametros.p_actor !== uid || parametros.p_id !== operacion.id ||
            parametros.p_paso !== "preparar" ||
            parametros.p_accion !== mantenimiento.accion
          ) throw new Error("Autorización de mantenimiento inesperada");
          llamadas++;
          return Response.json({ code: "42501" }, { status: 403 });
        };
        await esperar(401, "sesion_invalida", mantenimiento);
        await esperar(401, "sesion_invalida", mantenimiento, "inválido");
        await esperar(403, "condiciones_no_cumplidas", mantenimiento, legitimo);
        if (llamadas !== 1) throw new Error("Se omitió la autorización SQL");
      },
    );
  } finally {
    globalThis.fetch = fetchOriginal;
    await deleteApp(app);
    for (const [nombre, valor] of previas) {
      if (valor === undefined) Deno.env.delete(nombre);
      else Deno.env.set(nombre, valor);
    }
  }
});

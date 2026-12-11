import {
  resolveStudentUid,
  StudentAccessUnavailable,
} from "./student_access.ts";

const configuration = () => ({
  url: "https://example.invalid",
  key: "clave-publica-de-prueba",
});

Deno.test("manda la credencial del usuario al RPC estudiantil mediante la clave pública", async () => {
  const uid = await resolveStudentUid(
    "jwt-prueba",
    configuration,
    async (url, init) => {
      const headers = new Headers(init?.headers);
      if (
        headers.get("authorization") !== "Bearer jwt-prueba" ||
        headers.get("apikey") !== "clave-publica-de-prueba" ||
        init?.method !== "POST" ||
        new URL(String(url)).pathname !==
          "/rest/v1/rpc/current_educflow_firebase_uid"
      ) {
        throw new Error("Petición incorrecta");
      }
      return Response.json("uid-estudiantil");
    },
  );
  if (uid !== "uid-estudiantil") throw new Error("UID incorrecto");
});

Deno.test("una cuenta denegada conserva el resultado nulo", async () => {
  for (
    const response of [
      Response.json(null),
      new Response(null, { status: 401 }),
      new Response(null, { status: 403 }),
    ]
  ) {
    const uid = await resolveStudentUid(
      "jwt",
      configuration,
      async () => response,
    );
    if (uid !== null) throw new Error("Se autorizó una cuenta denegada");
  }
});

Deno.test("la dependencia indisponible o una respuesta inválida se cierran", async () => {
  for (
    const response of [
      new Response(null, { status: 404 }),
      new Response(null, { status: 503 }),
      Response.json(["uid"]),
      new Response("no es JSON"),
    ]
  ) {
    try {
      await resolveStudentUid("jwt", configuration, async () => response);
    } catch (error) {
      if (error instanceof StudentAccessUnavailable) continue;
      throw error;
    }
    throw new Error("Se esperaba indisponibilidad de autorización");
  }
});

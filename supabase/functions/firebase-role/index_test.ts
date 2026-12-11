import {
  authenticatedClaims,
  createHandler,
  resolveRoleDeployment,
  RolePreparationError,
  validateIdentity,
} from "./index.ts";

const testing = "https://oxrvksaljxcwdhkeapej.supabase.co";
const produccion = "https://ubjmdfwkjgblnjgmufpc.supabase.co";

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

Deno.test("firebase-role delimita la preparación de claims al Supabase de Testing", () => {
  resolveRoleDeployment(testing, undefined);
  for (
    const value of [
      undefined,
      produccion,
      "https://oxrvksaljxcwdhkeapej.supabase.co.example.invalid",
      "https://oxrvksaljxcwdhkeapej.supabase.co/?forward=true",
    ]
  ) {
    try {
      resolveRoleDeployment(value, undefined);
    } catch (error) {
      assert(
        error instanceof RolePreparationError,
        "Debe fallar por configuración",
      );
      continue;
    }
    throw new Error("Se aceptó un destino distinto de Testing");
  }
});

Deno.test("Producción requiere que el proyecto y el destino coincidan", () => {
  const identity = resolveRoleDeployment(produccion, "educflow-ai");
  assert(identity.projectId === "educflow-ai", "Debe usar Firebase productivo");
  for (
    const [target, project] of [
      [produccion, "eduflow-ai-testing"],
      [testing, "educflow-ai"],
      [produccion + ".example.invalid", "educflow-ai"],
      [produccion, ""],
    ]
  ) {
    try {
      resolveRoleDeployment(target, project);
    } catch (error) {
      assert(
        error instanceof RolePreparationError,
        "Debe fallar por configuración",
      );
      continue;
    }
    throw new Error("Se aceptaron proyectos que no coinciden");
  }
});
Deno.test("rechaza solicitudes sin Firebase ID token", async () => {
  let calls = 0;
  const handler = createHandler(async () => {
    calls++;
    return { refreshToken: false };
  });
  const response = await handler(
    new Request("https://testing.invalid/firebase-role", { method: "POST" }),
  );
  assert(response.status === 401, "Debe responder 401");
  assert(calls === 0, "No debe invocar Firebase Admin");
});

Deno.test("devuelve el contrato esperado sin exponer el token", async () => {
  const secretToken = "firebase.testing.secret";
  const handler = createHandler(async (token) => {
    assert(token === secretToken, "Debe validar el bearer recibido");
    return { refreshToken: true };
  });
  const response = await handler(
    new Request("https://testing.invalid/firebase-role", {
      method: "POST",
      headers: { Authorization: `Bearer ${secretToken}` },
    }),
  );
  const body = JSON.stringify(await response.json());
  assert(response.status === 200, "Debe responder 200");
  assert(body.includes('"success":true'), "Debe informar éxito");
  assert(body.includes('"refreshToken":true'), "Debe solicitar refresh");
  assert(!body.includes(secretToken), "Nunca debe devolver el token");
});

Deno.test("expone solo una categoría segura de autenticación", async () => {
  const handler = createHandler(async () => {
    throw new RolePreparationError("revoked_token", 401);
  });
  const response = await handler(
    new Request("https://testing.invalid/firebase-role", {
      method: "POST",
      headers: { Authorization: "Bearer token-no-registrable" },
    }),
  );
  const body = await response.json() as Record<string, unknown>;
  assert(response.status === 401, "Debe conservar el estado seguro");
  assert(body.error === "revoked_token", "Debe clasificar la revocación");
});

Deno.test("acepta solo identidad Firebase Testing y UID coherente", () => {
  const testingIdentity = resolveRoleDeployment(testing, undefined);
  const uid = validateIdentity({
    aud: "eduflow-ai-testing",
    iss: "https://securetoken.google.com/eduflow-ai-testing",
    uid: "testing-user",
    sub: "testing-user",
  }, testingIdentity);
  assert(uid === "testing-user", "Debe devolver el UID validado");

  let rejected = false;
  try {
    validateIdentity({
      aud: "educflow-ai",
      iss: "https://securetoken.google.com/educflow-ai",
      uid: "production-user",
      sub: "production-user",
    }, testingIdentity);
  } catch (error) {
    rejected = error instanceof RolePreparationError &&
      error.category === "project_mismatch";
  }
  assert(rejected, "Debe rechazar tokens de producción");
});

Deno.test("conserva claims anteriores al asignar authenticated", () => {
  const update = authenticatedClaims({ plan: "testing", beta: true });
  assert(update.changed, "Debe solicitar renovación al agregar el rol");
  assert(update.claims.plan === "testing", "Debe conservar el plan");
  assert(update.claims.beta === true, "Debe conservar otros claims");
  assert(update.claims.role === "authenticated", "Debe agregar el rol");

  const unchanged = authenticatedClaims({ role: "authenticated", plan: "x" });
  assert(!unchanged.changed, "No debe reescribir un rol ya preparado");
  assert(unchanged.claims.plan === "x", "Debe conservar claims existentes");
});

import { resolveFirebaseIdentity } from "../ocr-process/firebase_identity.ts";
import { verificarIdentidadGemini } from "./firebase_verification.ts";

const identidad = resolveFirebaseIdentity("eduflow-ai-testing");
const appId = "app-de-testing";
const actor = {
  iss: identidad.issuer,
  aud: identidad.projectId,
  uid: "estudiante-ficticio",
  sub: "estudiante-ficticio",
};

Deno.test("Gemini exige revocación, proyecto Firebase y App Check de una app admitida", async () => {
  for (
    const caso of [
      "valido",
      "invalido",
      "revocado",
      "otro-proyecto",
      "appcheck-invalido",
      "app-no-admitida",
      "sujeto-inconsistente",
    ]
  ) {
    let consultaRevocacion = false;
    let consultaAppCheck = false;
    const uid = await verificarIdentidadGemini(
      "jwt-doble",
      "appcheck-doble",
      identidad,
      [appId],
      {
        verifyIdToken: async (_, revocacion) => {
          consultaRevocacion = revocacion;
          if (caso === "invalido" || caso === "revocado") throw new Error(caso);
          if (caso === "otro-proyecto") {
            return { ...actor, aud: "proyecto-ajeno" };
          }
          if (caso === "sujeto-inconsistente") {
            return { ...actor, sub: "otra-cuenta" };
          }
          return actor;
        },
      },
      {
        verifyToken: async () => {
          consultaAppCheck = true;
          if (caso === "appcheck-invalido") {
            throw new Error(caso);
          }
          return { appId: caso === "app-no-admitida" ? "app-ajena" : appId };
        },
      },
    );
    if (
      !consultaRevocacion || !consultaAppCheck ||
      uid !== (caso === "valido" ? actor.uid : null)
    ) {
      throw new Error(`Resultado inesperado al comprobar ${caso}`);
    }
  }
});

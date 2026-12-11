import {
  assertFirebaseClaimsIdentity,
  type FirebaseIdentity,
} from "../ocr-process/firebase_identity.ts";

export async function verificarIdentidadGemini(
  token: string,
  attestation: string,
  identidad: FirebaseIdentity,
  apps: readonly string[],
  auth: {
    verifyIdToken: (token: string, checkRevoked: boolean) => Promise<
      Record<string, unknown> & { uid: string; sub: string }
    >;
  },
  appCheck: { verifyToken: (token: string) => Promise<{ appId: string }> },
): Promise<string | null> {
  try {
    const [actor, origenApp] = await Promise.all([
      auth.verifyIdToken(token, true),
      appCheck.verifyToken(attestation),
    ]);
    assertFirebaseClaimsIdentity(actor, identidad);
    return actor.uid && actor.uid === actor.sub &&
        apps.includes(origenApp.appId)
      ? actor.uid
      : null;
  } catch {
    return null;
  }
}

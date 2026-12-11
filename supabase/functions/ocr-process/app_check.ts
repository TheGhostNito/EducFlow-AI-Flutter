import {
  createRemoteJWKSet,
  jwtVerify,
  type JWTVerifyGetKey,
} from "npm:jose@6.1.0";
import {
  PRODUCTION_FIREBASE_PROJECT_ID,
  TESTING_FIREBASE_PROJECT_ID,
} from "./firebase_identity.ts";

const appsByProject = {
  [PRODUCTION_FIREBASE_PROJECT_ID]: {
    projectNumber: "621346416674",
    apps: [
      "1:621346416674:android:ebdfb4dcdf7d41c8dd027b",
      "1:621346416674:web:9bb370b60d4c7a34dd027b",
    ],
  },
  [TESTING_FIREBASE_PROJECT_ID]: {
    projectNumber: "495312343955",
    apps: [
      "1:495312343955:android:3ca51a17095d2702f9ce66",
      "1:495312343955:web:b5e677017f65d3f5f9ce66",
    ],
  },
};
const getAppCheckKey = createRemoteJWKSet(
  new URL("https://firebaseappcheck.googleapis.com/v1/jwks"),
);

export async function verifyOcrAppCheck(
  token: string,
  projectId: string,
  getKey: JWTVerifyGetKey = getAppCheckKey,
): Promise<void> {
  if (projectId !== PRODUCTION_FIREBASE_PROJECT_ID && projectId !== TESTING_FIREBASE_PROJECT_ID) {
    throw new Error("Proyecto Firebase no autorizado para OCR.");
  }
  const { projectNumber, apps } = appsByProject[projectId];
  const { payload } = await jwtVerify(token, getKey, {
    algorithms: ["RS256"],
    typ: "JWT",
    issuer: `https://firebaseappcheck.googleapis.com/${projectNumber}`,
    audience: `projects/${projectNumber}`,
    requiredClaims: ["exp", "sub"],
  });
  if (!payload.sub || !apps.includes(payload.sub)) {
    throw new Error("Aplicación no autorizada para OCR.");
  }
}

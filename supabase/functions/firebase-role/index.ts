import {
  type App,
  cert,
  getApps,
  initializeApp,
} from "npm:firebase-admin@14.3.0/app";
import { getAuth } from "npm:firebase-admin@14.3.0/auth";
import {
  assertFirebaseClaimsIdentity,
  FIREBASE_PROJECT_ID_ENV,
  type FirebaseIdentity,
  PRODUCTION_FIREBASE_PROJECT_ID,
  PRODUCTION_SUPABASE_PROJECT_REF,
  resolveFirebaseIdentity,
  TESTING_FIREBASE_PROJECT_ID,
  TESTING_SUPABASE_PROJECT_REF,
} from "../ocr-process/firebase_identity.ts";

const SERVICE_ACCOUNT_SECRET = "FIREBASE_SERVICE_ACCOUNT_B64";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type RolePreparationResult = {
  refreshToken: boolean;
};

type RolePreparer = (token: string) => Promise<RolePreparationResult>;

type FirebaseServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

export class RolePreparationError extends Error {
  constructor(
    readonly category: string,
    readonly status: number,
  ) {
    super(category);
    this.name = "RolePreparationError";
  }
}

function jsonResponse(body: unknown, status = 200): Response {
  return Response.json(body, {
    status,
    headers: {
      ...CORS_HEADERS,
      "Cache-Control": "no-store",
    },
  });
}

function bearerToken(request: Request): string | null {
  const authorization = request.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return null;
  const token = authorization.slice(7).trim();
  return token.length > 0 ? token : null;
}

function decodeServiceAccount(projectId: string): FirebaseServiceAccount {
  const encoded = Deno.env.get(SERVICE_ACCOUNT_SECRET);
  if (!encoded) {
    throw new RolePreparationError("server_configuration", 500);
  }

  try {
    const bytes = Uint8Array.from(
      atob(encoded),
      (character) => character.charCodeAt(0),
    );
    const parsed = JSON.parse(
      new TextDecoder().decode(bytes),
    ) as Partial<FirebaseServiceAccount>;
    if (
      parsed.project_id !== projectId ||
      typeof parsed.client_email !== "string" ||
      parsed.client_email.length === 0 ||
      typeof parsed.private_key !== "string" ||
      parsed.private_key.length === 0
    ) {
      throw new RolePreparationError("server_configuration", 500);
    }
    return parsed as FirebaseServiceAccount;
  } catch (error) {
    if (error instanceof RolePreparationError) throw error;
    throw new RolePreparationError("server_configuration", 500);
  }
}

function firebaseApp(projectId: string): App {
  const name = "educflow-role-" + projectId;
  const existing = getApps().find((app) => app.name === name);
  if (existing != null) return existing;

  const account = decodeServiceAccount(projectId);
  return initializeApp(
    {
      credential: cert({
        projectId: account.project_id,
        clientEmail: account.client_email,
        privateKey: account.private_key,
      }),
      projectId,
    },
    name,
  );
}

function firebaseErrorCode(error: unknown): string {
  if (
    error != null &&
    typeof error === "object" &&
    "code" in error &&
    typeof error.code === "string"
  ) {
    return error.code;
  }
  return "unknown";
}

function mapFirebaseError(error: unknown): RolePreparationError {
  const code = firebaseErrorCode(error);
  if (code === "auth/id-token-expired") {
    return new RolePreparationError("expired_token", 401);
  }
  if (code === "auth/id-token-revoked") {
    return new RolePreparationError("revoked_token", 401);
  }
  if (code === "auth/user-disabled") {
    return new RolePreparationError("disabled_account", 403);
  }
  if (
    code === "auth/argument-error" ||
    code === "auth/invalid-id-token" ||
    code === "auth/invalid-argument" ||
    code === "auth/user-not-found"
  ) {
    return new RolePreparationError("invalid_token", 401);
  }
  if (
    code === "auth/insufficient-permission" ||
    code === "auth/invalid-credential" ||
    code === "auth/project-not-found"
  ) {
    return new RolePreparationError("server_configuration", 500);
  }
  if (
    code === "auth/claims-too-large" ||
    code === "auth/reserved-claims"
  ) {
    return new RolePreparationError("role_assignment_failed", 500);
  }
  if (code === "auth/internal-error") {
    return new RolePreparationError("firebase_admin_unavailable", 503);
  }
  if (code.startsWith("auth/")) {
    return new RolePreparationError("firebase_auth_rejected", 401);
  }
  return new RolePreparationError("firebase_admin_unavailable", 503);
}

export function validateIdentity(decoded: {
  aud?: unknown;
  iss?: unknown;
  uid?: unknown;
  sub?: unknown;
}, identity: FirebaseIdentity): string {
  try {
    assertFirebaseClaimsIdentity(decoded, identity);
  } catch {
    throw new RolePreparationError("project_mismatch", 401);
  }
  if (
    typeof decoded.uid !== "string" ||
    decoded.uid.length === 0 ||
    decoded.uid !== decoded.sub
  ) {
    throw new RolePreparationError("uid_mismatch", 401);
  }
  return decoded.uid;
}

export function authenticatedClaims(
  current: Readonly<Record<string, unknown>>,
): { claims: Record<string, unknown>; changed: boolean } {
  return {
    claims: { ...current, role: "authenticated" },
    changed: current.role !== "authenticated",
  };
}

export function resolveRoleDeployment(
  value: string | undefined,
  configuredProjectId: string | undefined,
): FirebaseIdentity {
  try {
    const identity = resolveFirebaseIdentity(
      configuredProjectId ?? TESTING_FIREBASE_PROJECT_ID,
    );
    const projectRef = identity.projectId === PRODUCTION_FIREBASE_PROJECT_ID
      ? PRODUCTION_SUPABASE_PROJECT_REF
      : TESTING_SUPABASE_PROJECT_REF;
    const url = new URL(value ?? "");
    if (
      url.origin === `https://${projectRef}.supabase.co` &&
      url.pathname === "/" &&
      !url.username && !url.password && !url.search && !url.hash
    ) return identity;
  } catch {
    // Un origen inválido se trata como un error de configuración.
  }
  throw new RolePreparationError("server_configuration", 500);
}

async function prepareRoleForDeployment(
  token: string,
): Promise<RolePreparationResult> {
  try {
    const identity = resolveRoleDeployment(
      Deno.env.get("SUPABASE_URL"),
      Deno.env.get(FIREBASE_PROJECT_ID_ENV),
    );
    const auth = getAuth(firebaseApp(identity.projectId));
    // true obliga a Firebase Admin a comprobar revocación y cuenta deshabilitada.
    const decoded = await auth.verifyIdToken(token, true);
    const uid = validateIdentity(decoded, identity);

    // getUser conserva una comprobación explícita del estado y del UID antes
    // de modificar claims, incluso después de verifyIdToken(..., true).
    const user = await auth.getUser(uid);
    if (user.uid !== uid) {
      throw new RolePreparationError("uid_mismatch", 401);
    }
    if (user.disabled) {
      throw new RolePreparationError("disabled_account", 403);
    }

    const roleUpdate = authenticatedClaims(user.customClaims ?? {});
    if (roleUpdate.changed) {
      await auth.setCustomUserClaims(uid, roleUpdate.claims);
    }
    return { refreshToken: roleUpdate.changed };
  } catch (error) {
    if (error instanceof RolePreparationError) throw error;
    throw mapFirebaseError(error);
  }
}

export function createHandler(
  prepareRole: RolePreparer = prepareRoleForDeployment,
): (request: Request) => Promise<Response> {
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }
    if (request.method !== "POST") {
      return jsonResponse({ success: false, error: "method_not_allowed" }, 405);
    }

    const token = bearerToken(request);
    if (token == null) {
      return jsonResponse({ success: false, error: "missing_token" }, 401);
    }

    try {
      const result = await prepareRole(token);
      return jsonResponse({
        success: true,
        changed: result.refreshToken,
        refreshToken: result.refreshToken,
      });
    } catch (error) {
      const failure = error instanceof RolePreparationError
        ? error
        : new RolePreparationError("internal_error", 500);
      // No registrar token, UID, claims, cuerpo ni mensajes del SDK.
      console.error(
        `firebase-role: category=${failure.category}; status=${failure.status}`,
      );
      return jsonResponse(
        { success: false, error: failure.category },
        failure.status,
      );
    }
  };
}

export default { fetch: createHandler() };

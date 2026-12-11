export class StudentAccessUnavailable extends Error {
  constructor() {
    super("El servicio de autorización no está disponible.");
  }
}

export function studentAccessConfiguration() {
  const url = Deno.env.get("SUPABASE_URL");
  const configuredKeys = Deno.env.get("SUPABASE_PUBLISHABLE_KEYS");
  const keys = configuredKeys
    ? JSON.parse(configuredKeys) as Record<string, unknown> | null
    : null;
  const defaultKey = keys?.default;
  const key =
    (typeof defaultKey === "string" && defaultKey.trim()
      ? defaultKey
      : undefined) ??
      Object.values(keys ?? {}).find((value) =>
        typeof value === "string" && value
      ) ??
      Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ??
      Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || typeof key !== "string" || !key.trim()) {
    throw new StudentAccessUnavailable();
  }
  return { url, key };
}

export async function resolveStudentUid(
  token: string,
  getConfiguration = studentAccessConfiguration,
  request: typeof fetch = fetch,
  rpc: "current_educflow_firebase_uid" | "ocr_estudiante_piloto_actual" =
    "current_educflow_firebase_uid",
): Promise<string | null> {
  try {
    const { url, key } = getConfiguration();
    const response = await request(
      new URL(`/rest/v1/rpc/${rpc}`, url),
      {
        method: "POST",
        headers: {
          apikey: key,
          Authorization: `Bearer ${token}`,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: "{}",
        signal: AbortSignal.timeout(5000),
        redirect: "error",
      },
    );
    if (response.status === 401 || response.status === 403) return null;
    if (!response.ok) throw new StudentAccessUnavailable();
    const uid: unknown = await response.json();
    if (uid === null) return null;
    if (typeof uid !== "string" || !uid || uid !== uid.trim()) {
      throw new StudentAccessUnavailable();
    }
    return uid;
  } catch {
    throw new StudentAccessUnavailable();
  }
}

import { generateKeyPair, SignJWT } from "npm:jose@6.1.0";
import { verifyOcrAppCheck } from "./app_check.ts";

Deno.test("App Check de OCR valida firma, proyecto, vigencia y ambas aplicaciones de Testing", async (t) => {
  const { privateKey, publicKey } = await generateKeyPair("RS256");
  const otherSigningKey = (await generateKeyPair("RS256")).privateKey;
  const issuer = "https://firebaseappcheck.googleapis.com/495312343955";
  const audience = ["projects/495312343955", "projects/eduflow-ai-testing"];
  const android = "1:495312343955:android:3ca51a17095d2702f9ce66";
  const web = "1:495312343955:web:b5e677017f65d3f5f9ce66";
  const expires = Math.floor(Date.now() / 1000) + 900;
  const verify = (token: string) =>
    verifyOcrAppCheck(token, "eduflow-ai-testing", () => Promise.resolve(publicKey));
  const sign = (
    payload: Record<string, unknown> = {},
    key = privateKey,
    typ = "JWT",
  ) =>
    new SignJWT({
      iss: issuer,
      aud: audience,
      sub: android,
      exp: expires,
      ...payload,
    })
      .setProtectedHeader({ alg: "RS256", typ }).sign(key);

  await t.step("admite Android y PWA", async () => {
    await verify(await sign());
    await verify(await sign({ sub: web }));
  });
  const invalid = [
    ["firma", await sign({}, otherSigningKey)],
    ["tipo", await sign({}, privateKey, "at+jwt")],
    [
      "emisor",
      await sign({
        iss: "https://firebaseappcheck.googleapis.com/621346416674",
      }),
    ],
    ["audiencia", await sign({ aud: ["projects/621346416674"] })],
    ["app", await sign({ sub: "1:495312343955:android:otra" })],
    ["caducidad", await sign({ exp: expires - 1800 })],
    ["caducidad ausente", await sign({ exp: undefined })],
  ];
  for (const [reason, token] of invalid) {
    await t.step(`deniega ${reason} inválida`, async () => {
      try {
        await verify(token);
      } catch {
        return;
      }
      throw new Error(`Se aceptó App Check con ${reason} inválida`);
    });
  }
});

Deno.test("App Check OCR de Producción admite sus App IDs Android y Web", async (t) => {
  const { privateKey, publicKey } = await generateKeyPair("RS256");
  for (const appId of [
    "1:621346416674:android:ebdfb4dcdf7d41c8dd027b",
    "1:621346416674:web:9bb370b60d4c7a34dd027b",
  ]) {
    await t.step(appId.split(":")[2], async () => {
      const token = await new SignJWT({})
        .setProtectedHeader({ alg: "RS256", typ: "JWT" })
        .setIssuer("https://firebaseappcheck.googleapis.com/621346416674")
        .setAudience("projects/621346416674")
        .setSubject(appId)
        .setExpirationTime("10m")
        .sign(privateKey);
      await verifyOcrAppCheck(token, "educflow-ai", async () => publicKey);
      try {
        await verifyOcrAppCheck(token, "eduflow-ai-testing", async () => publicKey);
      } catch {
        return;
      }
      throw new Error("Testing aceptó una atestación productiva");
    });
  }
});

import { deepStrictEqual, equal, rejects } from "node:assert/strict";
import { deleteApp, initializeApp } from "npm:firebase-admin@13.5.0/app";
import {
  FieldValue,
  initializeFirestore,
  Timestamp,
} from "npm:firebase-admin@13.5.0/firestore";
import type { DocumentReference } from "npm:firebase-admin@13.5.0/firestore";
import {
  controlMantenimiento,
  coordinarMantenimiento,
  type OperacionMantenimiento,
} from "./mantenimiento.ts";

const ahora = BigInt(Date.now()) * 1000n;
const ventana = {
  id: "761f2d30-f7bc-4dc2-ac76-09e5be6cd7e3",
  orden: "1",
  fase: "preparada",
  inicio: String(ahora + 71n),
  fin: String(ahora + 60_000_836n),
} as const;
const completada = { fase: "completada" } as const;

Deno.test({
  name: "OF-002: transacción real en el emulador local de Firestore",
  ignore: Deno.env.get("TEST_MANTENIMIENTO_FIRESTORE") !== "1",
  async fn() {
    const host = Deno.env.get("FIRESTORE_EMULATOR_HOST") ?? "";
    if (!/^127\.0\.0\.1:\d+$/.test(host)) {
      throw new Error("Se requiere Firestore local");
    }
    const app = initializeApp(
      { projectId: "demo-educflow-corte" },
      "mantenimiento-emulador",
    );
    const db = initializeFirestore(app);
    const doc = db.collection("educflowControl").doc("piloto");
    try {
      await doc.set({ restringido: true, participantes: { estudiante: true } });
      const control = controlMantenimiento(doc);
      equal(await control.publicar(ventana), true);
      equal(
        (await doc.get()).data()?.mantenimiento.inicio instanceof Timestamp,
        true,
      );
      await control.retirar({ ...ventana, orden: "2", fase: "retirar" });
      equal(await control.publicar(ventana), false);
      deepStrictEqual((await doc.get()).data(), {
        restringido: true,
        participantes: { estudiante: true },
        mantenimientoOrden: "2",
      });
    } finally {
      await db.terminate();
      await deleteApp(app);
    }
  },
});

Deno.test("OF-002: exige la confirmación Firestore antes de activar SQL", async () => {
  const pasos: string[] = [];
  await coordinarMantenimiento(ventana.id, async (paso, id) => {
    equal(id, ventana.id);
    pasos.push(paso);
    return paso === "preparar" ? ventana : completada;
  }, async () => {
    pasos.push("firestore confirmado");
    return true;
  }, () => Promise.reject(new Error("No se debe retirar la cobertura")));
  deepStrictEqual(pasos, ["preparar", "firestore confirmado", "confirmar"]);
});

Deno.test("OF-002: rechazos e interrupciones no activan o duplican SQL", async () => {
  const pasos: string[] = [];
  let estado: OperacionMantenimiento = ventana;
  const sql: Parameters<typeof coordinarMantenimiento>[1] = async (paso) => {
    pasos.push(paso);
    if (paso === "revertir") estado = { ...ventana, fase: "revertir" };
    if (paso === "retirada") estado = { ...ventana, fase: "rechazada" };
    return estado;
  };
  await rejects(
    coordinarMantenimiento(
      ventana.id,
      sql,
      () => Promise.resolve(false),
      async () => {
        pasos.push("retirada confirmada");
      },
    ),
    { status: 409 },
  );
  deepStrictEqual(pasos, [
    "preparar",
    "revertir",
    "retirada confirmada",
    "retirada",
  ]);

  pasos.length = 0;
  await rejects(coordinarMantenimiento(
    ventana.id,
    async (paso) => {
      pasos.push(paso);
      return ventana;
    },
    () => Promise.reject(new Error("Firestore no respondió")),
    () => Promise.resolve(),
  ));
  deepStrictEqual(pasos, ["preparar"]);

  pasos.length = 0;
  const confirmar: typeof sql = async (paso) => {
    pasos.push(paso);
    if (paso === "confirmar") {
      estado = completada;
      throw new Error("Respuesta de SQL perdida después del commit");
    }
    return estado;
  };
  estado = ventana;
  const conservar = () =>
    Promise.reject(new Error("No se debe retirar la cobertura"));
  await rejects(
    coordinarMantenimiento(
      ventana.id,
      confirmar,
      () => Promise.resolve(true),
      conservar,
    ),
  );
  await coordinarMantenimiento(ventana.id, confirmar, conservar, conservar);
  deepStrictEqual(pasos, ["preparar", "confirmar", "preparar"]);
});

Deno.test("OF-002: un cierre interrumpido solo reintenta retirar Firestore", async () => {
  const pasos: string[] = [];
  const sql: Parameters<typeof coordinarMantenimiento>[1] = async (paso) => {
    pasos.push(paso);
    return paso === "retirada" ? completada : { ...ventana, fase: "retirar" };
  };
  const nuncaPublicar = () =>
    Promise.reject(new Error("El cierre no publica otra ventana"));
  await rejects(
    coordinarMantenimiento(
      ventana.id,
      sql,
      nuncaPublicar,
      () => Promise.reject(new Error("Interrumpido")),
    ),
  );
  await coordinarMantenimiento(null, sql, nuncaPublicar, async () => {
    pasos.push("retirada confirmada");
  });
  deepStrictEqual(pasos, [
    "preparar",
    "reanudar",
    "retirada confirmada",
    "retirada",
  ]);
});

Deno.test("OF-002: Firestore confirma fechas exactas y descarta escrituras obsoletas", async () => {
  let datos: Record<string, unknown> = {
    restringido: true,
    otroCampo: "se conserva",
  };
  const leer = async () => ({ data: () => datos });
  const referencia = {
    get: leer,
    firestore: {
      runTransaction: async (operar: (tx: unknown) => Promise<unknown>) =>
        operar({
          get: leer,
          update: (_doc: unknown, valores: Record<string, unknown>) => {
            for (const [campo, valor] of Object.entries(valores)) {
              if (
                valor instanceof FieldValue &&
                valor.isEqual(FieldValue.delete())
              ) delete datos[campo];
              else datos[campo] = valor;
            }
          },
        }),
    },
  } as unknown as DocumentReference;
  const control = controlMantenimiento(referencia);
  equal(await control.publicar(ventana), true);
  equal(await control.publicar(ventana), true);
  const publicada = datos.mantenimiento as {
    inicio: Timestamp;
    fin: Timestamp;
  };
  equal(publicada.inicio.nanoseconds % 1_000_000, 71_000);
  equal(publicada.fin.nanoseconds % 1_000_000, 836_000);
  equal(await control.publicar({ ...ventana, orden: "2" }), false);
  await control.retirar({ ...ventana, orden: "2", fase: "retirar" });
  await control.retirar({ ...ventana, orden: "2", fase: "retirar" });
  equal(await control.publicar(ventana), false);
  equal(await control.publicar({ ...ventana, orden: "2" }), false);
  equal(await control.publicar({ ...ventana, orden: "3" }), true);
  await control.retirar({ ...ventana, orden: "2", fase: "revertir" });
  deepStrictEqual(datos.mantenimiento, publicada);
  await control.retirar({ ...ventana, orden: "3", fase: "revertir" });
  deepStrictEqual(datos, {
    restringido: true,
    otroCampo: "se conserva",
    mantenimientoOrden: "3",
  });
  datos = { restringido: false };
  equal(await control.publicar(ventana), true);
  equal(datos.restringido, false);
  await control.retirar({ ...ventana, orden: "2", fase: "retirar" });
  deepStrictEqual(datos, { restringido: false, mantenimientoOrden: "2" });

  datos = {};
  await rejects(control.publicar(ventana), { status: 409 });
  datos = { restringido: "false" };
  await rejects(
    control.retirar({ ...ventana, orden: "2", fase: "retirar" }),
    { status: 409 },
  );
});

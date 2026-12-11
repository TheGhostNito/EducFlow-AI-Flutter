import { FieldValue, Timestamp } from "npm:firebase-admin@13.5.0/firestore";
import type { DocumentReference } from "npm:firebase-admin@13.5.0/firestore";
import { IdentidadError } from "./workflow.ts";

type Paso = "preparar" | "reanudar" | "confirmar" | "revertir" | "retirada";
export type OperacionMantenimiento = { fase: "completada" } | {
  id: string;
  fase: "preparada" | "retirar" | "revertir" | "rechazada";
  orden: string;
  inicio: string;
  fin: string;
};
type Intervalo = Exclude<OperacionMantenimiento, { fase: "completada" }>;
type Coordinacion = (
  paso: Paso,
  id: string | null,
) => Promise<OperacionMantenimiento>;

export async function coordinarMantenimiento(
  id: string | null,
  sql: Coordinacion,
  publicar: (operacion: Intervalo) => Promise<boolean>,
  retirar: (operacion: Intervalo) => Promise<void>,
): Promise<void> {
  let operacion = await sql(id === null ? "reanudar" : "preparar", id);
  if (operacion.fase === "preparada") {
    const publicada = await publicar(operacion);
    operacion = await sql(publicada ? "confirmar" : "revertir", operacion.id);
  }
  if (operacion.fase === "retirar" || operacion.fase === "revertir") {
    await retirar(operacion);
    operacion = await sql("retirada", operacion.id);
  }
  if (operacion.fase !== "completada") {
    throw new IdentidadError(
      operacion.fase === "rechazada"
        ? "mantenimiento_rechazado"
        : "operacion_no_confirmada",
      operacion.fase === "rechazada" ? 409 : 503,
    );
  }
}

function desdeMicrosegundos(valor: string): Timestamp {
  const micros = BigInt(valor);
  const parte = ((micros % 1_000_000n) + 1_000_000n) % 1_000_000n;
  return new Timestamp(
    Number((micros - parte) / 1_000_000n),
    Number(parte) * 1000,
  );
}

export function controlMantenimiento(documento: DocumentReference) {
  function leerControl(datos: FirebaseFirestore.DocumentData | undefined) {
    if (typeof datos?.restringido !== "boolean") {
      throw new IdentidadError("condiciones_no_cumplidas", 409);
    }
    return {
      orden: BigInt(datos.mantenimientoOrden ?? "0"),
      ventana: datos.mantenimiento,
    };
  }

  function coincide(
    ventana: FirebaseFirestore.DocumentData | undefined,
    operacion: Intervalo,
  ) {
    return ventana?.inicio instanceof Timestamp &&
      ventana.fin instanceof Timestamp &&
      ventana.inicio.isEqual(desdeMicrosegundos(operacion.inicio)) &&
      ventana.fin.isEqual(desdeMicrosegundos(operacion.fin));
  }

  return {
    async publicar(operacion: Intervalo): Promise<boolean> {
      const fin = desdeMicrosegundos(operacion.fin);
      const ordenNuevo = BigInt(operacion.orden);
      const confirmable = await documento.firestore.runTransaction(
        async (tx) => {
          const { orden, ventana } = leerControl(
            (await tx.get(documento)).data(),
          );
          if (orden === ordenNuevo) return coincide(ventana, operacion);
          if (
            orden > ordenNuevo || fin.toMillis() <= Date.now() ||
            (ventana != null && (!(ventana.fin instanceof Timestamp) ||
              ventana.fin.toMillis() > Date.now()))
          ) return false;
          tx.update(documento, {
            mantenimientoOrden: operacion.orden,
            mantenimiento: {
              inicio: desdeMicrosegundos(operacion.inicio),
              fin,
            },
          });
          return true;
        },
      );
      if (!confirmable) return false;
      const { orden, ventana } = leerControl(
        (await documento.get()).data(),
      );
      return orden === ordenNuevo && coincide(ventana, operacion);
    },

    async retirar(operacion: Intervalo): Promise<void> {
      const ordenNuevo = BigInt(operacion.orden);
      await documento.firestore.runTransaction(async (tx) => {
        const { orden, ventana } = leerControl(
          (await tx.get(documento)).data(),
        );
        if (orden > ordenNuevo) return;
        const propia = coincide(ventana, operacion) &&
          (operacion.fase === "retirar" || orden === ordenNuevo);
        if (operacion.fase === "retirar" && ventana != null && !propia) {
          throw new IdentidadError("operacion_no_confirmada", 503);
        }
        tx.update(documento, {
          mantenimientoOrden: operacion.orden,
          ...(propia ? { mantenimiento: FieldValue.delete() } : {}),
        });
      });
    },
  };
}

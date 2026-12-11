import {
  type CuentaFirebase,
  ejecutarTrabajo,
  type FirebaseIdentidad,
  IdentidadError,
  type MarcaReactivada,
  type Trabajo,
} from "./workflow.ts";

class FirebasePrueba implements FirebaseIdentidad {
  llamadas: string[] = [];
  cuenta: CuentaFirebase | null = {
    email: "estudiante@example.invalid",
    disabled: false,
  };
  marca: MarcaReactivada | { estado: "restringido"; version: number } | null =
    null;
  sinDatos = true;
  interrumpirTras?: string;
  falloEnvio?: Error;

  evento(paso: string) {
    this.llamadas.push(paso);
    if (paso === this.interrumpirTras) {
      this.interrumpirTras = undefined;
      throw new Error("interrupción simulada");
    }
  }

  async buscar() {
    return this.cuenta && { ...this.cuenta };
  }
  async crearDeshabilitada(_uid: string, email: string) {
    this.cuenta = { email, disabled: true };
    this.evento("crear");
  }
  async ajustarRol() {
    if (this.cuenta) this.cuenta.customClaims = { role: "authenticated" };
    this.evento("rol");
  }
  async habilitar(_uid: string, activo: boolean) {
    if (this.cuenta) this.cuenta.disabled = !activo;
    this.evento(activo ? "habilitar" : "deshabilitar");
  }
  async revocar() {
    this.evento("revocar");
  }
  async restringirFirestore(_uid: string, version = 0) {
    this.marca = { estado: "restringido", version };
    this.evento("restringir");
  }
  async firestoreRestringido(_uid: string, version: number) {
    this.evento("cotejar_bloqueo");
    return this.marca?.estado === "restringido" &&
      this.marca.version === version;
  }
  async restaurarFirestore(_uid: string, marca: MarcaReactivada) {
    this.marca = marca;
    this.evento("restaurar");
  }
  async firestoreReactivado(_uid: string, marca: MarcaReactivada) {
    this.evento("cotejar_marca");
    return JSON.stringify(this.marca) === JSON.stringify(marca);
  }
  async publicarReactivacion(_uid: string, epoch: string) {
    if (this.cuenta?.customClaims?.educflow_access_epoch !== epoch) {
      this.cuenta!.customClaims = {
        ...this.cuenta?.customClaims,
        educflow_access_epoch: epoch,
      };
      this.evento("publicar");
    }
  }
  async firestoreSinDatos() {
    this.evento("cotejar");
    return this.sinDatos;
  }
  async eliminar() {
    this.cuenta = null;
    this.evento("eliminar");
  }
  async solicitarRecuperacion() {
    this.evento("correo");
    if (this.falloEnvio) throw this.falloEnvio;
  }
}

function igual(actual: unknown, esperado: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(esperado)) {
    throw new Error(
      `Se esperaba ${JSON.stringify(esperado)}: ${JSON.stringify(actual)}`,
    );
  }
}

async function falla(operacion: () => Promise<void>, codigo: string) {
  try {
    await operacion();
  } catch (error) {
    igual(
      error instanceof IdentidadError ? error.codigo : (error as Error).message,
      codigo,
    );
    return;
  }
  throw new Error("La operación debía detenerse");
}

function proceso(
  accion: Trabajo["accion"],
  firebase: FirebasePrueba,
  fase = "preparada",
) {
  const trabajo: Trabajo = {
    id: "fb0e9eba-670d-42af-b9d3-c46dd9ff2097",
    accion,
    fase,
    uid: "demo",
    correo: "estudiante@example.invalid",
    nombre: "Cuenta nueva",
    version: 1,
  };
  const fases: Record<string, string> = {
    vincular: "vinculada",
    confirmar_bloqueo: "firestore_confirmado",
    sellar_reactivacion: "reactivacion_sellada",
    confirmar_barreras: "barreras_listas",
    borrar_sql: "borrado_sql",
    envio: "envio_incierto",
    completar: "completada",
  };
  return {
    trabajo,
    ejecutar: () =>
      ejecutarTrabajo({ ...trabajo }, async (paso) => {
        trabajo.fase = fases[paso] ?? trabajo.fase;
        if (paso === "sellar_reactivacion") {
          trabajo.tokens_desde = 100;
          trabajo.version = 2;
        }
        firebase.evento(paso);
        return { ...trabajo };
      }, firebase),
  };
}

for (const corte of ["crear", "restringir", "rol", "vincular", "habilitar"]) {
  Deno.test(`alta reanuda tras ${corte}, usa un UID y solicita un correo`, async () => {
    const firebase = new FirebasePrueba();
    firebase.cuenta = null;
    const alta = proceso("alta", firebase);
    firebase.interrumpirTras = corte;
    await falla(alta.ejecutar, "interrupción simulada");
    await alta.ejecutar();
    igual(alta.trabajo.fase, "completada");
    igual(
      firebase.llamadas.filter((paso) => paso === "crear" || paso === "correo"),
      ["crear", "correo"],
    );
    igual(firebase.marca?.estado, "restringido");
  });
}

for (const corte of ["restringir", "cotejar_bloqueo", "confirmar_bloqueo"]) {
  Deno.test(`bloqueo mantiene SQL cerrado y reanuda tras ${corte}`, async () => {
    const firebase = new FirebasePrueba();
    const bloqueo = proceso("bloquear", firebase);
    firebase.interrumpirTras = corte;
    await falla(bloqueo.ejecutar, "interrupción simulada");
    igual(
      bloqueo.trabajo.fase,
      corte === "confirmar_bloqueo" ? "firestore_confirmado" : "preparada",
    );
    await bloqueo.ejecutar();
    igual(bloqueo.trabajo.fase, "completada");
    igual(firebase.cuenta?.disabled, false);
    igual(firebase.marca, { estado: "restringido", version: 1 });
    igual(
      firebase.llamadas.filter((paso) =>
        ["deshabilitar", "habilitar", "revocar"].includes(paso)
      ),
      [],
    );
  });
}

for (
  const corte of [
    "cotejar_bloqueo",
    "sellar_reactivacion",
    "restaurar",
    "confirmar_barreras",
    "cotejar_marca",
    "publicar",
  ]
) {
  Deno.test(`reactivación preserva barreras y corte tras ${corte}`, async () => {
    const firebase = new FirebasePrueba();
    firebase.marca = { estado: "restringido", version: 1 };
    const reactivacion = proceso("reactivar", firebase);
    firebase.interrumpirTras = corte;
    await falla(reactivacion.ejecutar, "interrupción simulada");
    if (firebase.cuenta?.customClaims?.educflow_access_epoch) {
      igual(reactivacion.trabajo.fase, "barreras_listas");
      igual(firebase.marca?.estado, "reactivado");
    }
    igual(firebase.cuenta?.disabled, false);
    await reactivacion.ejecutar();
    igual(reactivacion.trabajo.fase, "completada");
    igual(firebase.cuenta?.disabled, false);
    igual(firebase.marca, {
      estado: "reactivado",
      version: 2,
      tokensDesde: 100,
      epoch: reactivacion.trabajo.id,
    });
    igual(firebase.llamadas.filter((paso) => paso === "publicar"), [
      "publicar",
    ]);
    igual(
      firebase.llamadas.filter((paso) =>
        ["deshabilitar", "habilitar", "revocar"].includes(paso)
      ),
      [],
    );
  });
}

Deno.test("reactivación se detiene si la marca de Firestore difiere del sello SQL", async () => {
  const firebase = new FirebasePrueba();
  const reactivacion = proceso("reactivar", firebase, "barreras_listas");
  reactivacion.trabajo.tokens_desde = 100;
  await falla(reactivacion.ejecutar, "reactivacion_inconsistente");
  igual(firebase.cuenta?.disabled, false);
  igual(firebase.cuenta?.customClaims, undefined);
});

for (const corte of ["borrar_sql", "eliminar"]) {
  Deno.test(`eliminación reanuda tras ${corte} sin repetir su efecto confirmado`, async () => {
    const firebase = new FirebasePrueba();
    const purga = proceso("eliminar", firebase);
    firebase.interrumpirTras = corte;
    await falla(purga.ejecutar, "interrupción simulada");
    await purga.ejecutar();
    igual(
      firebase.llamadas.filter((paso) =>
        paso === "borrar_sql" || paso === "eliminar"
      ),
      ["borrar_sql", "eliminar"],
    );
    igual(firebase.cuenta, null);
    igual(firebase.marca?.estado, "restringido");
  });
}

Deno.test("respeta el punto de parada si quedan documentos o subcolecciones", async () => {
  const firebase = new FirebasePrueba();
  firebase.sinDatos = false;
  await falla(proceso("eliminar", firebase).ejecutar, "datos_pendientes");
  igual(firebase.llamadas, [
    "verificar",
    "restringir",
    "deshabilitar",
    "revocar",
    "cotejar",
  ]);
});

Deno.test("el envío de recuperación incierto se registra antes de llamar al proveedor", async () => {
  const firebase = new FirebasePrueba();
  firebase.falloEnvio = new Error("transporte interrumpido");
  const recuperacion = proceso("recuperar", firebase);
  await falla(recuperacion.ejecutar, "envio_incierto");
  igual(recuperacion.trabajo.fase, "envio_incierto");
  igual(firebase.llamadas, ["envio", "correo"]);
});

Deno.test("un rechazo explícito del proveedor conserva su código y el límite de envío", async () => {
  const firebase = new FirebasePrueba();
  firebase.falloEnvio = new IdentidadError("proveedor_rechazo");
  const recuperacion = proceso("recuperar", firebase);
  await falla(recuperacion.ejecutar, "proveedor_rechazo");
  igual(recuperacion.trabajo.fase, "envio_incierto");
  igual(firebase.llamadas, ["envio", "correo"]);
});

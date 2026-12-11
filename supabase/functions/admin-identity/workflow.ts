export type Trabajo = {
  id: string;
  uid: string;
  accion: "alta" | "bloquear" | "reactivar" | "eliminar" | "recuperar";
  fase: string;
  correo?: string | null;
  nombre?: string | null;
  tokens_desde?: number | null;
  version?: number | null;
};

type Paso =
  | "verificar"
  | "vincular"
  | "confirmar_bloqueo"
  | "sellar_reactivacion"
  | "confirmar_barreras"
  | "borrar_sql"
  | "envio"
  | "completar";

export type CuentaFirebase = {
  email?: string;
  disabled: boolean;
  customClaims?: Record<string, unknown>;
};

export interface FirebaseIdentidad {
  buscar(uid: string): Promise<CuentaFirebase | null>;
  crearDeshabilitada(
    uid: string,
    correo: string,
    nombre: string,
  ): Promise<void>;
  ajustarRol(uid: string, otrasClaims: Record<string, unknown>): Promise<void>;
  habilitar(uid: string, habilitada: boolean): Promise<void>;
  revocar(uid: string): Promise<void>;
  restringirFirestore(uid: string, version?: number): Promise<void>;
  firestoreRestringido(uid: string, version: number): Promise<boolean>;
  restaurarFirestore(uid: string, marca: MarcaReactivada): Promise<void>;
  firestoreReactivado(uid: string, marca: MarcaReactivada): Promise<boolean>;
  publicarReactivacion(uid: string, epoch: string): Promise<void>;
  firestoreSinDatos(uid: string): Promise<boolean>;
  eliminar(uid: string): Promise<void>;
  solicitarRecuperacion(correo: string): Promise<void>;
}

export type MarcaReactivada = {
  estado: "reactivado";
  version: number;
  tokensDesde: number;
  epoch: string;
};

export class IdentidadError extends Error {
  constructor(readonly codigo: string, readonly status = 409) {
    super(codigo);
  }
}

export async function ejecutarTrabajo(
  trabajo: Trabajo,
  paso: (accion: Paso) => Promise<Trabajo>,
  firebase: FirebaseIdentidad,
): Promise<void> {
  const uid = trabajo.uid;
  let cuenta = await firebase.buscar(uid);
  switch (trabajo.accion) {
    case "alta": {
      const correo = trabajo.correo;
      if (!correo || !trabajo.nombre) {
        throw new IdentidadError("alta_inconsistente");
      }
      if (trabajo.fase === "preparada") {
        if (
          cuenta && (!cuenta.disabled || cuenta.email?.toLowerCase() !== correo)
        ) {
          throw new IdentidadError("identidad_en_conflicto");
        }
        await paso("verificar");
        if (!cuenta) {
          await firebase.crearDeshabilitada(uid, correo, trabajo.nombre);
          cuenta = await firebase.buscar(uid);
        }
        if (
          !cuenta || cuenta.email?.toLowerCase() !== correo || !cuenta.disabled
        ) {
          throw new IdentidadError("identidad_en_conflicto");
        }
        await firebase.restringirFirestore(uid);
        if (cuenta.customClaims?.role !== "authenticated") {
          await firebase.ajustarRol(uid, cuenta.customClaims ?? {});
        }
        await paso("vincular");
      } else if (
        trabajo.fase !== "vinculada" || cuenta?.email?.toLowerCase() !== correo
      ) {
        throw new IdentidadError("alta_inconsistente");
      }
      await paso("verificar");
      if (cuenta?.disabled) await firebase.habilitar(uid, true);
      await enviarRecuperacion(correo, paso, firebase);
      break;
    }
    case "bloquear": {
      if (!cuenta) throw new IdentidadError("identidad_no_encontrada");
      await paso("verificar");
      const version = exigirVersion(trabajo);
      await firebase.restringirFirestore(uid, version);
      const [restringido, verificada] = await Promise.all([
        firebase.firestoreRestringido(uid, version),
        firebase.buscar(uid),
      ]);
      if (!restringido || !verificada || verificada.disabled) {
        throw new IdentidadError("bloqueo_inconsistente");
      }
      if (trabajo.fase === "preparada") await paso("confirmar_bloqueo");
      break;
    }
    case "reactivar": {
      if (!cuenta) throw new IdentidadError("identidad_no_encontrada");
      if (cuenta.disabled) throw new IdentidadError("auth_deshabilitada");
      await paso("verificar");
      if (trabajo.fase === "preparada") {
        if (!await firebase.firestoreRestringido(uid, exigirVersion(trabajo))) {
          throw new IdentidadError("bloqueo_inconsistente");
        }
        trabajo = await paso("sellar_reactivacion");
      }
      if (!Number.isSafeInteger(trabajo.tokens_desde)) {
        throw new IdentidadError("reactivacion_inconsistente");
      }
      const marca: MarcaReactivada = {
        estado: "reactivado",
        version: exigirVersion(trabajo),
        tokensDesde: trabajo.tokens_desde!,
        epoch: trabajo.id,
      };
      if (trabajo.fase === "reactivacion_sellada") {
        await firebase.restaurarFirestore(uid, marca);
        if (!await firebase.firestoreReactivado(uid, marca)) {
          throw new IdentidadError("reactivacion_inconsistente");
        }
        trabajo = await paso("confirmar_barreras");
      }
      if (
        trabajo.fase !== "barreras_listas" ||
        !await firebase.firestoreReactivado(uid, marca)
      ) {
        throw new IdentidadError("reactivacion_inconsistente");
      }
      // Ambas barreras requieren la misma claim. Una sesión anterior sigue
      // denegada aunque renueve su JWT y reciba la claim nueva.
      await paso("verificar");
      await firebase.publicarReactivacion(uid, marca.epoch);
      cuenta = await firebase.buscar(uid);
      if (
        !cuenta || cuenta.disabled ||
        cuenta.customClaims?.educflow_access_epoch !== marca.epoch
      ) {
        throw new IdentidadError("reactivacion_inconsistente");
      }
      break;
    }
    case "eliminar": {
      await paso("verificar");
      await firebase.restringirFirestore(uid, exigirVersion(trabajo));
      if (cuenta) {
        if (!cuenta.disabled) await firebase.habilitar(uid, false);
        await firebase.revocar(uid);
      }
      if (!await firebase.firestoreSinDatos(uid)) {
        throw new IdentidadError("datos_pendientes");
      }
      if (trabajo.fase === "preparada") trabajo = await paso("borrar_sql");
      if (trabajo.fase !== "borrado_sql") {
        throw new IdentidadError("eliminacion_inconsistente");
      }
      await paso("verificar");
      if (cuenta) await firebase.eliminar(uid);
      break;
    }
    case "recuperar": {
      if (!cuenta?.email || cuenta.disabled) {
        throw new IdentidadError("recuperacion_no_disponible");
      }
      await enviarRecuperacion(cuenta.email, paso, firebase);
      break;
    }
    default:
      throw new IdentidadError("operacion_desconocida", 400);
  }

  await paso("completar");
}

function exigirVersion(trabajo: Trabajo): number {
  if (!Number.isSafeInteger(trabajo.version) || trabajo.version! < 1) {
    throw new IdentidadError("version_de_acceso_invalida");
  }
  return trabajo.version!;
}

async function enviarRecuperacion(
  correo: string,
  paso: (accion: Paso) => Promise<Trabajo>,
  firebase: FirebaseIdentidad,
) {
  await paso("envio");
  try {
    await firebase.solicitarRecuperacion(correo);
  } catch (error) {
    if (
      error instanceof IdentidadError && error.codigo === "proveedor_rechazo"
    ) {
      throw error;
    }
    throw new IdentidadError("envio_incierto", 503);
  }
}

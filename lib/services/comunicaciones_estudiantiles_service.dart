import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/notificacion_app.dart';
import 'repositorio_panel_administrativo.dart';

class ComunicacionesEstudiantiles {
  const ComunicacionesEstudiantiles(this._rpc);

  final ConsultarRpcAyuda _rpc;
  static const prefijoAyuda = 'comunicacion-ayuda-';
  static bool esAvisoAyuda(NotificacionApp aviso) =>
      aviso.id.startsWith(prefijoAyuda);

  static int contarNoLeidas(
    Iterable<NotificacionApp> avisos,
    int actividadesAyuda,
  ) =>
      actividadesAyuda +
      avisos.where((aviso) => !aviso.leida && !esAvisoAyuda(aviso)).length;

  Future<List<DatosRpc>> _vigentes() async =>
      filasRpc(await _rpc('app_consultar_comunicaciones', const {}));

  Future<List<NotificacionApp>> consultar({
    DateTime? ahora,
    bool espanol = true,
  }) async =>
      (await consultarConConteoAyuda(ahora: ahora, espanol: espanol)).avisos;

  Future<({List<NotificacionApp> avisos, int actividadesAyuda})>
  consultarConConteoAyuda({DateTime? ahora, bool espanol = true}) async {
    final fecha = ahora ?? DateTime.now();
    final ayuda = consultarAyuda();
    final resultados = await Future.wait([
      _consultar(ahora: fecha),
      ayuda.then((datos) => _avisosAyuda(datos, fecha, espanol)),
    ]);
    return (
      avisos: [...resultados[1], ...resultados[0]],
      actividadesAyuda: (await ayuda)['total'] as int? ?? 0,
    );
  }

  Future<DatosRpc> consultarAyuda() async {
    try {
      return objetoRpc(await _rpc('ayuda_avisos_estudiante', const {}));
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      // Compatibilidad con el backend anterior a la migración de lecturas.
      return const {'total': 0, 'avisos': []};
    }
  }

  List<NotificacionApp> _avisosAyuda(
    DatosRpc resultado,
    DateTime ahora,
    bool espanol,
  ) {
    return [
      for (final fila in filasRpc(resultado['avisos']))
        if (DateTime.tryParse('${fila['fecha']}')?.toLocal() case final fecha?)
          NotificacionApp(
            id: '$prefijoAyuda${fila['reporte_id']}',
            referenciaId: fila['reporte_id'] as String,
            tipo: TipoNotificacionApp.sistema,
            grupo: fecha.isBefore(ahora.subtract(const Duration(days: 7)))
                ? GrupoNotificacionApp.anterior
                : GrupoNotificacionApp.reciente,
            titulo: _tituloAviso(fila['tipo'], espanol),
            mensaje: espanol
                ? 'Reporte #${fila['numero'].toString().padLeft(6, '0')} · ${fila['titulo']}'
                : 'Report #${fila['numero'].toString().padLeft(6, '0')} · ${fila['titulo']}',
            fechaEvento: fecha,
          ),
    ];
  }

  String _tituloAviso(Object? tipo, bool espanol) => switch (tipo) {
    'solicitud_respuesta' =>
      espanol ? 'Soporte solicitó una respuesta' : 'Support requested a reply',
    'resolucion' =>
      espanol
          ? 'Soporte propuso una solución'
          : 'Support proposed a resolution',
    'cierre' => espanol ? 'Reporte cerrado' : 'Report closed',
    'reapertura' => espanol ? 'Reapertura aprobada' : 'Reopening approved',
    'reapertura_rechazada' =>
      espanol ? 'Reapertura rechazada' : 'Reopening declined',
    _ => espanol ? 'Nueva respuesta de Soporte' : 'New reply from Support',
  };

  Future<List<NotificacionApp>> comunicados() =>
      _consultar(soloComunicados: true);

  Future<List<NotificacionApp>> _consultar({
    DateTime? ahora,
    bool soloComunicados = false,
  }) async {
    final desde = (ahora ?? DateTime.now()).subtract(const Duration(days: 7));
    return (await _vigentes())
        .where((fila) => !soloComunicados || fila['tipo'] == 'mensaje')
        .map((fila) {
          final fecha = DateTime.parse(fila['creado_en'] as String).toLocal();
          return NotificacionApp(
            id: 'comunicacion-${fila['id'] as String}',
            tipo: TipoNotificacionApp.sistema,
            grupo: fecha.isBefore(desde)
                ? GrupoNotificacionApp.anterior
                : GrupoNotificacionApp.reciente,
            titulo: fila['titulo'] as String,
            mensaje: fila['cuerpo'] as String,
            fechaEvento: fecha,
          );
        })
        .toList(growable: false);
  }
}

import 'package:shared_preferences/shared_preferences.dart';

import '../../services/repositorio_panel_administrativo.dart';

final _preferencias = SharedPreferencesAsync();

String _clave(String reporte) => 'soporte.estudiante.leido.$reporte';

Future<bool> hayMensajeNuevo(ReporteAyuda reporte) async {
  if (reporte.mensajesSinLeer case final cantidad?) return cantidad > 0;
  final ultimo = reporte.ultimoMensajeSoporte;
  if (ultimo == null) return false;
  final lectura = DateTime.tryParse(
    await _preferencias.getString(_clave(reporte.id)) ?? '',
  );
  return lectura == null || ultimo.isAfter(lectura);
}

Future<void> registrarLecturaChat(
  String reporte,
  List<MensajeAyuda> mensajes,
) async {
  DateTime? ultimo;
  for (final mensaje in mensajes) {
    final fecha = mensaje.fecha;
    if (!mensaje.propio &&
        !mensaje.automatico &&
        fecha != null &&
        (ultimo == null || fecha.isAfter(ultimo))) {
      ultimo = fecha;
    }
  }
  if (ultimo == null) return;
  final clave = _clave(reporte);
  final lectura = DateTime.tryParse(await _preferencias.getString(clave) ?? '');
  if (lectura == null || ultimo.isAfter(lectura)) {
    await _preferencias.setString(clave, ultimo.toUtc().toIso8601String());
  }
}

import 'ai_academic_query_scope.dart';

/// Ventana de estudio en fechas civiles. La fecha declarada del examen
/// identifica el objetivo y puede ser distinta del último día de estudio.
class AiStudyPlanDates {
  const AiStudyPlanDates({
    this.inicio,
    this.fin,
    this.fechaExamen,
    this.terminaEnExamen = false,
    this.excluyeUltimoDia = false,
  });

  final DateTime? inicio;
  final DateTime? fin;
  final DateTime? fechaExamen;
  final bool terminaEnExamen;
  final bool excluyeUltimoDia;

  static final _declaracionExamen = RegExp(
    r'^(?:(?:mi|el)\s+examen\s+(?:es|sera|esta programado para)|tengo\s+(?:el\s+)?examen|my\s+exam\s+is)\s+(.+)',
  );
  static final _relativoAlExamen = RegExp(
    r'\b(?:(?:un |el )?dia anterior (?:al|del?)|(?:el )?dia antes (?:del?|al)|antes del?|v[ií]spera del?|(the )?day before|before)\s+(?:mi |the |el )?(?:examen|exam)\b',
  );
  static final _hastaExamen = RegExp(r'^(?:el |mi |the )?(?:examen|exam)\b');
  static final _rango = RegExp(
    r'\b(?:desde|from)\s+(.+?)\s+(?:hasta|to|through|al)\s+(.+)|'
    r'\b(?:entre|between)\s+(.+?)\s+(?:y|and)\s+(.+)|'
    r'\bdel\s+(\d.+?)\s+al\s+(.+)',
  );
  static final _meses = {
    'enero': 1,
    'febrero': 2,
    'marzo': 3,
    'abril': 4,
    'mayo': 5,
    'junio': 6,
    'julio': 7,
    'agosto': 8,
    'septiembre': 9,
    'setiembre': 9,
    'octubre': 10,
    'noviembre': 11,
    'diciembre': 12,
  };
  static final _fechaEscrita = RegExp(
    '\\b(\\d{1,2}) de (${_meses.keys.join('|')})(?: (?:de |del )?(\\d{4}))?\\b',
  );

  static bool declaraExamen(String texto) =>
      _declaracionExamen.hasMatch(_limpiar(texto));

  static AiStudyPlanDates interpretar(
    String consulta,
    DateTime referencia, {
    List<String> aclaraciones = const [],
  }) {
    final texto = _limpiar(consulta);
    final rango = _rango.firstMatch(texto);
    final desde =
        rango?[1] ??
        rango?[3] ??
        rango?[5] ??
        RegExp(r'\b(?:desde|from)\s+(.+)').firstMatch(texto)?[1];
    final hasta =
        rango?[2] ??
        rango?[4] ??
        rango?[6] ??
        RegExp(r'\b(?:hasta|until|through)\s+(.+)').firstMatch(texto)?[1];
    final examRef = _relativoAlExamen.firstMatch(hasta ?? texto);
    final terminaEnExamen =
        examRef != null || (hasta != null && _hastaExamen.hasMatch(hasta));
    final excluyeDia =
        examRef != null ||
        RegExp(r'\b(?:antes de|antes del|before)\b').hasMatch(hasta ?? texto);
    final soloInicio = desde != null && hasta == null && examRef == null;
    final aclaracionExamen = aclaraciones.reversed
        .map((turno) => _declaracionExamen.firstMatch(_limpiar(turno))?[1])
        .whereType<String>()
        .firstOrNull;
    final fechaAclarada = aclaraciones.reversed
        .where((turno) => !declaraExamen(turno))
        .map((turno) => _dia(_limpiar(turno), referencia))
        .whereType<DateTime>()
        .firstOrNull;
    final fechaExamen = aclaracionExamen != null
        ? _requerirDia(aclaracionExamen, referencia)
        : terminaEnExamen
        ? fechaAclarada ??
              _dia(
                (hasta ?? texto).substring(
                  examRef?.end ?? _hastaExamen.firstMatch(hasta!)!.end,
                ),
                referencia,
              )
        : null;
    final fin = terminaEnExamen || soloInicio
        ? null
        : hasta != null
        ? _requerirDia(hasta, referencia)
        : fechaAclarada ?? _dia(texto, referencia);
    final inicio = desde == null
        ? null
        : _requerirDia(desde, referencia, mismoMes: fin);
    return AiStudyPlanDates(
      inicio: inicio,
      fin: fin,
      fechaExamen: fechaExamen,
      terminaEnExamen: terminaEnExamen,
      excluyeUltimoDia: excluyeDia,
    );
  }

  static DateTime? _dia(
    String texto,
    DateTime referencia, {
    DateTime? mismoMes,
  }) {
    final hoy = _sumarDias(referencia, 0);
    final abreviada = RegExp(r'^(?:el |the )?(\d{1,2})$').firstMatch(texto);
    if (mismoMes != null && abreviada != null) {
      return _fechaValida(
        mismoMes.year,
        mismoMes.month,
        int.parse(abreviada[1]!),
      );
    }
    final escrita = _fechaEscrita.firstMatch(texto);
    var alcance = texto;
    if (escrita != null && escrita[3] == null) {
      final mes = _meses[escrita[2]!]!;
      final dia = int.parse(escrita[1]!);
      final ano = mes < hoy.month || (mes == hoy.month && dia < hoy.day)
          ? hoy.year + 1
          : hoy.year;
      alcance = texto.replaceRange(
        escrita.start,
        escrita.end,
        '${escrita[0]} de $ano',
      );
    } else {
      alcance = alcance.replaceAllMapped(
        RegExp(r'\bdel (\d{4})\b'),
        (m) => 'de ${m[1]}',
      );
    }
    final pasadoManana = RegExp(r'\b(pasado manana|day after tomorrow)\b')
        .hasMatch(alcance);
    if (pasadoManana) return _sumarDias(hoy, 2);
    final scope = AiDateScope.parse(
      alcance.replaceAll(RegExp(r'\b(?:antes del?|before)\s+'), ''),
      referencia,
    );
    return switch (scope.kind) {
      AiDateScopeKind.exactDate => scope.date,
      AiDateScopeKind.today => hoy,
      AiDateScopeKind.tomorrow => _sumarDias(hoy, 1),
      AiDateScopeKind.weekday => _sumarDias(
        hoy,
        (scope.weekday! - hoy.weekday + 7) % 7,
      ),
      AiDateScopeKind.thisWeek => _sumarDias(
        hoy,
        DateTime.sunday - hoy.weekday,
      ),
      AiDateScopeKind.nextWeek => _sumarDias(
        hoy,
        DateTime.sunday - hoy.weekday + 7,
      ),
      AiDateScopeKind.unsupported => throw const FormatException(
        'Fecha de estudio inválida o ambigua.',
      ),
      _ => null,
    };
  }

  static DateTime _requerirDia(
    String texto,
    DateTime referencia, {
    DateTime? mismoMes,
  }) =>
      _dia(texto, referencia, mismoMes: mismoMes) ??
      (throw const FormatException('Falta un extremo del período de estudio.'));

  static DateTime _fechaValida(int ano, int mes, int dia) {
    final fecha = DateTime(ano, mes, dia);
    if (fecha.month != mes || fecha.day != dia) {
      throw const FormatException('Fecha de estudio inválida.');
    }
    return fecha;
  }

  static DateTime _sumarDias(DateTime fecha, int dias) =>
      DateTime(fecha.year, fecha.month, fecha.day + dias);

  static String _limpiar(String texto) => texto
      .toLowerCase()
      .replaceAllMapped(
        RegExp(r'[áéíóúüñ]'),
        (m) => 'aeiouun'['áéíóúüñ'.indexOf(m[0]!)],
      )
      .replaceAll(
        RegExp(r'\b(?:a las|at)\s+\d{1,2}(?::\d{2})?\b|\b\d{1,2}:\d{2}\b'),
        ' ',
      )
      .replaceAll(RegExp(r'[¿?¡!,.;:]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

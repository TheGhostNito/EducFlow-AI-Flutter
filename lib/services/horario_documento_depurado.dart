import 'dart:math' as math;

typedef _Referencia = ({
  int pagina,
  double x,
  double y,
  int tipo,
  String valor,
});

/// El texto OCR y la correspondencia con los índices permanecen en el cliente.
class HorarioDocumentoDepurado {
  HorarioDocumentoDepurado(Map<String, dynamic> vision) {
    final anchos = <int, double>{};
    final altos = <int, double>{};
    final referencias = <_Referencia>[];
    for (final bloque in _lista(vision['blocks']).whereType<Map>()) {
      final pagina = bloque['page'];
      if (pagina is! int || pagina < 1 || pagina > 5) continue;
      for (final palabra in _lista(bloque['words']).whereType<Map>()) {
        final texto = palabra['text'];
        final posicion = palabra['position'];
        if (texto is! String || posicion is! Map || texto.trim().isEmpty) {
          continue;
        }
        final x = posicion['xMin'];
        final y = posicion['centerY'];
        if (x is! num || y is! num || !x.isFinite || !y.isFinite) continue;
        anchos[pagina] = math.max(anchos[pagina] ?? 1, x.toDouble());
        altos[pagina] = math.max(altos[pagina] ?? 1, y.toDouble());
        for (final (indice, valor) in _separarRango(texto.trim()).indexed) {
          referencias.add((
            pagina: pagina,
            x: x.toDouble() + indice,
            y: y.toDouble(),
            tipo: _tipo(valor),
            valor: valor,
          ));
        }
      }
    }
    int y(_Referencia ref) => _cuantizar(ref.y, altos[ref.pagina]!);
    referencias.sort((a, b) {
      final pagina = a.pagina.compareTo(b.pagina);
      if (pagina != 0) return pagina;
      final fila = (y(a) ~/ 2).compareTo(y(b) ~/ 2);
      return fila == 0 ? a.x.compareTo(b.x) : fila;
    });
    _agruparTexto(referencias, anchos, altos);
    _referencias.removeWhere((ref) => ref.tipo == 14 || ref.tipo == 15);
    limitado = _referencias.length > 700;
    if (limitado) _referencias.removeRange(700, _referencias.length);
    final codigos = <String, int>{};
    filas = [
      for (final ref in _referencias)
        [
          ref.pagina,
          _cuantizar(ref.x, anchos[ref.pagina]!),
          y(ref),
          ref.tipo,
          if (ref.tipo == 1)
            codigos.putIfAbsent(
              _normalizar(ref.valor),
              () => codigos.length + 1,
            )
          else
            0,
        ],
    ];
  }

  final _referencias = <_Referencia>[];
  late final List<List<int>> filas;
  late final bool limitado;

  static const _dias = {
    'LU': 'lunes',
    'LUN': 'lunes',
    'LUNES': 'lunes',
    'MAR': 'martes',
    'MARTES': 'martes',
    'MA': 'martes',
    'MIE': 'miércoles',
    'MIERCOLES': 'miércoles',
    'MI': 'miércoles',
    'JUE': 'jueves',
    'JUEVES': 'jueves',
    'JU': 'jueves',
    'VIE': 'viernes',
    'VIERNES': 'viernes',
    'VI': 'viernes',
    'SAB': 'sábado',
    'SABADO': 'sábado',
    'SA': 'sábado',
    'DOM': 'domingo',
    'DOMINGO': 'domingo',
  };
  static const _etiquetas = {
    'ASIGNATURA': 7,
    'ASIGNATURAS': 7,
    'RAMO': 7,
    'CURSO': 7,
    'SECCION': 8,
    'SALA': 9,
    'AULA': 9,
    'FECHA': 10,
    'FECHAS': 10,
    'HORA': 11,
    'HORARIO': 11,
    'INICIO': 11,
    'TERMINO': 11,
    'SEMESTRE': 12,
    'PERIODO': 12,
    'PROFESOR': 13,
    'DOCENTE': 13,
    'CODIGO': 16,
    'SIGLA': 16,
    'DIA': 17,
    'ALUMNO': 15,
    'ESTUDIANTE': 15,
    'RUT': 15,
    'MATRICULA': 15,
    'TELEFONO': 15,
  };
  static final _hora = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$');
  static final _fecha = RegExp(r'^\d{1,4}[/.-]\d{1,2}(?:[/.-]\d{2,4})?$');
  static final _sigla = RegExp(r'^[A-Z]{2,8}\d{2,8}[A-Z0-9]*$');
  static final _siglaSeccion = RegExp(
    r'^([A-Z]{2,8}\d{2,8}[A-Z0-9]*)-([A-Z0-9]{1,8})?$',
  );
  static final _privado = RegExp(
    r'@|^https?://|^www\.|^\d{1,2}(?:\.\d{3}){2}-[\dK]$|^\d{7,8}-[\dK]$',
    caseSensitive: false,
  );

  static Iterable _lista(Object? valor) => valor is List ? valor : const [];

  static String _normalizar(String valor) => valor
      .toUpperCase()
      .replaceAll('Á', 'A')
      .replaceAll('É', 'E')
      .replaceAll('Í', 'I')
      .replaceAll('Ó', 'O')
      .replaceAll('Ú', 'U')
      .replaceAll(RegExp(r'[.:]+$'), '');

  static List<String> _separarRango(String texto) {
    final horas = RegExp(r'\d{1,2}:\d{2}').allMatches(texto).toList();
    if (horas.length == 2) return [for (final hora in horas) hora[0]!];
    final periodo = RegExp(r'^(20\d{2}|2100)[-/]([1-3])$').firstMatch(texto);
    if (periodo != null) return [periodo[1]!, periodo[2]!];
    final sigla = _siglaSeccion.firstMatch(texto);
    if (sigla != null) {
      return [sigla[1]!, ?sigla[2]];
    }
    return [texto];
  }

  static int _tipo(String valor) {
    final etiqueta = _normalizar(valor);
    if (_privado.hasMatch(valor)) return 14;
    if (_hora.hasMatch(valor)) return 2;
    if (_fecha.hasMatch(valor)) return 3;
    if (_dias.containsKey(etiqueta)) return 4;
    if (RegExp(r'^(?:20\d\d|2100)$').hasMatch(valor)) return 5;
    if (_etiquetas.containsKey(etiqueta)) return _etiquetas[etiqueta]!;
    if (_sigla.hasMatch(etiqueta)) return 1;
    if (RegExp(r'^\d{1,3}$').hasMatch(valor)) return 6;
    if (RegExp(r'^\d{7,}$').hasMatch(valor)) return 15;
    return 0;
  }

  static int _cuantizar(double valor, double max) =>
      (valor * 255 / max).round().clamp(0, 255);

  void _agruparTexto(
    List<_Referencia> referencias,
    Map<int, double> anchos,
    Map<int, double> altos,
  ) {
    _Referencia? anterior;
    var soloPrivado = false;
    for (final ref in referencias) {
      final ultima = anterior;
      final mismaFila =
          ultima != null &&
          ref.pagina == ultima.pagina &&
          (ref.y - ultima.y).abs() <= altos[ref.pagina]! / 135 &&
          ref.x >= ultima.x;
      if (!mismaFila) soloPrivado = false;
      if (ref.tipo == 15) soloPrivado = true;
      final actual = soloPrivado
          ? (pagina: ref.pagina, x: ref.x, y: ref.y, tipo: 15, valor: '')
          : ref;
      if (mismaFila &&
          actual.tipo == 0 &&
          _referencias.last.tipo == 0 &&
          ref.x - ultima.x <= anchos[ref.pagina]! * 0.065) {
        final grupo = _referencias.removeLast();
        _referencias.add((
          pagina: grupo.pagina,
          x: grupo.x,
          y: grupo.y,
          tipo: 0,
          valor: '${grupo.valor} ${actual.valor}',
        ));
      } else {
        _referencias.add(actual);
      }
      anterior = ref;
    }
  }

  _Referencia? _leer(Object? id, Set<int> tipos, {int? pagina}) {
    if (id is! int || id < 0 || id >= _referencias.length) return null;
    final ref = _referencias[id];
    return tipos.contains(ref.tipo) && (pagina == null || ref.pagina == pagina)
        ? ref
        : null;
  }

  String? _texto(Object? ids, Set<int> tipos, {int? pagina}) {
    if (ids is! List || ids.isEmpty || ids.length > 8) return null;
    final refs = [for (final id in ids) _leer(id, tipos, pagina: pagina)];
    final primera = refs.first;
    if (primera == null ||
        refs.any((ref) => ref?.pagina != primera.pagina) ||
        ids.toSet().length != ids.length) {
      return null;
    }
    return refs.whereType<_Referencia>().map((ref) => ref.valor).join(' ');
  }

  static String? _normalizarFecha(_Referencia? ref, int? anio) {
    if (ref == null) return null;
    final campos = ref.valor.split(RegExp(r'[/.-]'));
    final partes = campos.map(int.parse).toList();
    final iso = campos.first.length == 4 && campos.length == 3;
    final year = iso ? partes.first : (partes.length == 3 ? partes.last : anio);
    if (year == null) return null;
    final yearCompleto = year < 100 ? 2000 + year : year;
    final month = partes[1];
    final day = iso ? partes.last : partes.first;
    final fecha = DateTime(yearCompleto, month, day);
    if (month != fecha.month ||
        day != fecha.day ||
        fecha.year != yearCompleto) {
      return null;
    }
    return fecha.toIso8601String().substring(0, 10);
  }

  // Algunos documentos muestran las horas en la columna izquierda y la sigla
  // con sección dentro de cada celda. Se reconstruye solo lo visible en el OCR.
  ({int? anio, int? semestre, List<Map<String, Object?>> ramos})
  _leerCuadricula() {
    final periodos = <(int, int)>{};
    final ramos = <String, Map<String, Object?>>{};
    final bloquesPorRamo = <String, List<Map<String, Object?>>>{};
    for (final pagina in _referencias.map((ref) => ref.pagina).toSet()) {
      final refs = _referencias.where((ref) => ref.pagina == pagina).toList();
      final alto = refs.map((ref) => ref.y).reduce(math.max);
      final tolerancia = alto * 0.008;
      final dias = refs.where((ref) => ref.tipo == 4).toList();
      if (dias.length < 4) continue;
      final columnas =
          dias
              .map(
                (dia) => dias
                    .where((ref) => (ref.y - dia.y).abs() <= tolerancia)
                    .toList(),
              )
              .firstWhere((fila) => fila.length >= 4, orElse: () => [])
            ..sort((a, b) => a.x.compareTo(b.x));
      if (columnas.length < 4 ||
          columnas.map((ref) => _dias[_normalizar(ref.valor)]).toSet().length !=
              columnas.length) {
        continue;
      }
      final cabecera = columnas.first;
      for (final anio in refs.where(
        (ref) => ref.tipo == 5 && ref.y < cabecera.y,
      )) {
        final numeros = refs.where(
          (ref) =>
              ref.tipo == 6 &&
              const {'1', '2', '3'}.contains(ref.valor) &&
              (ref.y - anio.y).abs() <= tolerancia &&
              (ref.x - anio.x).abs() < (columnas.last.x - columnas.first.x) / 3,
        );
        if (numeros.length == 1) {
          periodos.add((
            int.parse(anio.valor),
            int.parse(numeros.single.valor),
          ));
        }
      }
      final margen = (columnas[1].x - columnas.first.x) / 5;
      final horas =
          refs
              .where(
                (ref) =>
                    ref.tipo == 2 &&
                    ref.x < columnas.first.x - margen &&
                    ref.y > cabecera.y,
              )
              .toList()
            ..sort((a, b) => a.y.compareTo(b.y));
      if (horas.length < 2 || horas.length.isOdd) continue;

      for (final codigo in refs.where(
        (ref) => ref.tipo == 1 && ref.y > cabecera.y,
      )) {
        final indice = columnas.lastIndexWhere(
          (dia) => codigo.x >= dia.x - margen,
        );
        if (indice < 0) continue;
        final dia = columnas[indice];
        final limite = indice + 1 < columnas.length
            ? columnas[indice + 1].x - margen
            : dia.x + (dia.x - columnas[indice - 1].x);
        if (codigo.x >= limite) continue;
        for (var i = 0; i < horas.length; i += 2) {
          final inicio = horas[i];
          final fin = horas[i + 1];
          if (codigo.y < inicio.y - tolerancia ||
              codigo.y > fin.y + tolerancia) {
            continue;
          }
          final desde = inicio.valor.padLeft(5, '0');
          final hasta = fin.valor.padLeft(5, '0');
          if (desde.compareTo(hasta) >= 0) continue;
          final nombre = refs
              .where(
                (ref) =>
                    ref.tipo == 0 &&
                    ref.x >= dia.x - margen &&
                    ref.x < limite &&
                    ref.y >= inicio.y - tolerancia &&
                    ref.y < codigo.y - tolerancia &&
                    RegExp(r'^[A-Za-zÁÉÍÓÚÑáéíóúñ]').hasMatch(ref.valor),
              )
              .map((ref) => ref.valor)
              .join(' ');
          final id = _normalizar(codigo.valor);
          final secciones = refs.where(
            (ref) =>
                ref.y == codigo.y &&
                ref.x == codigo.x + 1 &&
                RegExp(r'^[A-Z0-9]{1,8}$').hasMatch(ref.valor),
          );
          final bloques = bloquesPorRamo.putIfAbsent(id, () => []);
          final ramo = ramos.putIfAbsent(
            id,
            () => {
              'subjectKey': 'subject_${ramos.length + 1}',
              'code': id,
              'name': nombre.isEmpty ? null : nombre,
              'section': secciones.length == 1 ? secciones.single.valor : null,
              'evidence': [codigo.valor],
              'sourcePages': <int>[],
              'weeklyBlocks': bloques,
            },
          );
          if (ramo['name'] == null && nombre.isNotEmpty) ramo['name'] = nombre;
          final paginas = ramo['sourcePages'] as List<int>;
          if (!paginas.contains(pagina)) paginas.add(pagina);
          bloques.add({
            'subjectKey': ramo['subjectKey'],
            'day': _dias[_normalizar(dia.valor)],
            'startTime': desde,
            'endTime': hasta,
            'page': pagina,
            'evidence': [dia.valor, inicio.valor, fin.valor, codigo.valor],
          });
          break;
        }
      }
    }
    final periodo = periodos.length == 1 ? periodos.single : null;
    return (
      anio: periodo?.$1,
      semestre: periodo?.$2,
      ramos: ramos.values.toList(),
    );
  }

  Map<String, dynamic> restaurar(Object? respuesta) {
    final raiz = respuesta is Map ? respuesta : const {};
    final periodo = raiz['period'] is Map ? raiz['period'] as Map : const {};
    final anio = int.tryParse(_leer(periodo['year'], {5})?.valor ?? '');
    final semestre = int.tryParse(_leer(periodo['semester'], {6})?.valor ?? '');
    final asignaturas = <Map<String, Object?>>[];
    final codigosUsados = <String>{};
    var pendiente = limitado || raiz['subjects'] is! List;
    for (final ramo in _lista(raiz['subjects']).take(100).whereType<Map>()) {
      final key = 'subject_${asignaturas.length + 1}';
      final nombre = _texto(ramo['name'], {0});
      final codigo = _texto(ramo['code'], {1});
      if (nombre == null && codigo == null) {
        pendiente = true;
        continue;
      }
      if (codigo != null) codigosUsados.add(_normalizar(codigo));
      List<Map<String, Object?>> bloques(
        String campo, {
        required bool fechado,
      }) {
        final salida = <Map<String, Object?>>[];
        final campoDia = fechado ? 'date' : 'day';
        for (final bloque in _lista(ramo[campo]).take(100).whereType<Map>()) {
          final dia = _leer(bloque[campoDia], fechado ? {3} : {4});
          final inicio = _leer(bloque['startTime'], {2}, pagina: dia?.pagina);
          final fin = _leer(bloque['endTime'], {2}, pagina: dia?.pagina);
          final valorDia = fechado
              ? _normalizarFecha(dia, anio)
              : _dias[_normalizar(dia?.valor ?? '')];
          if (valorDia == null || inicio == null || fin == null) {
            pendiente = true;
          }
          salida.add({
            'subjectKey': key,
            campoDia: valorDia,
            'startTime': inicio?.valor.padLeft(5, '0'),
            'endTime': fin?.valor.padLeft(5, '0'),
            'room': _texto(bloque['room'], {0, 1, 6}, pagina: dia?.pagina),
            'page': dia?.pagina ?? inicio?.pagina,
            'evidence': [
              for (final ref in [dia, inicio, fin])
                if (ref != null) ref.valor,
            ],
          });
        }
        return salida;
      }

      final semanales = bloques('weeklyBlocks', fechado: false);
      final fechadas = bloques('datedSessions', fechado: true);
      asignaturas.add({
        'subjectKey': key,
        'name': nombre,
        'code': codigo,
        'section': _texto(ramo['section'], {0, 1, 6}),
        'evidence': [?nombre, ?codigo],
        'sourcePages': {
          for (final campo in [ramo['code'], ramo['name']])
            for (final id in _lista(campo))
              if (_leer(id, {0, 1}) case final ref?) ref.pagina,
          for (final bloque in [...semanales, ...fechadas])
            if (bloque['page'] case final int pagina) pagina,
        }.toList(),
        'weeklyBlocks': semanales,
        'datedSessions': fechadas,
      });
    }
    pendiente =
        pendiente ||
        _referencias.any(
          (ref) =>
              ref.tipo == 1 && !codigosUsados.contains(_normalizar(ref.valor)),
        );
    final tieneClases = asignaturas.any(
      (ramo) =>
          [
            ..._lista(ramo['weeklyBlocks']),
            ..._lista(ramo['datedSessions']),
          ].whereType<Map>().any(
            (clase) =>
                (clase['day'] != null || clase['date'] != null) &&
                clase['startTime'] != null &&
                clase['endTime'] != null,
          ),
    );
    final cuadricula = !tieneClases || anio == null || semestre == null
        ? _leerCuadricula()
        : null;
    final usarCuadricula =
        !tieneClases && (cuadricula?.ramos.isNotEmpty ?? false);
    return {
      'period': {
        'year': anio ?? cuadricula?.anio,
        'semester': semestre ?? cuadricula?.semestre,
      },
      'subjects': usarCuadricula ? cuadricula!.ramos : asignaturas,
      'pendingReview': [
        if (pendiente || asignaturas.isEmpty || usarCuadricula)
          'document_layout_requires_review',
      ],
    };
  }
}

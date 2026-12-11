import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

import '../models/malla_curricular.dart';
import '../models/malla_multimodal_review.dart';

typedef _Ramo = ({int indice, double x, double y});
typedef _Relacion = ({int origen, int destino, int tipo});

/// Reconstruye referencias a ramos sin conservar píxeles ni texto para Gemini.
class MallaDocumentoDepurado {
  MallaDocumentoDepurado._(this.malla, this._relaciones, this._tipoPeriodo);

  static Future<MallaDocumentoDepurado> preparar({
    required Uint8List bytes,
    required String mime,
    required MallaCurricular malla,
    required Map<String, dynamic> vision,
  }) async {
    final relaciones = <_Relacion>{};
    final bloques = _lista(vision['blocks']).whereType<Map>().toList();
    final codigos = <String, List<int>>{};
    final cursos = _lista(vision['courses'])
        .whereType<Map>()
        .where(
          (curso) =>
              curso['name'] is String &&
              (curso['name'] as String).trim().isNotEmpty,
        )
        .toList();
    final limite = math.min(malla.ramos.length, 250);
    for (var i = 0; i < limite; i++) {
      final codigo = malla.ramos[i].codigo?.trim().toUpperCase();
      if (codigo != null) codigos.putIfAbsent(codigo, () => []).add(i);
    }
    final etiqueta = RegExp(
      r'prerrequisitos?\s*[:\-]?\s*',
      caseSensitive: false,
    );
    final sigla = RegExp(r'\b[A-Z]{2,8}\d{2,8}[A-Z0-9]*\b');
    for (final bloque in bloques) {
      final texto = bloque['text'];
      if (texto is! String) continue;
      for (final linea in texto.split('\n')) {
        final marca = etiqueta.firstMatch(linea);
        if (marca == null) continue;
        final antes = sigla
            .allMatches(linea.substring(0, marca.start).toUpperCase())
            .toList();
        final despues = sigla.allMatches(
          linea.substring(marca.end).toUpperCase(),
        );
        final destino = antes.length == 1 ? codigos[antes.single[0]] : null;
        if (destino?.length != 1) continue;
        for (final codigo in despues) {
          final origen = codigos[codigo[0]];
          if (origen?.length == 1 && origen!.single != destino!.single) {
            relaciones.add((
              origen: origen.single,
              destino: destino.single,
              tipo: 1,
            ));
          }
        }
      }
    }
    try {
      if (mime == 'application/pdf') {
        await pdfrxFlutterInitialize();
        final documento = await PdfDocument.openData(bytes);
        try {
          for (final pagina in documento.pages.take(5)) {
            final escala = 1280 / math.max(pagina.width, pagina.height);
            final ancho = (pagina.width * escala).round();
            final alto = (pagina.height * escala).round();
            final imagen = await pagina.render(
              width: ancho,
              height: alto,
              fullWidth: ancho.toDouble(),
              fullHeight: alto.toDouble(),
              backgroundColor: 0xffffffff,
            );
            if (imagen == null) continue;
            try {
              _detectar(
                imagen.pixels,
                imagen.width,
                imagen.height,
                pagina.pageNumber,
                pagina.width,
                pagina.height,
                bloques,
                cursos,
                malla,
                vision,
                relaciones,
              );
            } finally {
              imagen.dispose();
            }
          }
        } finally {
          await documento.dispose();
        }
      } else {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        try {
          final descriptor = await ui.ImageDescriptor.encoded(buffer);
          try {
            final escala = math.min(
              1.0,
              1280 / math.max(descriptor.width, descriptor.height),
            );
            final codec = await descriptor.instantiateCodec(
              targetWidth: math.max(1, (descriptor.width * escala).round()),
              targetHeight: math.max(1, (descriptor.height * escala).round()),
            );
            try {
              final imagen = (await codec.getNextFrame()).image;
              try {
                final pixeles = await imagen.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                );
                if (pixeles != null) {
                  _detectar(
                    pixeles.buffer.asUint8List(
                      pixeles.offsetInBytes,
                      pixeles.lengthInBytes,
                    ),
                    imagen.width,
                    imagen.height,
                    1,
                    descriptor.width.toDouble(),
                    descriptor.height.toDouble(),
                    bloques,
                    cursos,
                    malla,
                    vision,
                    relaciones,
                  );
                }
              } finally {
                imagen.dispose();
              }
            } finally {
              codec.dispose();
            }
          } finally {
            descriptor.dispose();
          }
        } finally {
          buffer.dispose();
        }
      }
    } catch (_) {
      // Una página que no se pueda representar se revisa en el original.
    }
    final vistos = <(int, int)>{};
    final texto = vision['text'];
    final tipos = texto is String
        ? RegExp(
            r'\b(semestre|trimestre)s?\b',
            caseSensitive: false,
          ).allMatches(texto).map((match) => match[1]!.toLowerCase()).toSet()
        : const <String>{};
    final periodo = tipos.length == 1 ? tipos.single : null;
    return MallaDocumentoDepurado._(malla, [
      for (final relacion in relaciones)
        if (vistos.add((relacion.origen, relacion.destino))) relacion,
    ], periodo);
  }

  final MallaCurricular malla;
  final List<_Relacion> _relaciones;
  final String? _tipoPeriodo;
  static const pendienteRelaciones = 'document_prerequisites_require_review';

  List<List<int>> get filas => [
    for (final relacion in _relaciones.take(250))
      [relacion.origen, relacion.destino, relacion.tipo],
  ];

  MallaMultimodalReview restaurar(
    Object? respuesta, {
    required String hash,
    required String modelo,
    required String version,
  }) {
    final apoyadas = respuesta is Map
        ? _lista(respuesta['supported']).whereType<int>().toSet()
        : const <int>{};
    final orden = [
      for (final entrada in _relaciones.indexed)
        if (apoyadas.contains(entrada.$1)) entrada.$2,
      for (final entrada in _relaciones.indexed)
        if (!apoyadas.contains(entrada.$1)) entrada.$2,
    ];
    return MallaMultimodalReview(
      model: modelo,
      processorVersion: version,
      documentHash: hash,
      periodType: switch (_tipoPeriodo) {
        'semestre' => 'semester',
        'trimestre' => 'trimester',
        _ => 'unknown',
      },
      periodCount: (malla.semestres.lastOrNull ?? 1).clamp(1, 30),
      periodEvidence: [?_tipoPeriodo],
      courseReviews: const [],
      certifications: const [],
      prerequisites: [
        for (final relacion in orden)
          MallaPrerequisiteReview(
            courseId: malla.ramos[relacion.destino].id,
            requiresCourseId: malla.ramos[relacion.origen].id,
            evidence: [
              if (relacion.tipo == 1)
                'Prerrequisito explícito en el texto del documento'
              else
                'Trazo entre los ramos del documento original',
            ],
            certainty: relacion.tipo == 1 ? 'confirmed' : 'uncertain',
            pendingReasons: [
              if (relacion.tipo != 1) 'relation_direction_uncertain',
            ],
          ),
      ],
      pendingReview: const [pendienteRelaciones],
    );
  }

  static Iterable _lista(Object? valor) => valor is List ? valor : const [];

  static void _detectar(
    Uint8List pixeles,
    int ancho,
    int alto,
    int pagina,
    double anchoOriginal,
    double altoOriginal,
    List<Map> bloques,
    List<Map> cursos,
    MallaCurricular malla,
    Map<String, dynamic> vision,
    Set<_Relacion> relaciones,
  ) {
    final bloquesPagina = bloques.where((bloque) => bloque['page'] == pagina);
    final dimensiones = vision['pageSizes'];
    final tamano = dimensiones is Map ? dimensiones[pagina.toString()] : null;
    final escalaX =
        ancho /
        ((tamano is Map ? tamano['width'] as num? : null) ?? anchoOriginal);
    final escalaY =
        alto /
        ((tamano is Map ? tamano['height'] as num? : null) ?? altoOriginal);
    (double, double) escala(Map bloque) {
      final caja = bloque['boundingBox'];
      return bloque['normalizedCoordinates'] == true ||
              caja is Map &&
                  _lista(caja['vertices']).isEmpty &&
                  _lista(caja['normalizedVertices']).isNotEmpty
          ? (ancho / 1000, alto / 1000)
          : (escalaX, escalaY);
    }

    final anclas = <_Ramo>[];
    for (final (i, curso)
        in cursos.take(math.min(250, malla.ramos.length)).indexed) {
      final posicion = curso['position'];
      if (posicion is! Map ||
          posicion['centerX'] is! num ||
          posicion['centerY'] is! num) {
        continue;
      }
      final x = (posicion['centerX'] as num).toDouble();
      final y = (posicion['centerY'] as num).toDouble();
      final codigo = malla.ramos[i].codigo;
      final fuentes = _lista(curso['sourceBlocks']).whereType<Map>();
      final paginas = {
        if (curso['page'] case final int numero) numero,
        for (final fuente in fuentes)
          if (fuente['page'] case final int numero) numero,
      };
      if (paginas.isNotEmpty && !paginas.contains(pagina)) {
        continue;
      }
      for (final bloque in bloquesPagina) {
        final centro = bloque['position'];
        final texto = bloque['text'];
        if (centro is! Map ||
            centro['centerX'] is! num ||
            centro['centerY'] is! num ||
            texto is! String) {
          continue;
        }
        final cerca =
            ((centro['centerX'] as num) - x).abs() < 35 &&
            ((centro['centerY'] as num) - y).abs() < 35;
        if (!cerca ||
            (codigo != null &&
                !texto.toUpperCase().contains(codigo.toUpperCase()))) {
          continue;
        }
        final (sx, sy) = escala(bloque);
        anclas.add((indice: i, x: x * sx, y: y * sy));
        break;
      }
    }
    if (anclas.length < 2) return;

    final mascara = Uint8List(ancho * alto);
    for (var i = 0; i < mascara.length; i++) {
      final p = i * 4;
      if (pixeles[p + 3] > 150 &&
          pixeles[p] + pixeles[p + 1] + pixeles[p + 2] < 625) {
        mascara[i] = 1;
      }
    }
    void borrar(num izq, num arriba, num der, num abajo) {
      final inicio = izq.floor().clamp(0, ancho);
      final fin = der.ceil().clamp(0, ancho);
      if (fin <= inicio) return;
      for (
        var y = arriba.floor().clamp(0, alto);
        y < abajo.ceil().clamp(0, alto);
        y++
      ) {
        mascara.fillRange(y * ancho + inicio, y * ancho + fin, 0);
      }
    }

    for (final bloque in bloquesPagina) {
      final (sx, sy) = escala(bloque);
      for (final word in _lista(bloque['words']).whereType<Map>()) {
        final p = word['position'];
        if (p case {
          'xMin': final num x,
          'yMin': final num y,
          'xMax': final num right,
          'yMax': final num bottom,
        }) {
          borrar(x * sx - 2, y * sy - 2, right * sx + 2, bottom * sy + 2);
        }
      }
    }

    // Solo se consideran componentes estrechos conectados a dos ramos.
    final distancias = [
      for (final a in anclas)
        for (final b in anclas)
          if (b.x - a.x > ancho * .035 &&
              (malla.ramos[b.indice].semestre - malla.ramos[a.indice].semestre)
                      .abs() ==
                  1)
            b.x - a.x,
    ]..sort();
    if (distancias.isEmpty) return;
    final paso = distancias[(distancias.length - 1) ~/ 4];
    final margen = paso * .36;
    final vertical = math.max(9.0, alto * .035);
    for (final ramo in anclas) {
      borrar(
        ramo.x - margen,
        ramo.y - vertical,
        ramo.x + margen,
        ramo.y + vertical,
      );
    }
    final cola = Int32List(mascara.length);
    for (var indice = 0; indice < mascara.length; indice++) {
      if (mascara[indice] != 1) continue;
      var cantidad = 1;
      cola[0] = indice;
      mascara[indice] = 0;
      var izq = ancho, der = 0, arriba = alto, abajo = 0;
      for (var j = 0; j < cantidad; j++) {
        final punto = cola[j];
        final x = punto % ancho;
        final y = punto ~/ ancho;
        izq = math.min(izq, x);
        der = math.max(der, x);
        arriba = math.min(arriba, y);
        abajo = math.max(abajo, y);
        for (
          var yy = math.max(0, y - 1);
          yy <= math.min(alto - 1, y + 1);
          yy++
        ) {
          for (
            var xx = math.max(0, x - 1);
            xx <= math.min(ancho - 1, x + 1);
            xx++
          ) {
            final vecino = yy * ancho + xx;
            if (mascara[vecino] != 1) continue;
            mascara[vecino] = 0;
            cola[cantidad++] = vecino;
          }
        }
      }
      if (der - izq < paso * .13 ||
          cantidad > 8 * (der - izq + abajo - arriba)) {
        continue;
      }
      final origen = <int>{}, destino = <int>{};
      for (final ramo in anclas) {
        final entraIzq = (izq - (ramo.x + margen)).abs() < paso * .16;
        final entraDer = (der - (ramo.x - margen)).abs() < paso * .16;
        if (!entraIzq && !entraDer) continue;
        for (var j = 0; j < cantidad; j++) {
          final x = cola[j] % ancho;
          final y = cola[j] ~/ ancho;
          if ((y - ramo.y).abs() > vertical * 1.55) continue;
          if (entraIzq && x <= izq + 2) origen.add(ramo.indice);
          if (entraDer && x >= der - 2) destino.add(ramo.indice);
        }
      }
      if (origen.length != 1 || destino.length != 1) continue;
      final a = origen.single, b = destino.single;
      if (malla.ramos[a].semestre < malla.ramos[b].semestre) {
        relaciones.add((origen: a, destino: b, tipo: 3));
      }
    }
  }
}

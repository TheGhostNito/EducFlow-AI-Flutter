import 'dart:convert';
import 'dart:ui' as ui;

import 'package:eduflow_ai/models/malla_curricular.dart';
import 'package:eduflow_ai/services/horario_documento_depurado.dart';
import 'package:eduflow_ai/services/horario_ocr_validation_service.dart';
import 'package:eduflow_ai/services/malla_documento_depurado.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> _palabra(String text, int x, int y) => {
  'text': text,
  'position': {'xMin': x, 'centerY': y},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('el horario recompone datos solo con referencias del OCR', () {
    final documento = HorarioDocumentoDepurado({
      'blocks': [
        {
          'page': 1,
          'words': [
            _palabra('Estudiante:', 30, 10),
            _palabra('Nombre privado', 55, 10),
            _palabra('persona@example.invalid', 90, 10),
            _palabra('2026-2', 30, 35),
            _palabra('Álgebra lineal', 30, 60),
            _palabra('MAT101', 160, 60),
            _palabra('02', 205, 60),
            _palabra('Lunes', 30, 90),
            _palabra('08:30-10:00', 120, 90),
            _palabra('Sala B-40', 230, 90),
          ],
        },
        {
          'page': 2,
          'words': [
            _palabra('MAT101', 160, 60),
            _palabra('17/12/2026', 30, 90),
            _palabra('15:00-16:30', 120, 90),
            _palabra('Lab C-22', 230, 90),
          ],
        },
      ],
    });
    final salida = jsonEncode(documento.filas);
    for (final privado in [
      'Nombre privado',
      'persona@',
      'MAT101',
      '2026',
      '08:30',
      'C-22',
    ]) {
      expect(salida, isNot(contains(privado)));
    }
    expect(
      documento.filas.where((fila) => fila[3] == 1).map((fila) => fila[4]),
      [1, 1],
    );
    List<int> referencias(int pagina, int tipo) => [
      for (final (index, fila) in documento.filas.indexed)
        if (fila[0] == pagina && fila[3] == tipo) index,
    ];
    final horasSemanales = referencias(1, 2);
    final horasFechadas = referencias(2, 2);
    final numeros = referencias(1, 6);
    final textos = referencias(1, 0);
    final reconstruido = documento.restaurar({
      'period': {'year': referencias(1, 5).single, 'semester': numeros.first},
      'subjects': [
        {
          'name': [textos.first],
          'code': referencias(1, 1),
          'section': [numeros.last],
          'weeklyBlocks': [
            {
              'day': referencias(1, 4).single,
              'startTime': horasSemanales.first,
              'endTime': horasSemanales.last,
              'room': [textos.last],
            },
          ],
          'datedSessions': [
            {
              'date': referencias(2, 3).single,
              'startTime': horasFechadas.first,
              'endTime': horasFechadas.last,
              'room': referencias(2, 0),
            },
          ],
        },
        {
          'name': ['texto inventado'],
          'code': [-1],
        },
      ],
    });
    final resultado = const HorarioOcrValidationService().validate(
      reconstruido,
      documentHash: 'prueba',
      pageCount: 2,
    );
    final ramo = resultado.subjects.single;
    expect(resultado.period.year, 2026);
    expect(resultado.period.semester, 2);
    expect(ramo.name, 'Álgebra lineal');
    expect(ramo.code, 'MAT101');
    expect(ramo.section, '02');
    expect(ramo.sourcePages, [1, 2]);
    expect(ramo.weeklyBlocks.single.room, 'Sala B-40');
    expect(ramo.datedSessions.single.date, DateTime(2026, 12, 17));
    expect(ramo.datedSessions.single.startTime, '15:00');
    expect(ramo.datedSessions.single.room, 'Lab C-22');
    expect(
      resultado.pendingReview,
      contains('document_layout_requires_review'),
    );
  });

  test(
    'recupera el período y una celda con sigla y sección si Gemini queda vacío',
    () {
      final documento = HorarioDocumentoDepurado({
        'blocks': [
          {
            'page': 1,
            'words': [
              _palabra('2025', 606, 121),
              _palabra('1', 466, 121),
              _palabra('Lunes', 140, 247),
              _palabra('Martes', 271, 247),
              _palabra('Miércoles', 396, 247),
              _palabra('Jueves', 529, 247),
              _palabra('Viernes', 668, 247),
              _palabra('Sábado', 800, 246),
              _palabra('08:31', 66, 282),
              _palabra('09:10', 64, 312),
              _palabra('INTEGRACIÓN', 407, 281),
              _palabra('DE', 501, 281),
              _palabra('PLATAFORMAS', 419, 298),
              _palabra('TST5131-006D', 399, 313),
              _palabra('09:11', 64, 346),
              _palabra('09:50', 64, 376),
              _palabra('Otra línea', 756, 890),
            ],
          },
        ],
      });
      final resultado = const HorarioOcrValidationService().validate(
        documento.restaurar({'subjects': []}),
        documentHash: 'cuadricula',
        pageCount: 1,
      );
      expect(resultado.period.year, 2025);
      expect(resultado.period.semester, 1);
      final ramo = resultado.subjects.single;
      expect(ramo.code, 'TST5131');
      expect(ramo.section, '006D');
      expect(ramo.name, 'INTEGRACIÓN DE PLATAFORMAS');
      expect(ramo.weeklyBlocks.single.startTime, '08:31');
      expect(ramo.weeklyBlocks.single.endTime, '09:10');
    },
  );

  test('la malla conserva un trazo como propuesta y deja su dirección para revisión', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    final tinta = ui.Paint()..strokeWidth = 1.5;
    canvas.drawLine(const ui.Offset(112, 60), const ui.Offset(207, 60), tinta);
    canvas.drawLine(const ui.Offset(207, 60), const ui.Offset(201, 56), tinta);
    canvas.drawLine(const ui.Offset(207, 60), const ui.Offset(201, 64), tinta);
    final dibujo = recorder.endRecording();
    final imagen = await dibujo.toImage(320, 120);
    final datos = (await imagen.toByteData(format: ui.ImageByteFormat.png))!;
    imagen.dispose();
    dibujo.dispose();

    final cursos = [
      {
        'name': 'Fundamentos',
        'code': 'MAT101',
        'credits': 4,
        'semester': 1,
        'position': {'centerX': 60, 'centerY': 60},
      },
      {
        'name': 'Álgebra',
        'code': 'MAT102',
        'credits': 6,
        'semester': 2,
        'position': {'centerX': 260, 'centerY': 60},
      },
    ];
    final vision = {
      'text': 'Primer semestre y segundo semestre',
      'courses': cursos,
      'blocks': [
        for (final curso in cursos)
          {'page': 1, 'text': curso['code'], 'position': curso['position']},
      ],
    };
    final malla = MallaOcrParser.parse(
      vision,
      fileName: 'Original privado.png',
    );
    final documento = await MallaDocumentoDepurado.preparar(
      bytes: datos.buffer.asUint8List(),
      mime: 'image/png',
      malla: malla,
      vision: vision,
    );
    expect(documento.filas, [
      [0, 1, 3],
    ]);
    final review = documento.restaurar(
      {
        'supported': [0, 999],
      },
      hash: 'prueba',
      modelo: 'doble',
      version: '1',
    );
    expect(malla.ramos.last.creditos, 6);
    expect(review.periodCount, 2);
    expect(review.prerequisites.single.courseId, 'ocr_2');
    expect(review.prerequisites.single.requiresCourseId, 'ocr_1');
    expect(review.prerequisites.single.certainty, 'uncertain');
  });
}

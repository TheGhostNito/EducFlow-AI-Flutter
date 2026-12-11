import 'package:eduflow_ai/services/ocr_request_headers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('envía Firebase Auth y App Check juntos', () async {
    final headers = await ocrRequestHeaders(
      'firebase-id',
      obtenerAtestacion: () async => 'app-check',
    );
    expect(headers, {
      'Authorization': 'Bearer firebase-id',
      'X-Firebase-AppCheck': 'app-check',
    });
  });

  test('requiere ambos tokens', () async {
    await expectLater(
      ocrRequestHeaders('firebase-id', obtenerAtestacion: () async => null),
      throwsStateError,
    );
    await expectLater(
      ocrRequestHeaders('', obtenerAtestacion: () async => 'app-check'),
      throwsStateError,
    );
  });
}

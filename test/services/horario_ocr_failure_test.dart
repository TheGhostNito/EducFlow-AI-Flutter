import 'dart:async';

import 'package:eduflow_ai/services/horario_ocr_failure.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const sensitive = 'Bearer token-privado persona@example.com prompt privado';

  for (final (status, kind, retryable) in [
    (0, HorarioOcrFailureKind.connection, true),
    (400, HorarioOcrFailureKind.vision, false),
    (401, HorarioOcrFailureKind.session, false),
    (403, HorarioOcrFailureKind.permission, false),
    (413, HorarioOcrFailureKind.file, false),
    (429, HorarioOcrFailureKind.quota, true),
    (500, HorarioOcrFailureKind.vision, true),
    (502, HorarioOcrFailureKind.vision, true),
  ]) {
    test('clasifica HTTP $status sin propagar detalles', () {
      final failure = HorarioOcrFailure.from(
        FunctionsHttpException(
          status: status,
          details: const {'message': sensitive, 'quotaReason': sensitive},
          reasonPhrase: sensitive,
        ),
        stage: HorarioOcrStage.vision,
      );
      expect(failure.kind, kind);
      expect(failure.retryable, retryable);
      expect(failure.code, status == 0 ? 'transport' : 'http_$status');
      expect(failure.toSafeLog()['provider'], 'supabase');
      expect(failure.toSafeLog().toString(), isNot(contains(sensitive)));
      expect(failure.userMessage(spanish: true), isNot(contains(sensitive)));
    });
  }

  test('conserva solo la razón estructurada y reconocida de cuota', () {
    final failure = HorarioOcrFailure.from(
      const FunctionsHttpException(
        status: 429,
        details: {
          'quotaBlocked': true,
          'quotaReason': 'daily_limit',
          'documentHash': sensitive,
        },
      ),
      stage: HorarioOcrStage.vision,
    );
    expect(failure.toSafeLog(), {
      'stage': 'vision',
      'provider': 'supabase',
      'category': 'quota',
      'code': 'daily_limit',
      'retryable': true,
    });
  });

  test('usa códigos de autenticación sin copiar el mensaje', () {
    final failure = HorarioOcrFailure.from(
      FirebaseAuthException(code: 'network-request-failed', message: sensitive),
      stage: HorarioOcrStage.authentication,
    );
    expect(failure.kind, HorarioOcrFailureKind.connection);
    expect(failure.stage.provider, 'firebaseAuth');
    expect(failure.toSafeLog().toString(), isNot(contains(sensitive)));
  });

  test('Gemini distingue HTTP de errores inesperados sin leer el cuerpo', () {
    final failure = HorarioOcrFailure.from(
      FirebaseAIException('Server Error [503]: $sensitive'),
      stage: HorarioOcrStage.gemini,
    );
    expect(failure.kind, HorarioOcrFailureKind.gemini);
    expect(failure.code, 'http_503');
    expect(failure.stage.provider, 'firebaseAi');
    expect(failure.retryable, isTrue);
    expect(failure.toSafeLog().toString(), isNot(contains(sensitive)));
    expect(
      HorarioOcrFailure.from(
        StateError('429 Vision $sensitive'),
        stage: HorarioOcrStage.analysis,
      ).kind,
      HorarioOcrFailureKind.unexpected,
    );
  });

  test('clasifica una pérdida de conexión y conserva su etapa', () async {
    await expectLater(
      HorarioOcrFailure.at(
        HorarioOcrStage.upload,
        () => throw TimeoutException(sensitive),
      ),
      throwsA(
        isA<HorarioOcrFailure>()
            .having(
              (failure) => failure.kind,
              'kind',
              HorarioOcrFailureKind.connection,
            )
            .having(
              (failure) => failure.stage,
              'stage',
              HorarioOcrStage.upload,
            ),
      ),
    );
  });
}

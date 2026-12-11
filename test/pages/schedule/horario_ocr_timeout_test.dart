import 'dart:async';
import 'dart:typed_data';

import 'package:eduflow_ai/core/auth/session_controller.dart';
import 'package:eduflow_ai/core/navigation/main_navigation.dart';
import 'package:eduflow_ai/pages/schedule/horario_ocr_diagnostic_page.dart';
import 'package:eduflow_ai/services/horario_ocr_attempt.dart';
import 'package:eduflow_ai/services/horario_ocr_document_service.dart';
import 'package:eduflow_ai/services/horario_ocr_extraction_service.dart';
import 'package:eduflow_ai/services/horario_ocr_failure.dart';
import 'package:eduflow_ai/services/ocr_document_service.dart';
import 'package:eduflow_ai/services/ocr_file_picker_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/firebase_auth_test_host.dart';

const _timeouts = HorarioOcrTimeouts(
  upload: Duration(seconds: 2),
  vision: Duration(seconds: 3),
  gemini: Duration(seconds: 4),
  cleanup: Duration(seconds: 1),
);
const _visionResponse = HorarioOcrVisionResponse(
  documentHash: 'fake-hash',
  pageCount: 1,
  payload: {'pageCount': 1},
);
const _modelResponse = HorarioOcrModelResponse(
  json: '{"period":{"year":2026,"semester":2},"subjects":[{"subjectKey":"subject_1","name":"Programación"}]}',
);
const _document = OcrDocumentResult(
  originalName: 'horario-prueba.png',
  bucket: 'ocr-temp',
  path: 'test/first.png',
  mimeType: 'image/png',
  sizeBytes: 3,
);
final _file = OcrPickedFile(
  name: _document.originalName,
  bytes: Uint8List.fromList([1, 2, 3]),
  mimeType: _document.mimeType,
  sizeBytes: _document.sizeBytes,
);
final _analyze = find.byKey(const Key('horario-ocr-process-document'));
final _select = find.byKey(const Key('horario-ocr-select-document'));

void main() {
  setUpAll(() async {
    await FirebaseAuthTestHost().initialize();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://ocr.test.invalid',
      publishableKey: 'test-only',
    );
  });

  test('no acepta un rechazo ambiguo como confirmación de Edge', () {
    for (final error in [
      const FunctionsHttpException(status: 429, details: {'ok': false}),
      const FunctionsHttpException(status: 502, details: {'ok': false}),
      const FunctionsHttpException(status: 504, details: {'ok': false}),
    ]) {
      expect(
        SupabaseHorarioOcrVisionGateway.confirmsNoVisionDispatch(error),
        isFalse,
      );
    }
  });

  testWidgets('una revisión abierta se retira al cambiar de sesión', (
    tester,
  ) async {
    _setViewport(tester);
    final harness = _Harness();
    await _open(tester, harness.service());
    await tester.tap(_select);
    await tester.pumpAndSettle();
    await tester.tap(_analyze);
    await tester.pumpAndSettle();
    expect(find.text('Revisar horario'), findsOneWidget);

    harness.session.value = const SessionTicket(uid: 'other', generation: 2);
    await tester.pumpAndSettle();
    expect(find.text('Revisar horario'), findsNothing);
    expect(find.text(_file.name), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'autenticación vencida no envía Edge ni libera el nuevo intento',
    (tester) async {
      final harness = _Harness();
      final auth = Completer<void>();
      harness.vision.pendingAuth = auth;
      final service = harness.service();
      final first = expectLater(
        service.extract(_file),
        throwsA(
          isA<HorarioOcrFailure>()
              .having(
                (error) => error.stage,
                'stage',
                HorarioOcrStage.authentication,
              )
              .having((error) => error.retryable, 'retryable', isTrue),
        ),
      );
      await tester.pump();
      await tester.pump(_timeouts.vision);
      await first;
      expect(harness.vision.calls, 0);
      expect(service.availability.value, HorarioOcrAvailability.ready);

      harness.vision.pendingAuth = null;
      final gemini = Completer<HorarioOcrModelResponse>();
      harness.gemini.pending = gemini;
      final retry = service.extract(_file);
      await tester.pump();
      auth.complete();
      await tester.pump();
      expect(harness.vision.calls, 1);
      expect(harness.gemini.calls, 1);
      expect(service.availability.value, HorarioOcrAvailability.running);
      expect(harness.documents.deleted, [_document.path]);
      gemini.complete(_modelResponse);
      await tester.pump();
      expect((await retry).subjects.single.name, 'Programación');
      expect(harness.documents.deleted, [_document.path, 'test/2.png']);
    },
  );

  testWidgets('permite reintentar aunque la subida anterior siga pendiente', (
    tester,
  ) async {
    final harness = _Harness();
    final upload = Completer<OcrDocumentResult>();
    harness.documents.pendingUpload = upload;
    final service = harness.service();
    final first = expectLater(
      service.extract(_file),
      throwsA(isA<HorarioOcrFailure>()),
    );
    await tester.pump();
    await tester.pump(_timeouts.upload);
    await first;
    harness.documents.pendingUpload = null;
    final retry = service.extract(_file);
    await tester.pump();
    expect((await retry).subjects.single.name, 'Programación');
    expect(harness.documents.deleted, ['test/2.png']);
    upload.complete(_document);
    await tester.pump();
    expect(harness.documents.deleted, ['test/2.png', _document.path]);
    expect(harness.vision.calls, 1);
    expect(harness.gemini.calls, 1);
  });

  testWidgets('una denegación de cuota confirmada y tardía libera el intento', (
    tester,
  ) async {
    final harness = _Harness();
    final response = Completer<HorarioOcrVisionResponse>();
    harness.vision.pending = response;
    final service = harness.service();
    final result = expectLater(
      service.extract(_file),
      throwsA(isA<HorarioOcrFailure>()),
    );
    await tester.pump();
    await tester.pump(_timeouts.vision);
    await result;
    response.completeError(
      const FunctionsHttpException(
        status: 429,
        details: {
          'ok': false,
          'quotaBlocked': true,
          'quotaReason': 'daily_limit',
        },
      ),
    );
    await tester.pump();
    expect(service.availability.value, HorarioOcrAvailability.ready);
    expect(harness.documents.deleted, [_document.path]);
    expect(harness.gemini.calls, 0);
  });

  testWidgets(
    'otra cuenta puede operar y el mismo UID conserva su bloqueo al volver',
    (tester) async {
      final harness = _Harness();
      final response = Completer<HorarioOcrVisionResponse>();
      harness.vision.pending = response;
      final service = harness.service();
      final first = expectLater(
        service.extract(_file),
        throwsA(HorarioOcrFailure.sessionChanged),
      );
      await tester.pump();
      harness.session.value = null;
      await first;
      harness.session.value = const SessionTicket(uid: 'other', generation: 2);
      harness.vision.pending = null;
      final retry = service.extract(_file);
      await tester.pump();
      expect((await retry).subjects.single.name, 'Programación');
      harness.session.value = const SessionTicket(uid: 'owner', generation: 3);
      expect(service.availability.value, HorarioOcrAvailability.running);
      response.completeError(const FunctionsFetchException());
      await tester.pump();
      expect(service.availability.value, HorarioOcrAvailability.unconfirmed);
      expect(harness.gemini.calls, 1);
      expect(harness.documents.deleted, ['test/2.png']);
    },
  );

  testWidgets(
    'cambiar de sesión borra el archivo visible y descarta el resultado tardío',
    (tester) async {
      _setViewport(tester);
      final harness = _Harness();
      final response = Completer<HorarioOcrModelResponse>();
      harness.gemini.pending = response;
      await _open(tester, harness.service());
      await tester.tap(_select);
      await tester.pumpAndSettle();
      await tester.tap(_analyze);
      await tester.pump();
      harness.session.value = const SessionTicket(uid: 'other', generation: 2);
      await tester.pumpAndSettle();
      expect(find.text(_file.name), findsNothing);
      response.complete(_modelResponse);
      await tester.pumpAndSettle();
      expect(find.text('Revisar horario'), findsNothing);
      expect(find.byKey(const Key('horario-ocr-error')), findsNothing);
    },
  );

  testWidgets(
    'desconexión incierta evita sugerir reintento y abre Horario manual',
    (tester) async {
      _setViewport(tester);
      final harness = _Harness();
      final response = Completer<HorarioOcrVisionResponse>();
      harness.vision.pending = response;
      await tester.pumpWidget(
        MaterialApp(
          home: MainNavigation(
            sectionBuilder: (context, section, _) =>
                section == SeccionPrincipal.horario
                ? const Text('Horario manual existente')
                : TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => HorarioOcrDiagnosticPage(
                          spanish: false,
                          writesEnabled: false,
                          gateway: harness.service(),
                        ),
                      ),
                    ),
                    child: const Text('Abrir OCR'),
                  ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir OCR'));
      await tester.pumpAndSettle();
      await tester.tap(_select);
      await tester.pumpAndSettle();
      await tester.tap(_analyze);
      await tester.pump();
      response.completeError(const FunctionsFetchException());
      await tester.pumpAndSettle();
      expect(find.textContaining('try again'), findsNothing);
      expect(tester.widget<FilledButton>(_analyze).onPressed, isNull);
      await tester.tap(find.byKey(const Key('horario-ocr-manual-schedule')));
      await tester.pumpAndSettle();
      expect(find.text('Horario manual existente'), findsOneWidget);
      expect(harness.vision.calls, 1);
    },
  );

  for (final (stage, deadline, visionCalls, geminiCalls) in [
    (HorarioOcrStage.upload, _timeouts.upload, 0, 0),
    (HorarioOcrStage.vision, _timeouts.vision, 1, 0),
    (HorarioOcrStage.gemini, _timeouts.gemini, 1, 1),
  ]) {
    testWidgets('vence ${stage.name} y espera la respuesta tardía', (
      tester,
    ) async {
      final harness = _Harness();
      late final void Function() finishLate;
      switch (stage) {
        case HorarioOcrStage.upload:
          final pending = Completer<OcrDocumentResult>();
          harness.documents.pendingUpload = pending;
          finishLate = () => pending.complete(_document);
        case HorarioOcrStage.vision:
          final pending = Completer<HorarioOcrVisionResponse>();
          harness.vision.pending = pending;
          finishLate = () => pending.complete(_visionResponse);
        case HorarioOcrStage.gemini:
          final pending = Completer<HorarioOcrModelResponse>();
          harness.gemini.pending = pending;
          finishLate = () => pending.complete(_modelResponse);
        default:
          throw StateError('Etapa de prueba no válida.');
      }
      final first = harness.service();
      final other = harness.service();
      HorarioOcrFailure? failure;
      final result = first
          .extract(_file)
          .then<void>(
            (_) => fail('El resultado tardío no se debe publicar.'),
            onError: (Object error) {
              failure = error as HorarioOcrFailure;
            },
          );

      await tester.pump();
      await tester.pump(deadline - const Duration(milliseconds: 1));
      expect(failure, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      await result;
      expect(failure?.toSafeLog(), {
        'stage': stage.name,
        'provider': stage.provider,
        'category': 'deadline',
        'code': 'deadline_exceeded',
        'retryable': stage == HorarioOcrStage.upload,
      });
      expect(
        first.availability.value,
        stage == HorarioOcrStage.upload
            ? HorarioOcrAvailability.ready
            : HorarioOcrAvailability.running,
      );
      expect(harness.documents.deleted, isEmpty);
      if (stage != HorarioOcrStage.upload) {
        await expectLater(
          other.extract(_file),
          throwsA(HorarioOcrFailure.inProgress),
        );
      }
      expect(harness.documents.uploads, 1);

      finishLate();
      await tester.pump();
      expect(harness.documents.deleted, [_document.path]);
      expect(harness.vision.calls, visionCalls);
      expect(harness.gemini.calls, geminiCalls);
      expect(other.availability.value, HorarioOcrAvailability.ready);
    });
  }

  testWidgets('una respuesta tardía fallida de Edge mantiene el bloqueo', (
    tester,
  ) async {
    final harness = _Harness();
    final pending = Completer<HorarioOcrVisionResponse>();
    harness.vision.pending = pending;
    final service = harness.service();
    final result = expectLater(
      service.extract(_file),
      throwsA(
        isA<HorarioOcrFailure>().having(
          (failure) => failure.kind,
          'kind',
          HorarioOcrFailureKind.deadline,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(_timeouts.vision);
    await result;
    pending.completeError(StateError('respuesta no confirmada'));
    await tester.pump();
    expect(service.availability.value, HorarioOcrAvailability.unconfirmed);
    expect(harness.documents.deleted, isEmpty);
    expect(harness.gemini.calls, 0);
    await expectLater(
      harness.service().extract(_file),
      throwsA(HorarioOcrFailure.inProgress),
    );
  });

  testWidgets('la espera de limpieza tiene límite y conserva el resultado', (
    tester,
  ) async {
    final harness = _Harness();
    final pending = Completer<void>();
    harness.documents.pendingCleanup = pending;
    final service = harness.service();
    final result = service.extract(_file);
    await tester.pump();
    expect(harness.documents.deleted, [_document.path]);
    expect(service.availability.value, HorarioOcrAvailability.running);
    await tester.pump(_timeouts.cleanup);
    expect((await result).subjects.single.name, 'Programación');
    expect(service.availability.value, HorarioOcrAvailability.ready);
    pending.completeError(StateError('fallo tardío de limpieza'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('doble pulsación, timeout visible y reintento manual seguro', (
    tester,
  ) async {
    _setViewport(tester);
    final harness = _Harness();
    final pending = Completer<HorarioOcrModelResponse>();
    harness.gemini.pending = pending;
    await _open(tester, harness.service());
    await tester.tap(_select);
    await tester.pumpAndSettle();
    final analyze = tester.widget<FilledButton>(_analyze).onPressed!;
    analyze();
    analyze();
    await tester.pump();
    expect(harness.documents.uploads, 1);
    expect(find.text('Analizando…'), findsOneWidget);

    await tester.pump(_timeouts.gemini);
    await tester.pumpAndSettle();
    expect(find.text('Analizando…'), findsNothing);
    expect(find.text(_file.name), findsOneWidget);
    expect(find.textContaining('Se agotó el tiempo'), findsOneWidget);
    expect(tester.widget<FilledButton>(_analyze).onPressed, isNull);

    harness.gemini.pending = null;
    pending.complete(_modelResponse);
    await tester.pumpAndSettle();
    expect(find.text('Revisar horario'), findsNothing);
    expect(tester.widget<FilledButton>(_analyze).onPressed, isNotNull);
    expect(harness.documents.uploads, 1);

    await tester.tap(_analyze);
    await tester.pumpAndSettle();
    expect(find.text('Revisar horario'), findsOneWidget);
    expect(harness.documents.uploads, 2);
    expect(harness.gemini.calls, 2);
    expect(harness.documents.deleted, [_document.path, 'test/2.png']);
  });

  testWidgets('abandonar y reabrir conserva el bloqueo y aísla la respuesta', (
    tester,
  ) async {
    _setViewport(tester);
    final harness = _Harness();
    final pending = Completer<OcrDocumentResult>();
    harness.documents.pendingUpload = pending;
    await _open(tester, harness.service());
    await tester.tap(_select);
    await tester.pumpAndSettle();
    await tester.tap(_analyze);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, harness.service());
    await tester.tap(_select);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(_analyze).onPressed, isNull);
    await tester.pump(_timeouts.upload);
    expect(tester.takeException(), isNull);

    harness.documents.pendingUpload = null;
    pending.complete(_document);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(harness.documents.deleted, [_document.path]);
    expect(harness.vision.calls, 0);
    expect(find.text('Revisar horario'), findsNothing);
    expect(tester.widget<FilledButton>(_analyze).onPressed, isNotNull);
  });
}

void _setViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(500, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _open(WidgetTester tester, HorarioOcrDocumentService service) =>
    tester.pumpWidget(
      MaterialApp(
        home: HorarioOcrDiagnosticPage(
          spanish: true,
          writesEnabled: false,
          gateway: service,
        ),
      ),
    );

class _Harness {
  _Harness() {
    coordinator = HorarioOcrCoordinator(
      captureSession: () => session.value,
      isCurrentSession: (ticket) => identical(ticket, session.value),
      sessionChanges: session,
    );
  }

  final documents = _Documents();
  final vision = _Vision();
  final gemini = _Gemini();
  final session = ValueNotifier<SessionTicket?>(
    const SessionTicket(uid: 'owner', generation: 1),
  );
  late final HorarioOcrCoordinator coordinator;

  HorarioOcrDocumentService service() => HorarioOcrDocumentService(
    documents: documents,
    extraction: HorarioOcrExtractionService(
      visionGateway: vision,
      modelClient: gemini,
    ),
    coordinator: coordinator,
    timeouts: _timeouts,
  );
}

class _Documents implements OcrDocumentGateway {
  int uploads = 0;
  final deleted = <String>[];
  Completer<OcrDocumentResult>? pendingUpload;
  Completer<void>? pendingCleanup;

  @override
  Future<OcrPickedFile?> pickDocument() async => _file;

  @override
  Future<OcrDocumentResult> upload(OcrPickedFile pickedFile) async {
    uploads++;
    if (pendingUpload case final pending?) return pending.future;
    return OcrDocumentResult(
      originalName: _document.originalName,
      bucket: _document.bucket,
      path: uploads == 1 ? _document.path : 'test/$uploads.png',
      mimeType: _document.mimeType,
      sizeBytes: _document.sizeBytes,
    );
  }

  @override
  Future<void> deleteUploadedFile(String path) async {
    deleted.add(path);
    await pendingCleanup?.future;
  }
}

class _Vision implements HorarioOcrVisionGateway {
  int calls = 0;
  Completer<void>? pendingAuth;
  Completer<HorarioOcrVisionResponse>? pending;

  @override
  Future<HorarioOcrVisionResponse> extract(
    OcrDocumentResult upload, {
    HorarioOcrAttempt? attempt,
  }) async {
    await pendingAuth?.future;
    attempt?.remoteDispatched(HorarioOcrStage.vision);
    calls++;
    try {
      if (pending case final value?) return await value.future;
      return _visionResponse;
    } on FunctionsHttpException catch (error) {
      if (SupabaseHorarioOcrVisionGateway.confirmsNoVisionDispatch(error)) {
        attempt?.remoteCompleted();
      }
      rethrow;
    }
  }
}

class _Gemini implements HorarioOcrModelClient {
  int calls = 0;
  Completer<HorarioOcrModelResponse>? pending;

  @override
  Future<HorarioOcrModelResponse> extract(
    HorarioOcrModelRequest request, {
    HorarioOcrAttempt? attempt,
  }) async {
    calls++;
    if (pending case final value?) return value.future;
    return _modelResponse;
  }
}

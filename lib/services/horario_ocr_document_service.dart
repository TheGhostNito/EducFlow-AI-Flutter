import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/auth/session_controller.dart';
import '../models/horario_ocr_result.dart';
import 'horario_ocr_attempt.dart';
import 'horario_ocr_extraction_service.dart';
import 'horario_ocr_failure.dart';
import 'ocr_document_service.dart';
import 'ocr_file_picker_service.dart';

abstract interface class HorarioOcrDocumentGateway {
  Future<OcrPickedFile?> pickDocument();

  Future<HorarioOcrRunOutcome> extractWithDiagnostics(OcrPickedFile file);
}

enum HorarioOcrAvailability { ready, running, unconfirmed }

/// Remote uncertainty belongs to the UID, even if that account signs in again.
/// A different UID is never blocked by or given results from the old attempt.
class HorarioOcrCoordinator extends ChangeNotifier
    implements ValueListenable<HorarioOcrAvailability> {
  HorarioOcrCoordinator({
    required this.captureSession,
    required this.isCurrentSession,
    this.sessionChanges,
  }) {
    sessionChanges?.addListener(_sessionChanged);
  }

  factory HorarioOcrCoordinator.forSessions(SessionController sessions) =>
      HorarioOcrCoordinator(
        captureSession: sessions.captureTicket,
        isCurrentSession: sessions.isCurrentTicket,
        sessionChanges: sessions,
      );

  final SessionTicket? Function() captureSession;
  final bool Function(SessionTicket) isCurrentSession;
  final Listenable? sessionChanges;
  final _operations = <String, _HorarioOcrOperation>{};

  @override
  HorarioOcrAvailability get value {
    final session = captureSession();
    if (session == null || !isCurrentSession(session)) {
      return HorarioOcrAvailability.ready;
    }
    return _operations[session.uid]?.availability ??
        HorarioOcrAvailability.ready;
  }

  void _sessionChanged() {
    for (final entry in _operations.values.toList()) {
      if (entry.availability == HorarioOcrAvailability.running &&
          !isCurrentSession(entry.session)) {
        entry.attempt.invalidateSession();
      }
    }
    notifyListeners();
  }

  void _release(_HorarioOcrOperation operation) {
    final uid = operation.session.uid;
    if (!identical(_operations[uid], operation)) return;
    if (operation.attempt.remoteCompletionUnconfirmed) {
      operation.availability = HorarioOcrAvailability.unconfirmed;
    } else {
      _operations.remove(uid);
    }
    notifyListeners();
  }

  void _start(_HorarioOcrOperation operation) {
    _operations[operation.session.uid] = operation;
    notifyListeners();
  }

  @override
  void dispose() {
    sessionChanges?.removeListener(_sessionChanged);
    super.dispose();
  }
}

class _HorarioOcrOperation {
  _HorarioOcrOperation(this.session, this.attempt);

  final SessionTicket session;
  final HorarioOcrAttempt attempt;
  var availability = HorarioOcrAvailability.running;
}

class HorarioOcrDocumentService implements HorarioOcrDocumentGateway {
  HorarioOcrDocumentService({
    OcrDocumentGateway? documents,
    HorarioOcrExtractor? extraction,
    this.timeouts = const HorarioOcrTimeouts(),
    HorarioOcrCoordinator? coordinator,
  }) : _documents = documents ?? OcrDocumentService(),
       _extraction = extraction ?? HorarioOcrExtractionService(),
       _coordinator = coordinator ?? _sharedCoordinator;

  static final _sharedCoordinator = HorarioOcrCoordinator.forSessions(
    SessionController.instance,
  );

  final OcrDocumentGateway _documents;
  final HorarioOcrExtractor _extraction;
  final HorarioOcrTimeouts timeouts;
  final HorarioOcrCoordinator _coordinator;

  ValueListenable<HorarioOcrAvailability> get availability => _coordinator;
  SessionTicket? captureSession() {
    final session = _coordinator.captureSession();
    return session != null && isCurrentSession(session) ? session : null;
  }

  bool isCurrentSession(SessionTicket session) =>
      _coordinator.isCurrentSession(session);

  @override
  Future<OcrPickedFile?> pickDocument() => _documents.pickDocument();

  /// Procesa una propuesta local. Retira el temporal cuando es seguro hacerlo.
  Future<HorarioOcrResult> extract(OcrPickedFile file) async {
    return (await extractWithDiagnostics(file)).result;
  }

  @override
  Future<HorarioOcrRunOutcome> extractWithDiagnostics(OcrPickedFile file) {
    final session = captureSession();
    if (session == null || !isCurrentSession(session)) {
      return Future.error(HorarioOcrFailure.sessionUnavailable);
    }
    if (_coordinator._operations.containsKey(session.uid)) {
      return Future.error(HorarioOcrFailure.inProgress);
    }
    final result = Completer<HorarioOcrRunOutcome>();
    late final _HorarioOcrOperation operation;
    final attempt = HorarioOcrAttempt(timeouts, (failure) {
      if (!operation.attempt.remoteCompletionUnconfirmed) {
        _coordinator._release(operation);
      }
      if (!result.isCompleted) result.completeError(failure);
    }, () => isCurrentSession(session));
    operation = _HorarioOcrOperation(session, attempt);
    _coordinator._start(operation);

    unawaited(
      _process(file, attempt).then(
        (outcome) {
          _coordinator._release(operation);
          if (!result.isCompleted) {
            if (isCurrentSession(session)) {
              result.complete(outcome);
            } else {
              result.completeError(HorarioOcrFailure.sessionChanged);
            }
          }
        },
        onError: (Object error, StackTrace stack) {
          _coordinator._release(operation);
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    return result.future;
  }

  Future<HorarioOcrRunOutcome> _process(
    OcrPickedFile file,
    HorarioOcrAttempt attempt,
  ) async {
    OcrDocumentResult? upload;
    try {
      upload = await attempt.wait<OcrDocumentResult>(
        HorarioOcrStage.upload,
        timeouts.upload,
        () => _documents.upload(file),
      );
      attempt.ensureCurrent();
      final outcome = await _extraction.extractWithDiagnostics(
        upload: upload,
        originalFile: file,
        attempt: attempt,
      );
      attempt.ensureCurrent();
      return outcome;
    } finally {
      if (upload != null &&
          attempt.isSessionCurrent() &&
          !attempt.visionCompletionUnconfirmed) {
        try {
          await _documents
              .deleteUploadedFile(upload.path)
              .timeout(timeouts.cleanup);
        } catch (_) {
          // El endpoint también elimina el objeto. La limpieza secundaria no
          // debe reemplazar un resultado válido ni ocultar el error principal.
        }
      }
    }
  }
}

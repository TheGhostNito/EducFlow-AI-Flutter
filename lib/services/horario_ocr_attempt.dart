import 'dart:async';

import 'horario_ocr_failure.dart';

class HorarioOcrTimeouts {
  const HorarioOcrTimeouts({
    this.upload = const Duration(seconds: 120),
    this.vision = const Duration(seconds: 120),
    this.gemini = const Duration(seconds: 150),
    this.cleanup = const Duration(seconds: 12),
  });

  final Duration upload;
  final Duration vision;
  final Duration gemini;
  final Duration cleanup;
}

/// A deadline ends the UI wait. This object still awaits the original Future
/// so the caller can retain its lock and clean up the correct temporary file.
class HorarioOcrAttempt {
  HorarioOcrAttempt(this.timeouts, this.onInvalidated, this.isSessionCurrent);

  final HorarioOcrTimeouts timeouts;
  final void Function(HorarioOcrFailure) onInvalidated;
  final bool Function() isSessionCurrent;
  HorarioOcrFailure? _invalidated;
  HorarioOcrStage? _pendingRemote;

  bool get remoteCompletionUnconfirmed => _pendingRemote != null;
  bool get visionCompletionUnconfirmed =>
      _pendingRemote == HorarioOcrStage.vision;

  void ensureCurrent() {
    if (_invalidated case final failure?) throw failure;
    if (!isSessionCurrent()) throw HorarioOcrFailure.sessionChanged;
  }

  void remoteDispatched(HorarioOcrStage stage) {
    ensureCurrent();
    _pendingRemote = stage;
  }

  void remoteCompleted() => _pendingRemote = null;

  void invalidateSession() => _invalidate(HorarioOcrFailure.sessionChanged);

  void _invalidate(HorarioOcrFailure failure) {
    if (_invalidated != null) return;
    _invalidated = failure;
    onInvalidated(failure);
  }

  Future<T> wait<T>(
    HorarioOcrStage stage,
    Duration limit,
    Future<T> Function() operation,
  ) async {
    ensureCurrent();
    final timer = Timer(limit, () {
      final deadlineStage =
          stage == HorarioOcrStage.vision && _pendingRemote == null
          ? HorarioOcrStage.authentication
          : stage;
      _invalidate(
        HorarioOcrFailure.deadline(
          deadlineStage,
          retryable: !remoteCompletionUnconfirmed,
        ),
      );
    });
    try {
      final result = await HorarioOcrFailure.at<T>(stage, operation);
      if (_pendingRemote == stage) remoteCompleted();
      return result;
    } on HorarioOcrFailure catch (error) {
      if (identical(error, HorarioOcrFailure.truncated) ||
          identical(error, HorarioOcrFailure.visionRejected)) {
        remoteCompleted();
      }
      rethrow;
    } finally {
      timer.cancel();
    }
  }
}

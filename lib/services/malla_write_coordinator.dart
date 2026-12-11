import 'package:flutter/foundation.dart';

import '../models/malla_import_review.dart';

enum MallaWritePhase { running, unverified, uncertain }

typedef MallaWriteKey = ({String project, String uid, String mallaId});

class MallaWriteOperation {
  MallaWriteOperation._(this.key, this.validateRead);

  final MallaWriteKey key;
  final void Function(MallaImportReview)? validateRead;
  MallaWritePhase phase = MallaWritePhase.running;
}

/// Process-local operation tracking. Observing a snapshot cannot prove that a
/// request lost in transport has finished. That requires a remote operation ID
/// and transactional status, including across restarts and devices.
class MallaWriteCoordinator extends ChangeNotifier {
  static final shared = MallaWriteCoordinator();

  final _operations = <MallaWriteKey, MallaWriteOperation>{};
  final _revisions = <MallaWriteKey, int>{};
  final _reads = Expando<int>();
  int _clock = 0;

  int get readStamp => _clock;

  MallaWriteOperation? operationFor(MallaWriteKey key) =>
      _operations[key] ??
      _operations[(project: key.project, uid: key.uid, mallaId: '')];

  MallaWriteOperation begin(
    MallaWriteKey key, {
    void Function(MallaImportReview)? validateRead,
  }) {
    if (operationFor(key) != null ||
        (key.mallaId.isEmpty &&
            _operations.keys.any(
              (other) => other.project == key.project && other.uid == key.uid,
            ))) {
      throw StateError(
        'Hay una operación de malla pendiente. Consulta el estado antes de editar.',
      );
    }
    final operation = MallaWriteOperation._(key, validateRead);
    _operations[key] = operation;
    notifyListeners();
    return operation;
  }

  void finish(MallaWriteOperation operation, {MallaImportReview? verified}) {
    if (!identical(_operations[operation.key], operation) ||
        operation.phase != MallaWritePhase.running) {
      return;
    }
    if (verified != null) {
      _revisions[operation.key] = ++_clock;
      stampRead(verified, _clock);
    }
    _operations.remove(operation.key);
    notifyListeners();
  }

  void defer(MallaWriteOperation operation, MallaWritePhase phase) {
    if (!identical(_operations[operation.key], operation)) return;
    operation.phase = phase;
    _revisions[operation.key] = ++_clock;
    notifyListeners();
  }

  void stampRead(MallaImportReview review, int stamp) => _reads[review] = stamp;

  bool requiresRefresh(MallaWriteKey key, MallaImportReview review) =>
      (_reads[review] ?? 0) < (_revisions[key] ?? 0);

  void reconcile(
    MallaWriteOperation observed,
    MallaImportReview read,
    int stamp,
  ) {
    if (observed.phase != MallaWritePhase.unverified ||
        !identical(_operations[observed.key], observed) ||
        read.malla.id != observed.key.mallaId ||
        (_revisions[observed.key] ?? 0) > stamp) {
      return;
    }
    observed.validateRead?.call(read);
    _operations.remove(observed.key);
    notifyListeners();
  }
}

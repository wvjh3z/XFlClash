import 'dart:io';

import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;

class XbProfilePreparationFailure implements Exception {
  const XbProfilePreparationFailure(this.cause, this.cleanupError);
  final Object cause;
  final Object cleanupError;
  @override
  String toString() => 'Profile staging failed; temporary cleanup also failed';
}

/// Cleanup and ROLLBACK can fail after the original storage error. Only
/// classify the primary failure here; never use this to authorize a replay.
bool profileStorageFull(Object error) {
  while (true) {
    if (error is DriftRemoteException) {
      error = error.remoteCause;
    } else if (error is CouldNotRollBackException) {
      error = error.cause;
    } else if (error is XbProfilePreparationFailure) {
      error = error.cause;
    } else if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      return Platform.isWindows ? code == 112 || code == 39 : code == 28;
    } else {
      return error is SqliteException && error.resultCode == 13;
    }
  }
}

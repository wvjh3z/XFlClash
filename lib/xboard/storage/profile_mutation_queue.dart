import 'dart:async';

/// An ID reserved after the stop scan is neither failed nor confirmed.
class ProfileStopResults {
  final confirmed = <int>{};
  final failures = <int, (Object, StackTrace)>{};
}

typedef ProfileSessionCleanup = ({
  Future<ProfileStopResults>? stop,
  Future<void> cleanup,
});

/// Shared by all subscription-service generations using one index database.
/// Only local persistence is serialized; network/decryption stays outside.
class ProfileMutationQueue {
  final _tails = <(String, String), Future<void>>{};
  final _pending = <(String, String), int>{};
  final _cleanups = <(String, String), Future<void>>{};
  final _ending = <(String, String), ProfileSessionCleanup>{};

  Future<void>? cleanupFor(String flavor, String owner) => _cleanups[(flavor, owner)];

  /// An older writer holds the lane. It may await the immediate stop only,
  /// never the disk cleanup queued behind itself.
  Future<ProfileStopResults>? stopFor(String flavor, String owner) =>
      _ending[(flavor, owner)]?.stop;

  ProfileSessionCleanup runSessionCleanup(
    String flavor,
    String owner, {
    required Future<ProfileStopResults> Function() deactivate,
    required Future<void> Function(ProfileStopResults) clear,
  }) {
    final key = (flavor, owner);
    // Keep a single stop decision across provider replacements until the
    // cleanup leaves the lane, including when either operation fails.
    return _ending.putIfAbsent(key, () {
      final stop = isBusy(flavor, owner) ? deactivate() : null;
      final cleanup = runCleanup(flavor, owner, () async {
        try {
          final results = await stop;
          await clear(results ?? ProfileStopResults());
        } finally {
          _ending.remove(key);
        }
      });
      return (stop: stop, cleanup: cleanup);
    });
  }

  /// Visible to all service generations from enqueue until the destructive
  /// operation settles. The caller still receives the original cleanup error.
  Future<void> runCleanup(String flavor, String owner, Future<void> Function() action) {
    final key = (flavor, owner);
    final result = run(flavor, owner, action);
    final settled = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _cleanups[key] = settled;
    unawaited(settled.then((_) {
      if (identical(_cleanups[key], settled)) _cleanups.remove(key);
    }));
    return result;
  }

  int pendingFor(String flavor, String owner) => _pending[(flavor, owner)] ?? 0;

  bool isBusy(String flavor, String owner) => _tails.containsKey((flavor, owner));

  Future<T> run<T>(String flavor, String owner, Future<T> Function() action) {
    final key = (flavor, owner);
    final previous = _tails[key];
    final released = Completer<void>();
    _tails[key] = released.future;
    _pending[key] = (_pending[key] ?? 0) + 1;
    Future<T> perform() async {
      try {
        if (previous != null) await previous;
        return await action();
      } finally {
        // A failed operation must release the lane without poisoning successors.
        final remaining = _pending[key]! - 1;
        if (remaining == 0) {
          _pending.remove(key);
        } else {
          _pending[key] = remaining;
        }
        released.complete();
        if (identical(_tails[key], released.future)) unawaited(_tails.remove(key));
      }
    }
    return perform();
  }
}

import 'dart:async';

/// A timeout ends a caller's wait, not the underlying Android operation.
/// Keep that operation until it really settles; never dispatch a second one
/// while the first may still affect the tunnel.
class VpnNativeOperation {
  Future<void>? _pending;

  bool get pending => _pending != null;

  Future<void> run(Future<void> Function() start, {required Duration timeout}) {
    var operation = _pending;
    if (operation == null) {
      final result = Completer<void>();
      operation = _pending = result.future;
      unawaited(
        Future<void>.sync(start).then<void>(
          (_) {
            _pending = null;
            result.complete();
          },
          onError: (Object error, StackTrace trace) {
            _pending = null;
            result.completeError(error, trace);
          },
        ),
      );
    }
    return operation.timeout(timeout);
  }
}

/// Evidence for one verified tunnel, not for a provider or future connection.
class VpnConnectionStamp {
  const VpnConnectionStamp(this.revision, this.generation);

  final int revision;
  final int generation;

  bool matches({
    required int revision,
    required int generation,
    required bool connected,
    required bool vpnRequested,
  }) =>
      vpnRequested &&
      connected &&
      this.revision == revision &&
      this.generation == generation;
}

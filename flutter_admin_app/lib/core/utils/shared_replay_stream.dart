import 'dart:async';

/// One underlying subscription shared by every listener, with the
/// latest value replayed to new listeners (v2.7.231, hang/delay
/// refinement).
///
/// Why: the all-khata and quick-khata streams each attached their
/// own `onValue` listener on the WHOLE `customer_khata` node per
/// subscriber — dashboard inputs, latest-closing, customers screen,
/// batch sheet, POS picker each re-downloaded and re-parsed every
/// ledger entry on every khata change, on the UI isolate. That is
/// the hang after a khata save and the delay opening screens.
///
/// Contract, mirroring IncrementalCollection:
/// - The source factory runs once, on first listen; every listener
///   shares that one subscription (one download, one parse).
/// - Once a value has landed, a new listener replays it at once —
///   screens/sheets open with data, no round-trip wait.
/// - Before the first value, a listener waits: replaying nothing as
///   an empty list would present "no data" as a fact.
/// - Errors forward to current listeners; the last good value stays
///   replayable and the subscription stays alive.
/// - When the last listener leaves, the subscription detaches after
///   [detachGrace] (screen flips don't thrash re-downloads) and the
///   cached value is dropped, so a later listener can never replay
///   state from before a detach (deletions while detached produce
///   no event to repair it).
class SharedReplayStream<T> {
  SharedReplayStream(
    Stream<T> Function() sourceFactory, {
    this.detachGrace = const Duration(seconds: 5),
  }) : _sourceFactory = sourceFactory;

  final Stream<T> Function() _sourceFactory;
  final Duration detachGrace;

  final StreamController<T> _updates = StreamController<T>.broadcast();
  StreamSubscription<T>? _sub;
  Timer? _detachTimer;
  T? _latest;
  bool _hasValue = false;
  int _listeners = 0;

  /// Whether a value has landed and is replayable. Test/diagnostic.
  bool get hasValue => _hasValue;

  void _ensureSubscribed() {
    _detachTimer?.cancel();
    _detachTimer = null;
    if (_sub != null) return;
    _sub = _sourceFactory().listen(
      (value) {
        _latest = value;
        _hasValue = true;
        if (!_updates.isClosed) _updates.add(value);
      },
      onError: (Object e, StackTrace st) {
        if (!_updates.isClosed) _updates.addError(e, st);
      },
    );
  }

  void _detach() {
    _sub?.cancel();
    _sub = null;
    _latest = null;
    _hasValue = false;
  }

  /// Detach now and drop the cached value (namespace rebind: a
  /// discarded instance must never serve stale-namespace data).
  void dispose() {
    _detachTimer?.cancel();
    _detachTimer = null;
    _detach();
  }

  Stream<T> get stream {
    _ensureSubscribed();
    return _SharedReplayView<T>(this);
  }

  /// One listener's attach: replay (when a value landed) + live
  /// updates. Called per listen by [_SharedReplayView], so the SAME
  /// stream instance can be listened to, cancelled and listened to
  /// again (v2.7.235: a stored single-subscription instance threw
  /// "Bad state: Stream has already been listened to" when a lazy
  /// list disposed and recreated its StreamBuilder).
  StreamSubscription<T> _listen(
    void Function(T)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    late StreamController<T> controller;
    StreamSubscription<T>? sub;
    controller = StreamController<T>(
      onListen: () {
        _listeners++;
        _ensureSubscribed();
        if (_hasValue) controller.add(_latest as T);
        sub = _updates.stream.listen(
          controller.add,
          onError: controller.addError,
        );
      },
      onCancel: () {
        _listeners--;
        sub?.cancel();
        if (_listeners <= 0) {
          _detachTimer?.cancel();
          _detachTimer = Timer(detachGrace, _detach);
        }
      },
    );
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

/// Broadcast-with-replay view of a [SharedReplayStream]: every listen
/// gets its own replay + live subscription, so one stored instance
/// survives StreamBuilder dispose/recreate cycles and can serve
/// several simultaneous listeners (v2.7.235).
class _SharedReplayView<T> extends Stream<T> {
  _SharedReplayView(this._shared);

  final SharedReplayStream<T> _shared;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _shared._listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
}

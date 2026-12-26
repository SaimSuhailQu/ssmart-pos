import 'dart:async';

import 'package:firebase_database/firebase_database.dart';

/// Why this file exists (Oct 2026, downloads blew past the 10 GB free tier):
///
/// An `onValue` listener re-downloads the ENTIRE node on EVERY change, to
/// EVERY subscriber. One khata entry changed meant the whole customers node
/// re-downloaded to every customers StreamBuilder on every device. With
/// several builders per screen and several devices, a 33 MB database turned
/// into 10.47 GB of downloads in one month.
///
/// Child events (`onChildAdded/Changed/Removed`) download only the child
/// that changed. This file converts a whole-collection `onValue` stream into
/// a shared, incremental one:
///
/// - ONE Firebase subscription per collection, shared by all UI listeners
///   (the vendors screen alone had four simultaneous purchase-order
///   subscriptions; now it has one).
/// - After a change, only the changed child crosses the wire; the emitted
///   list is rebuilt from local state.
/// - New listeners replay the current list immediately instead of
///   re-downloading it — but only once the first sync landed. Before
///   that, a listener waits for the first real emission: the pre-sync
///   state is empty, and replaying it would present "no data" as a
///   fact (v2.7.86 billing flash).
/// - When the last listener leaves, the subscription detaches after a
///   short grace period (so flipping between two screens that share a
///   collection does not thrash attach/detach and re-download).
///
/// What this does NOT do: the first sight of a collection still downloads
/// it in full — that is unavoidable, the data has to arrive once. The
/// saving is everything after that: changes cost one child, not the node.
///
/// `IncrementalState` is pure and unit-tested; `IncrementalCollection` is
/// the thin Firebase glue around it.

typedef CollectionParser<T> = T Function(
    String key, Map<dynamic, dynamic> value);
typedef CollectionDecorator<T> = T Function(String key, T item);

/// One child event on a collection node: the child's key and decoded
/// value. The production adapter maps a Firebase `DatabaseEvent` to
/// this at the subscription boundary; tests construct it directly, so
/// the collection state machine is unit-testable without Firebase.
class ChildCollectionEvent {
  const ChildCollectionEvent(this.key, this.value);

  /// Null keys are ignored by the collection (same as before: a
  /// keyless event carries no addressable child).
  final String? key;
  final dynamic value;
}

/// Source of the three child-event streams for one collection node.
/// Production: [_DatabaseReferenceSource] wrapping a
/// `DatabaseReference`. Tests: a fake with controllable controllers.
abstract class ChildEventSource {
  Stream<ChildCollectionEvent> get onChildAdded;
  Stream<ChildCollectionEvent> get onChildChanged;
  Stream<ChildCollectionEvent> get onChildRemoved;

  /// Node path, for error logging only.
  String get path;
}

class _DatabaseReferenceSource implements ChildEventSource {
  _DatabaseReferenceSource(this._ref);

  final DatabaseReference _ref;

  @override
  Stream<ChildCollectionEvent> get onChildAdded => _ref.onChildAdded
      .map((e) => ChildCollectionEvent(e.snapshot.key, e.snapshot.value));

  @override
  Stream<ChildCollectionEvent> get onChildChanged =>
      _ref.onChildChanged.map(
          (e) => ChildCollectionEvent(e.snapshot.key, e.snapshot.value));

  @override
  Stream<ChildCollectionEvent> get onChildRemoved => _ref.onChildRemoved
      .map((e) => ChildCollectionEvent(e.snapshot.key, e.snapshot.value));

  @override
  String get path => _ref.path;
}

/// Pure per-collection state: keyed items, upsert/remove, sorted snapshot.
/// No Firebase types here, so tests drive it directly.
class IncrementalState<T> {
  IncrementalState({
    required this.parse,
    required this.compare,
    this.decorate,
  });

  final CollectionParser<T> parse;
  final int Function(T a, T b) compare;
  final CollectionDecorator<T>? decorate;

  final Map<String, T> _items = {};

  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;

  /// Insert or replace one child. Returns true when the state changed.
  /// Unparseable children are skipped (and logged), like the old streams
  /// skipped unparseable rows instead of failing the whole list.
  bool applyAddedOrChanged(String key, dynamic value) {
    if (value is! Map) {
      if (value == null) return applyRemoved(key);
      return false;
    }
    try {
      final parsed = parse(key, Map<dynamic, dynamic>.from(value));
      final old = _items[key];
      _items[key] = parsed;
      return !identical(old, parsed);
    } catch (e) {
      print('IncrementalState: skipping unparseable child $key: $e');
      return false;
    }
  }

  /// Remove one child. Returns true when something was actually removed.
  bool applyRemoved(String key) => _items.remove(key) != null;

  /// Snapshot of the current state: decorated (if a decorator is set),
  /// then sorted. A fresh list every time, like the old streams built.
  List<T> snapshot() {
    final items = decorate == null
        ? _items.values.toList()
        : _items.entries.map((e) => decorate!(e.key, e.value)).toList();
    items.sort(compare);
    return items;
  }

  /// True when [other] holds exactly the same keys bound to the same
  /// (identical) item instances. Used to detect a state change that landed
  /// between a replay and a live subscription.
  bool sameStateAs(Map<String, T> other) {
    if (_items.length != other.length) return false;
    for (final key in _items.keys) {
      if (!other.containsKey(key)) return false;
      if (!identical(_items[key], other[key])) return false;
    }
    return true;
  }

  /// A shallow copy of the keyed items, for same-state comparisons.
  Map<String, T> copyItems() => Map<String, T>.of(_items);

  /// Drop all state. Required on detach: children deleted while detached
  /// produce no event on re-attach, so kept state would show ghosts.
  void clear() => _items.clear();
}

/// Firebase glue: child-event subscriptions + shared broadcast + replay.
///
/// One instance per collection, owned by FirebaseService. Callers use
/// [stream]; every caller shares the same underlying subscription.
///
/// [source] is a test seam: production callers pass [ref] and the
/// collection wraps it in a [_DatabaseReferenceSource]; tests pass a
/// fake [ChildEventSource] instead. Exactly one of the two is required.
class IncrementalCollection<T> {
  IncrementalCollection({
    DatabaseReference? ref,
    ChildEventSource? source,
    required CollectionParser<T> parse,
    required int Function(T a, T b) compare,
    CollectionDecorator<T>? decorate,
    this.quietTimeout = const Duration(milliseconds: 1500),
    this.emitDebounce = const Duration(milliseconds: 100),
    this.detachGrace = const Duration(seconds: 5),
  })  : assert(ref != null || source != null,
            'IncrementalCollection needs a DatabaseReference or a ChildEventSource'),
        _source = source ?? _DatabaseReferenceSource(ref!),
        _state = IncrementalState<T>(
          parse: parse,
          compare: compare,
          decorate: decorate,
        );

  final ChildEventSource _source;
  final IncrementalState<T> _state;

  /// How long to wait for a first child event before treating the node as
  /// empty. Child listeners have no "initial load complete" signal, so an
  /// empty node would otherwise never emit. Slow networks can beat this
  /// timer; the stream self-corrects on the next event, but a `.first`
  /// caller may see an empty list in that edge case.
  final Duration quietTimeout;

  /// Coalesces bursts (initial load, bulk writes) into few emissions.
  /// Live single changes surface at most this late — imperceptible here.
  final Duration emitDebounce;

  /// Grace period after the last listener leaves before detaching, so
  /// quick screen flips do not re-download the collection.
  final Duration detachGrace;

  final StreamController<List<T>> _updates =
      StreamController<List<T>>.broadcast();

  StreamSubscription<ChildCollectionEvent>? _subAdded;
  StreamSubscription<ChildCollectionEvent>? _subChanged;
  StreamSubscription<ChildCollectionEvent>? _subRemoved;
  Timer? _quietTimer;
  Timer? _emitTimer;
  Timer? _detachTimer;

  bool _attached = false;
  bool _ready = false;
  bool _emitPending = false;
  int _listeners = 0;

  /// Current snapshot (sorted, decorated). Cheap to call; used for replay.
  List<T> get current => _state.snapshot();

  /// Re-emit the current snapshot, even though no child event fired.
  /// Needed when the emitted items depend on something OUTSIDE this
  /// collection's node: the customers collection decorates each model
  /// from the in-memory khata balance cache, so a khata write changes
  /// what the snapshot shows without any customers child event. Without
  /// this, a fresh ledger entry never moves the displayed card balance
  /// until the customers node itself changes. Debounced like any other
  /// emission, so bursts coalesce; a no-op when nobody listens yet
  /// (the next listener replays from current state anyway).
  void refresh() {
    if (!_ready) return;
    _scheduleEmit();
  }

  /// Overwrite one child with a value read fresh from the server, then
  /// re-emit. Used after a stalled write (2026-12-10, v2.7.147): the
  /// child-event stream carries locally-applied (pending) writes, so
  /// after a stall the card can show a bill/payment the server never
  /// got — the Laal card showed a Rs. 500 payment the server lacked.
  /// A server re-read is the truth; this pushes it into the displayed
  /// list so the card and the header totals match the server. No-op
  /// before the collection is ready (the initial load delivers the
  /// server value then). A later server ack or revert event for the
  /// same child still applies on top, so this never fights the stream.
  void applyServerValue(String key, dynamic value) {
    if (!_ready) return;
    if (_state.applyAddedOrChanged(key, value)) _scheduleEmit();
  }

  void _ensureAttached() {
    if (_attached) {
      _detachTimer?.cancel();
      _detachTimer = null;
      return;
    }
    _attached = true;
    _ready = false;
    _subAdded = _source.onChildAdded.listen(_onAdded, onError: _onError);
    _subChanged =
        _source.onChildChanged.listen(_onChanged, onError: _onError);
    _subRemoved =
        _source.onChildRemoved.listen(_onRemoved, onError: _onError);
    _quietTimer = Timer(quietTimeout, () {
      if (!_ready) {
        _ready = true;
        _scheduleEmit();
      }
    });
  }

  void _onAdded(ChildCollectionEvent event) => _applyEvent(event);
  void _onChanged(ChildCollectionEvent event) => _applyEvent(event);

  void _onRemoved(ChildCollectionEvent event) {
    final key = event.key;
    if (key == null) return;
    if (_state.applyRemoved(key)) _markChanged();
  }

  void _applyEvent(ChildCollectionEvent event) {
    final key = event.key;
    if (key == null) return;
    if (_state.applyAddedOrChanged(key, event.value)) {
      _markChanged();
    }
  }

  void _onError(Object error) {
    print('IncrementalCollection error on ${_source.path}: $error');
    // Keep serving the last-known state; do not close the stream.
    // Before ready, nothing is emitted for the error itself: the
    // quiet timer still fires and emits the (possibly empty) state,
    // so a listener is never left hanging on a dead node.
    if (_ready) _scheduleEmit();
  }

  void _markChanged() {
    if (!_ready) {
      _ready = true;
      _quietTimer?.cancel();
      _quietTimer = null;
    }
    _scheduleEmit();
  }

  void _scheduleEmit() {
    if (_emitPending || !_ready) return;
    _emitPending = true;
    _emitTimer = Timer(emitDebounce, () {
      _emitPending = false;
      if (!_updates.isClosed) _updates.add(_state.snapshot());
    });
  }

  void _detach() {
    _subAdded?.cancel();
    _subChanged?.cancel();
    _subRemoved?.cancel();
    _subAdded = null;
    _subChanged = null;
    _subRemoved = null;
    _quietTimer?.cancel();
    _emitTimer?.cancel();
    _quietTimer = null;
    _emitTimer = null;
    _attached = false;
    _ready = false;
    _emitPending = false;
    // State MUST be cleared: children deleted while detached produce no
    // event on re-attach, so kept state would show ghosts.
    _state.clear();
  }

  /// Detach NOW: cancel Firebase subscriptions and timers and drop
  /// state, so a discarded instance can never emit stale-namespace data
  /// again. Used when FirebaseService rebinds its collections to the
  /// other namespace (test mode enter/exit). The shared [_updates]
  /// controller is deliberately left open: listeners attached to a
  /// discarded instance drain away with their widgets, and closing it
  /// here would complete their streams mid-frame. The instance is
  /// unreachable after this, so the controller is collected with it.
  void dispose() {
    _detachTimer?.cancel();
    _detachTimer = null;
    _detach();
  }

  /// Shared stream for this collection. Every caller gets the same
  /// underlying Firebase subscription. Once the first sync landed
  /// ([_ready]), new callers replay the current list immediately, then
  /// follow live updates. Before the first sync, a new caller gets
  /// NOTHING until the first real emission: replaying the pre-sync
  /// empty snapshot would present "no data" as a fact (v2.7.86: the
  /// billing screen flashed "No products in catalog." on every open
  /// while the catalog was still downloading). The quiet timeout
  /// bounds the wait for genuinely empty nodes.
  Stream<List<T>> get stream {
    _ensureAttached();
    return _CollectionReplayStream<T>(this);
  }

  /// One listener's attach: replay (when ready) + live updates.
  /// Called per listen by [_CollectionReplayStream], so the SAME
  /// stream instance can be listened to, cancelled and listened to
  /// again (v2.7.235: the lazy dashboard ListView disposes the
  /// items-to-bring banner's StreamBuilder when it scrolls out of
  /// cache and recreates it on return; the stored single-subscription
  /// stream then threw "Bad state: Stream has already been listened
  /// to" and the error widget replaced the banner).
  StreamSubscription<List<T>> _listen(
    void Function(List<T>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _ensureAttached();
    final controller = StreamController<List<T>>();
    StreamSubscription<List<T>>? sub;
    controller.onListen = () {
      _listeners++;
      if (_ready) {
        final itemsBefore = _state.copyItems();
        controller.add(_state.snapshot());
        sub = _updates.stream.listen(
          controller.add,
          onError: controller.addError,
        );
        // Close the race: a change landing between the replay and the
        // live subscription is re-emitted from current state.
        if (!_state.sameStateAs(itemsBefore)) {
          controller.add(_state.snapshot());
        }
      } else {
        // No replay: the live subscription is attached synchronously
        // here, and every state change after it emits through the
        // debounced [_updates], so there is no window to close.
        sub = _updates.stream.listen(
          controller.add,
          onError: controller.addError,
        );
      }
    };
    controller.onCancel = () {
      // Bookkeeping is synchronous: the listener count drops and the
      // detach grace starts the moment the listener leaves, not after
      // the (unobservable) cancel future resolves. Cancelling the live
      // subscription stops delivery at once; its completion future
      // carries no state the detach decision needs.
      _listeners--;
      sub?.cancel();
      if (_listeners <= 0) {
        _detachTimer?.cancel();
        _detachTimer = Timer(detachGrace, _detach);
      }
    };
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

/// Broadcast-with-replay view of an [IncrementalCollection]: every
/// listen gets its own replay + live subscription, so one stored
/// instance survives StreamBuilder dispose/recreate cycles and can
/// serve several simultaneous listeners (v2.7.235).
class _CollectionReplayStream<T> extends Stream<List<T>> {
  _CollectionReplayStream(this._collection);

  final IncrementalCollection<T> _collection;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<List<T>> listen(
    void Function(List<T>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _collection._listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
}

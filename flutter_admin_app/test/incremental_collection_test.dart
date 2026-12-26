import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/incremental_collection.dart';

class _Item {
  _Item(this.key, this.value);
  final String key;
  final int value;
}

/// Fake child-event source: the three child streams are controllable
/// broadcast controllers, so tests drive the collection state machine
/// without Firebase.
class _FakeSource implements ChildEventSource {
  final _added = StreamController<ChildCollectionEvent>.broadcast();
  final _changed = StreamController<ChildCollectionEvent>.broadcast();
  final _removed = StreamController<ChildCollectionEvent>.broadcast();

  @override
  Stream<ChildCollectionEvent> get onChildAdded => _added.stream;

  @override
  Stream<ChildCollectionEvent> get onChildChanged => _changed.stream;

  @override
  Stream<ChildCollectionEvent> get onChildRemoved => _removed.stream;

  @override
  String get path => 'test/items';

  void emitAdded(String key, Map<String, dynamic> value) =>
      _added.add(ChildCollectionEvent(key, value));

  void emitChanged(String key, Map<String, dynamic> value) =>
      _changed.add(ChildCollectionEvent(key, value));

  void emitRemoved(String key) =>
      _removed.add(ChildCollectionEvent(key, null));

  void emitError(Object error) => _added.addError(error);
}

IncrementalCollection<_Item> _collection(
  _FakeSource source, {
  Duration quietTimeout = const Duration(milliseconds: 50),
  Duration emitDebounce = const Duration(milliseconds: 10),
  Duration detachGrace = const Duration(milliseconds: 100),
}) {
  return IncrementalCollection<_Item>(
    source: source,
    parse: (key, value) => _Item(key, (value['v'] as num).toInt()),
    compare: (a, b) => a.value.compareTo(b.value),
    quietTimeout: quietTimeout,
    emitDebounce: emitDebounce,
    detachGrace: detachGrace,
  );
}

List<String> _keys(List<_Item> items) => items.map((i) => i.key).toList();

void main() {
  group('IncrementalCollection stream (v2.7.86)', () {
    test('listener before ready gets no empty replay; first real emission arrives',
        () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        final sub = col.stream.listen((list) => seen.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, isEmpty);
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a']
        ]);
        sub.cancel();
      });
    });

    test('empty node emits one empty list at the quiet timeout (no hang)',
        () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        final sub = col.stream.listen((list) => seen.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 40));
        expect(seen, isEmpty);
        // Quiet timeout (50ms) + emit debounce (10ms).
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [isEmpty]);
        sub.cancel();
      });
    });

    test('listener after ready replays current state immediately', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final first = <List<String>>[];
        final sub1 = col.stream.listen((list) => first.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(first, [
          ['a']
        ]);
        final second = <List<String>>[];
        final sub2 = col.stream.listen((list) => second.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 5));
        expect(second, [
          ['a']
        ]);
        sub1.cancel();
        sub2.cancel();
      });
    });

    test('error before ready does not hang the listener; stream stays open',
        () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        var errors = 0;
        final sub = col.stream.listen(
          (list) => seen.add(_keys(list)),
          onError: (_) => errors++,
        );
        source.emitError(Exception('permission denied'));
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, isEmpty);
        // Preserved _onError behavior: no error event is pushed to the
        // listener; the quiet timeout resolves the wait instead.
        expect(errors, 0);
        async.elapse(const Duration(milliseconds: 40));
        expect(seen, [isEmpty]);
        // The stream is still live: later children flow normally.
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          isEmpty,
          ['a']
        ]);
        sub.cancel();
      });
    });

    test('changed child updates the replayed state', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        final sub = col.stream.listen((list) => seen.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        source.emitAdded('b', {'v': 2});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a', 'b']
        ]);
        source.emitChanged('a', {'v': 9});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a', 'b'],
          ['b', 'a']
        ]);
        source.emitRemoved('b');
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a', 'b'],
          ['b', 'a'],
          ['a']
        ]);
        sub.cancel();
      });
    });

    test('detach grace keeps state warm; past grace the state is dropped',
        () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen1 = <List<String>>[];
        final sub1 = col.stream.listen((list) => seen1.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen1, [
          ['a']
        ]);
        // Screen closes; re-listen inside the grace period: still
        // attached, so the current state replays at once, no re-sync.
        sub1.cancel();
        async.elapse(const Duration(milliseconds: 50));
        final seen2 = <List<String>>[];
        final sub2 = col.stream.listen((list) => seen2.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 5));
        expect(seen2, [
          ['a']
        ]);
        // Past the grace period the collection detaches and drops
        // state: a new listener gets nothing until the next event,
        // and the old child does not resurface as a ghost.
        sub2.cancel();
        async.elapse(const Duration(milliseconds: 150));
        final seen3 = <List<String>>[];
        final sub3 = col.stream.listen((list) => seen3.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 30));
        expect(seen3, isEmpty);
        source.emitAdded('b', {'v': 2});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen3, [
          ['b']
        ]);
        sub3.cancel();
      });
    });

    test('a held subscription keeps the collection attached past the grace period',
        () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        // The warm-up holder: subscribes once and never cancels, so
        // the listener count never drops to zero.
        final holder = col.stream.listen((_) {});
        final seen = <List<String>>[];
        final ui = col.stream.listen((list) => seen.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a']
        ]);
        // Screen closes; only the holder remains. Far past the grace
        // period, the state is still warm: reopening replays at once.
        ui.cancel();
        async.elapse(const Duration(milliseconds: 500));
        final seen2 = <List<String>>[];
        final ui2 = col.stream.listen((list) => seen2.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 5));
        expect(seen2, [
          ['a']
        ]);
        ui2.cancel();
        holder.cancel();
      });
    });

    test('refresh() re-emits the current decorated state (v2.7.141)', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        final sub = col.stream.listen((list) => seen.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a']
        ]);
        // No child event happened — a cache-only change (a khata
        // balance moving) still has to reach the screen.
        col.refresh();
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, [
          ['a'],
          ['a']
        ]);
        sub.cancel();
      });
    });

    test('refresh() before ready is a no-op (v2.7.141)', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        final sub = col.stream.listen((list) => seen.add(_keys(list)));
        col.refresh();
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, isEmpty);
        sub.cancel();
      });
    });
  });

  group('applyServerValue (v2.7.147)', () {
    test('a server value overwrites the pending local value and re-emits',
        () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<int>>[];
        final sub = col.stream.listen(
            (list) => seen.add(list.map((i) => i.value).toList()));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen.last, [1]);
        // Server re-read says the value is 2: the pending local write
        // never landed, so the displayed value must move to server truth.
        col.applyServerValue('a', {'v': 2});
        async.elapse(const Duration(milliseconds: 30));
        expect(col.current.map((i) => i.value).toList(), [2]);
        expect(seen.last, [2]);
        // A later child event still applies on top of the server value.
        source.emitChanged('a', {'v': 3});
        async.elapse(const Duration(milliseconds: 30));
        expect(col.current.map((i) => i.value).toList(), [3]);
        sub.cancel();
      });
    });

    test('applyServerValue before ready is a no-op', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final seen = <List<String>>[];
        final sub = col.stream.listen((list) => seen.add(_keys(list)));
        col.applyServerValue('a', {'v': 9});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen, isEmpty);
        expect(col.current, isEmpty);
        sub.cancel();
      });
    });
  });

  group('stored stream instance relisten (v2.7.235)', () {
    // The dashboard stores ONE items-to-bring stream instance and
    // hands it to a StreamBuilder inside the lazy ListView. Scrolling
    // the banner out of cache disposes the builder (cancel); scrolling
    // back recreates it and listens to the SAME instance again. That
    // threw "Bad state: Stream has already been listened to" and the
    // error widget replaced the banner (user screenshot 2026-12-26).
    test('same instance: listen, cancel, listen again replays', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final stream = col.stream; // stored once, like the dashboard
        final seen1 = <List<String>>[];
        final sub1 = stream.listen((list) => seen1.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen1, [
          ['a']
        ]);
        sub1.cancel();
        async.elapse(const Duration(milliseconds: 50));
        final seen2 = <List<String>>[];
        final sub2 = stream.listen((list) => seen2.add(_keys(list)));
        async.elapse(const Duration(milliseconds: 5));
        expect(seen2, [
          ['a']
        ]);
        source.emitAdded('b', {'v': 2});
        async.elapse(const Duration(milliseconds: 30));
        expect(seen2.last, ['a', 'b']);
        sub2.cancel();
      });
    });

    test('same instance: two simultaneous listeners both served', () {
      fakeAsync((async) {
        final source = _FakeSource();
        final col = _collection(source);
        final stream = col.stream;
        final seenA = <List<String>>[];
        final seenB = <List<String>>[];
        final subA = stream.listen((list) => seenA.add(_keys(list)));
        final subB = stream.listen((list) => seenB.add(_keys(list)));
        source.emitAdded('a', {'v': 1});
        async.elapse(const Duration(milliseconds: 30));
        expect(seenA, [
          ['a']
        ]);
        expect(seenB, [
          ['a']
        ]);
        subA.cancel();
        subB.cancel();
      });
    });
  });
}

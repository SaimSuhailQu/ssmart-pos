/// Memoizes one computation keyed by the identity of its inputs.
///
/// A rebuild with the same input objects (same list instances, same
/// scalar key values) returns the cached result without recomputing;
/// any changed input recomputes. Key elements compare with `==`, which
/// is identity for lists (Dart lists do not override `==`) and value
/// equality for scalars, so callers pass list instances plus plain
/// day/hour bucket values.
///
/// Use where a build method recomputes an expensive pure derivation
/// from stream snapshots on every build: stream emissions replace the
/// changed list with a new instance (cache miss, correct recompute)
/// while unrelated rebuilds reuse the same instances (cache hit).
/// Single entry only — the last computation wins. Never retains more
/// than one result.
class IdentityMemo<T> {
  List<Object?>? _key;
  T? _value;

  T get(List<Object?> key, T Function() compute) {
    final cached = _key;
    if (cached != null && cached.length == key.length) {
      var same = true;
      for (var i = 0; i < key.length; i++) {
        if (cached[i] != key[i]) {
          same = false;
          break;
        }
      }
      if (same) return _value as T;
    }
    _key = List<Object?>.of(key);
    final computed = compute();
    _value = computed;
    return computed;
  }

  void invalidate() {
    _key = null;
    _value = null;
  }
}

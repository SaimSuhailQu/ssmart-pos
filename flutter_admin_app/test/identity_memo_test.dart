import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/identity_memo.dart';

/// The dashboard memo (v2.7.81): an unchanged snapshot identity
/// returns the cached derivation without recomputing; any changed
/// input recomputes once.
void main() {
  test('same key returns the cached value without recomputing', () {
    final memo = IdentityMemo<String>();
    final sales = <int>[1, 2, 3];
    final khata = <int>[4];
    var computes = 0;
    String compute() {
      computes++;
      return 'result';
    }

    final first = memo.get([sales, khata, 20261205, 20], compute);
    final second = memo.get([sales, khata, 20261205, 20], compute);
    expect(first, 'result');
    expect(second, 'result');
    expect(computes, 1);
    expect(identical(first, second), isTrue);
  });

  test('a new list instance recomputes', () {
    final memo = IdentityMemo<int>();
    var computes = 0;
    int compute() => ++computes;

    memo.get([
      <int>[1],
      20261205,
      20,
    ], compute);
    // Same CONTENTS, different instance: streams replace the list on
    // every emission, so identity must miss and recompute.
    memo.get([
      <int>[1],
      20261205,
      20,
    ], compute);
    expect(computes, 2);
  });

  test('a changed scalar key recomputes', () {
    final memo = IdentityMemo<int>();
    final sales = <int>[1];
    var computes = 0;
    int compute() => ++computes;

    memo.get([sales, 20261205, 20], compute);
    memo.get([sales, 20261205, 20], compute);
    expect(computes, 1);
    memo.get([sales, 20261205, 21], compute);
    expect(computes, 2);
    memo.get([sales, 20261206, 21], compute);
    expect(computes, 3);
  });

  test('invalidate forces a recompute', () {
    final memo = IdentityMemo<int>();
    final sales = <int>[1];
    var computes = 0;
    int compute() => ++computes;

    memo.get([sales], compute);
    memo.get([sales], compute);
    expect(computes, 1);
    memo.invalidate();
    memo.get([sales], compute);
    expect(computes, 2);
  });
}

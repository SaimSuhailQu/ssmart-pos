import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/checkout_tx.dart';

/// Checkout idempotency: attempt ids and the claim rule.
///
/// The claim rule is tested against an in-memory fake implementing
/// [CheckoutTxStore] with the same contract as the RTDB store
/// (first claim wins, later claims read the winner's sale id). The
/// RTDB transaction itself is exercised by the claim store's
/// integration path, not by this unit test; the rule — retry with
/// the same id returns the original sale, a new id starts a new
/// sale — lives in the caller and is proven here.

class _MemoryTxStore implements CheckoutTxStore {
  final claims = <String, String>{};
  var claimCalls = 0;

  @override
  Future<String?> claim(String clientTxId, String saleId) async {
    claimCalls++;
    final existing = claims[clientTxId];
    if (existing != null) return existing;
    claims[clientTxId] = saleId;
    return null;
  }
}

/// The decision the writer makes around a claim: returns the sale id
/// to use — the claimed id when a previous attempt already holds it,
/// the fresh id otherwise. Mirrors the branch in
/// `FirebaseService.processMobileSale`.
Future<String> _resolveSaleId(
  CheckoutTxStore store,
  String? clientTxId,
  String freshSaleId,
) async {
  if (!isClientTxId(clientTxId)) return freshSaleId;
  final existing = await store.claim(clientTxId!, freshSaleId);
  return existing ?? freshSaleId;
}

void main() {
  group('newClientTxId', () {
    test('mints unique UUID-shaped ids', () {
      final ids = {for (var i = 0; i < 200; i++) newClientTxId()};
      expect(ids.length, 200);
      for (final id in ids) {
        expect(isClientTxId(id), isTrue, reason: id);
        expect(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ).hasMatch(id),
          isTrue,
          reason: id,
        );
      }
    });
  });

  group('isClientTxId', () {
    test('accepts UUIDs and short safe ids', () {
      expect(isClientTxId(newClientTxId()), isTrue);
      expect(isClientTxId('attempt-1'), isTrue);
      expect(isClientTxId('a'), isTrue);
    });

    test('rejects empty, blank, over-long, and path-unsafe ids', () {
      expect(isClientTxId(null), isFalse);
      expect(isClientTxId(''), isFalse);
      expect(isClientTxId('   '), isFalse);
      expect(isClientTxId('x' * 129), isFalse);
      expect(isClientTxId('has space'), isFalse);
      expect(isClientTxId('tx/1'), isFalse);
      expect(isClientTxId('../escape'), isFalse);
      expect(isClientTxId('tx?id=1'), isFalse);
    });
  });

  group('claim rule', () {
    test('a retried submit with the same id resolves to the first sale', () async {
      final store = _MemoryTxStore();
      const txId = 'attempt-1';
      final first = await _resolveSaleId(store, txId, 'sale-100');
      final retry = await _resolveSaleId(store, txId, 'sale-101');
      expect(first, 'sale-100');
      expect(retry, 'sale-100');
      expect(store.claims, {'attempt-1': 'sale-100'});
    });

    test('a genuinely new checkout gets a new sale id', () async {
      final store = _MemoryTxStore();
      final first = await _resolveSaleId(store, 'attempt-1', 'sale-100');
      final second = await _resolveSaleId(store, 'attempt-2', 'sale-101');
      expect(first, 'sale-100');
      expect(second, 'sale-101');
    });

    test('no id means no claim: every submit is a new sale', () async {
      final store = _MemoryTxStore();
      final first = await _resolveSaleId(store, null, 'sale-100');
      final second = await _resolveSaleId(store, null, 'sale-101');
      final third = await _resolveSaleId(store, 'not an id!!', 'sale-102');
      expect(first, 'sale-100');
      expect(second, 'sale-101');
      expect(third, 'sale-102');
      expect(store.claimCalls, 0);
      expect(store.claims, isEmpty);
    });

    test('a claim whose sale never landed resolves retries to the claimed id', () async {
      // The first attempt claimed 'sale-100' but died before writing
      // it. A retry must finish under 'sale-100' — never mint a
      // second sale id for the same attempt.
      final store = _MemoryTxStore();
      await store.claim('attempt-1', 'sale-100');
      final retry = await _resolveSaleId(store, 'attempt-1', 'sale-101');
      expect(retry, 'sale-100');
    });
  });
}

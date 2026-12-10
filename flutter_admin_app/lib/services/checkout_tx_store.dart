import 'package:firebase_database/firebase_database.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/utils/checkout_tx.dart';

/// The Realtime Database claim store for checkout attempts: one node
/// per attempt id under `sale_tx/` holding the sale id that attempt
/// produced.
///
/// The claim runs as an RTDB transaction, so two writers racing the
/// same id serialize: exactly one commits (returns null — "proceed"),
/// the other aborts and reads the winner's sale id from the committed
/// snapshot (returns it — "return that sale"). A claim whose sale
/// never landed (the first attempt died between claim and write) still
/// aborts later retries, and the caller finishes the write under the
/// CLAIMED sale id, so a third retry finds exactly one sale.
///
/// The node lives under the DemoMode prefix like every other path
/// (see [FirebasePaths]), so test-mode checkouts never claim
/// production ids. The `sale_tx` node MUST be listed in the database
/// rules (see database.rules.json): checkout claims are denied with
/// permission-denied when the node is unlisted, and the sale is never
/// written. The gated owner-only rules file now lists it alongside
/// `cash_movements`; the live per-node rules need the same entry.
class RtdbCheckoutTxStore implements CheckoutTxStore {
  RtdbCheckoutTxStore(this._database);

  final FirebaseDatabase _database;

  @override
  Future<String?> claim(String clientTxId, String saleId) async {
    final ref = _database.ref(FirebasePaths.saleTxEntry(clientTxId));
    // Bounded (v2.7.152): an unbounded transaction here hung the whole
    // checkout. A timed-out claim may still have committed server-side —
    // the caller re-claims with the same id and reads the winner, so a
    // timeout can never produce a second sale.
    final result = await ref
        .runTransaction((current) {
          if (current != null) return Transaction.abort();
          return Transaction.success({
            'sale_id': saleId,
            'created_at': ServerValue.timestamp,
          });
        })
        .timeout(const Duration(seconds: 6));
    if (result.committed) return null;
    // Aborted: another claim already holds this id. The snapshot is
    // the existing claim; if it is unreadable, fail closed — the
    // caller surfaces the error instead of risking a second sale.
    final value = result.snapshot.value;
    if (value is Map) {
      final existing = value['sale_id']?.toString();
      if (existing != null && existing.isNotEmpty) return existing;
    }
    throw StateError(
      'Checkout claim $clientTxId exists but holds no sale id.',
    );
  }
}

/// Daily cash (drawer) computation — pure Dart, no Flutter imports.
///
/// The Daily Cash page is a COMPUTED view over the nodes the shop already
/// writes (sales, customer_khata, purchase_orders, expenses), plus one
/// small node for manual drawer corrections (`daily_cash_adjustments`).
/// The corrections node needs a line in `database.rules.json` (whitelist,
/// default deny) and a rules deploy before a correction can be SAVED;
/// reading the page works without it (no corrections, never a hang).
///
/// MONTHLY RESET: the running balance restarts at Rs. 0 on the 1st
/// of every month, automatically — pure computation, nothing is
/// written and nothing is deleted. The opening for any day counts
/// ONLY events and recorded closings dated from the 1st of that
/// calendar month through the previous day; the chain never crosses
/// a month boundary.
/// Per-day cash in/out figures are unchanged. History views apply
/// the same rule retroactively (a November day's opening counts
/// from Nov 1, not from all history).
///
/// Cash-flow rules (the shop's drawer logic):
/// - Cash sales ADD cash. Card / JazzCash / EasyPaisa / Bank Transfer sales
///   never touch the drawer. A 'Khata (Udhaar)' sale is credit: no cash
///   moves. Split payments count only their cash part.
/// - Khata PAYMENT (Wasool) with a cash payment method ADDS cash.
///   Khata LOAN (Udhaar) given in cash REMOVES cash.
/// - Vendor payments with a cash payment method REMOVE cash; bank/online
///   payments do not touch the drawer.
/// - 'Cash (Saved / Prev. Day)' (stored 'Cash (Previous Day)' / old
///   label 'Cash (Tomorrow)') is cash belonging to the previous day
///   for KHATA LEDGER entries only: a khata entry counts on its
///   timestamp day (v2.7.28, the shopkeeper's final rule — entered on
///   the 3rd with a 2nd timestamp, it counts on the 2nd). For vendor
///   payments, expenses and manual khata loans the same method is a
///   SAVED-cash outflow (v2.7.44): it deducts from the Cash Pool on
///   its ENTRY DATE and never shifts into day−1's todayCashOut, which
///   would inflate yesterday's sale. There is no day-shift left in
///   the outflow builders.
/// - Expenses are cash OUT of the drawer.
/// - Opening cash for a day = the RECORDED (counted) closing cash of the
///   latest earlier day IN THE SAME CALENDAR MONTH that has one, plus
///   the net cash of the days after it; when no earlier day in the
///   month has a counted closing, the opening is the net cash of every
///   earlier day in the month. The chain restarts at 0 on the 1st: a
///   counted closing from the prior month never opens the new month.
///   Closing cash = opening + today's net (the computed closing).
///   Tomorrow's opening cash = today's RECORDED closing cash when one
///   exists, else today's computed closing cash — so a vendor payment
///   made today automatically reduces tomorrow's cash unless today's
///   count, taken after the payment, supersedes it.
/// - A missing/legacy payment method counts as cash, matching the
///   historical default ('Cash') used by the sale, khata and vendor writers.
///
/// Online-flow rules (v2.7.31, superseding the v2.7.29 events-only
/// sum and the v2.7.25 anchor design): the same sources, bucketed
/// the other way. Online sales, khata Wasool received online, and
/// the online leg of split bills ADD to the online balance; vendor
/// payments, expenses, and khata Udhaar given online REMOVE from it.
/// Expected online = opening online + online in − online out. A
/// Daily Closing record holds ONLY that day's amounts (its
/// onlineAmount is that day's online take, a flow, never a
/// balance). The opening online for a day is the SUM over ALL
/// earlier days in the same month of each day's pool contribution:
/// a closed day contributes its typed take minus its online
/// outflows, an unclosed day its computed in minus its outflows
/// (v2.7.44 — the same rule as the cash pool; the v2.7.31 take-max
/// is the closed-day case of it, since the effective online in of a
/// closed day IS the larger of the typed take and the computed in).
/// Dec 1 opens at 0. Online events bucket to their timestamp day.
/// A khata entry, vendor payment, or expense is in exactly one
/// bucket: cash and online predicates are disjoint, and a
/// missing/legacy method is cash. Drawer corrections (adjustments)
/// have no method and stay cash-only.

import 'dart:math' as math;

import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// One drawer movement, already bucketed to its local calendar day by the
/// caller (see FirebaseService.getDailyCashStream, which uses
/// AppDateUtils.parseDateTime with the same UTC-to-local rule as the
/// sales date views).
class CashFlowEvent {
  final CashFlowKind kind;
  final DateTime day;
  final double amount;
  final String label;
  final String? detail;
  final DateTime? timestamp;

  /// True when this outflow was paid from saved / previous-day cash
  /// ('Cash (Saved / Prev. Day)', stored 'Cash (Previous Day)' /
  /// 'Cash (Tomorrow)'): it deducts from the Cash Pool on its ENTRY
  /// date and never from the entry day's drawer or its totalSale.
  /// Only vendor payments, expenses and manual khata loans carry it;
  /// khata Wasool with the saved method is a recovery and is NOT
  /// saved — it lands in the drawer on its timestamp day, exactly as
  /// before (the v2.7.28 khata-ledger day-1 attribution stands).
  final bool isSavedCash;

  /// True when a Wasool (khataReceived / onlineKhataReceived) event
  /// is for credit given TODAY (v2.7.97): it counts in the sale.
  /// False means the Wasool is for OLDER credit: it counts in
  /// previous cash (the Cash Pool / pile, v2.7.113), never in today's
  /// cash in — and it is subtracted when the unbilled sale is
  /// inferred. Set by the event builders ([buildCashFlowEvents] /
  /// [buildOnlineFlowEvents]) from the entry's `wasool_for` field
  /// or the read-time loan match; false for every other kind.
  final bool isSameDayWasool;

  /// The stored `daily_cash_adjustments` push-id behind this event, for
  /// [CashFlowKind.adjustment] events only. It lets the Daily Cash
  /// screen offer an audit-preserving Undo for exactly this correction:
  /// the undo posts an equal-and-opposite correction and never edits or
  /// deletes the original record. Null for every other kind.
  final String? adjustmentId;

  /// Which cash bucket this adjustment event targets, for
  /// [CashFlowKind.adjustment] events only (v2.7.200): the drawer or
  /// yesterday's saved cash. The list and the undo flow read it from
  /// here, never from a second lookup. Drawer for every other kind.
  final CorrectionBucket adjustmentBucket;

  const CashFlowEvent({
    required this.kind,
    required this.day,
    required this.amount,
    required this.label,
    this.detail,
    this.timestamp,
    this.isSavedCash = false,
    this.isSameDayWasool = false,
    this.adjustmentId,
    this.adjustmentBucket = CorrectionBucket.drawer,
  });
}

enum CashFlowKind {
  cashSale,
  khataReceived,
  khataLoan,
  vendorPayment,
  expense,

  /// Online-bucket counterparts of the cash kinds above: money that
  /// moves the ONLINE balance, never the drawer. They live in the
  /// separate online event list built by [buildOnlineFlowEvents] —
  /// never in the cash list [buildCashFlowEvents] emits — so the
  /// Daily Cash drawer view and the month totals (which read cash
  /// events only) are untouched. [isIn] covers the online in-kinds
  /// too, for the online net walk in [summarizeDailyCash].
  onlineSale,
  onlineKhataReceived,
  onlineKhataLoan,
  onlineVendorPayment,
  onlineExpense,

  /// A manual drawer correction, saved by the shopkeeper. The amount is
  /// SIGNED: positive adds cash to the drawer, negative removes it.
  /// Never treat it as a pure in/out kind — see summarizeDailyCash.
  adjustment,
}

extension CashFlowKindX on CashFlowKind {
  /// True for money coming INTO its bucket (drawer or online).
  /// Adjustments are signed and are deliberately neither: callers must
  /// look at the amount's sign.
  bool get isIn =>
      this == CashFlowKind.cashSale ||
      this == CashFlowKind.khataReceived ||
      this == CashFlowKind.onlineSale ||
      this == CashFlowKind.onlineKhataReceived;

  /// True for the online-bucket kinds: money moving the online
  /// balance, never the drawer.
  bool get isOnline =>
      this == CashFlowKind.onlineSale ||
      this == CashFlowKind.onlineKhataReceived ||
      this == CashFlowKind.onlineKhataLoan ||
      this == CashFlowKind.onlineVendorPayment ||
      this == CashFlowKind.onlineExpense;
}

/// Which cash bucket a manual correction targets (v2.7.200).
/// - [CorrectionBucket.drawer]: today's drawer — the counted cash for
///   the day. The behaviour every correction had before v2.7.200, and
///   what every legacy record (no `bucket` field) reads as.
/// - [CorrectionBucket.saved]: yesterday's saved cash (the pile /
///   previous saved cash). The correction moves the pile, never the
///   drawer; the closing total moves by the same amount either way.
///   Pile money is never in the counted drawer take, so a saved
///   correction can never enter the unbilled-sale inference — the
///   sale stays untouched by construction, not by convention.
enum CorrectionBucket { drawer, saved }

/// Parses the stored `bucket` field: 'saved' reads as saved, anything
/// else — including a missing field — reads as drawer, so legacy
/// records keep their old meaning and never change a figure.
CorrectionBucket correctionBucketFromStored(String? raw) =>
    raw?.trim().toLowerCase() == 'saved'
        ? CorrectionBucket.saved
        : CorrectionBucket.drawer;

/// Plain-words bucket label for the correction dialog, the confirm
/// screen and the corrections list. Lowercase it when it follows
/// 'to'/'from' in a sentence.
String correctionBucketLabel(CorrectionBucket bucket) => switch (bucket) {
      CorrectionBucket.drawer => 'Drawer',
      CorrectionBucket.saved => "Yesterday's saved cash",
    };

/// Sentence form of the bucket label, for copy that follows 'to' or
/// 'from': 'the drawer' / "yesterday's saved cash". The display label
/// ([correctionBucketLabel]) has no article and is for lists; using it
/// in a sentence reads "to drawer", which is wrong.
String correctionBucketSentence(CorrectionBucket bucket) => switch (bucket) {
      CorrectionBucket.drawer => 'the drawer',
      CorrectionBucket.saved => "yesterday's saved cash",
    };

/// The confirm text for saving a correction (v2.7.200): names the
/// target bucket, the direction and the amount, so a saved-cash
/// correction can never be mistaken for a drawer one. Pure, so tests
/// can assert the copy per target without pumping the dialog.
/// [amountText] is the already-formatted amount (e.g. 'Rs. 1,200').
String correctionConfirmText({
  required bool added,
  required String amountText,
  required CorrectionBucket bucket,
  required String dayLabel,
  required String reason,
}) =>
    '${added ? 'Add' : 'Remove'} $amountText '
    '${added ? 'to' : 'from'} '
    '${correctionBucketSentence(bucket)} on '
    '$dayLabel.\n\n'
    'Reason: $reason\n\n'
    'The correction applies to this day and carries forward into every later day.';

/// One manual drawer correction, as stored under
/// `daily_cash_adjustments`. [amount] is signed: + adds cash, − removes.
/// [bucket] is which cash the correction targets (v2.7.200): drawer
/// (the default, and what every legacy record without the field
/// means) or yesterday's saved cash (the pile).
class DailyCashAdjustment {
  final String id;
  final double amount;
  final String reason;
  final String timestamp;
  final CorrectionBucket bucket;

  const DailyCashAdjustment({
    required this.id,
    required this.amount,
    required this.reason,
    required this.timestamp,
    this.bucket = CorrectionBucket.drawer,
  });

  factory DailyCashAdjustment.fromMap(String id, Map<dynamic, dynamic> json) {
    final raw = json['amount'];
    return DailyCashAdjustment(
      id: id,
      amount: raw is num
          ? raw.toDouble()
          : (double.tryParse(raw?.toString() ?? '') ?? 0.0),
      reason: json['reason']?.toString() ?? '',
      timestamp: json['timestamp']?.toString() ?? '',
      bucket: correctionBucketFromStored(json['bucket']?.toString()),
    );
  }
}

/// The equal-and-opposite correction that undoes one saved drawer
/// correction. It is a NEW record under `daily_cash_adjustments`, posted
/// for the same day as the original: the original is never edited or
/// deleted, so history always shows both. [amount] is always the
/// negation of the original's amount, and [bucket] is always the
/// original's bucket — an undo never moves the correction to the
/// other bucket.
class UndoDrawerCorrection {
  final DateTime day;
  final double amount;
  final String reason;
  final CorrectionBucket bucket;

  const UndoDrawerCorrection({
    required this.day,
    required this.amount,
    required this.reason,
    this.bucket = CorrectionBucket.drawer,
  });
}

/// The reason stored on an undo correction, so the undo is traceable to
/// the record it reverses in plain words.
String undoCorrectionReason(String originalReason) {
  final trimmed = originalReason.trim();
  return 'Undo of: ${trimmed.isEmpty ? 'Drawer correction' : trimmed}';
}

/// Builds the undo for a correction of [originalAmount] saved with
/// [originalReason] on [day]. Pure: the original's values are only read,
/// never changed, and the returned correction nets the pair to zero.
/// [originalBucket] defaults to drawer for callers that predate the
/// bucket (v2.7.200); the screen always passes the entry's bucket.
UndoDrawerCorrection undoCorrectionFor({
  required DateTime day,
  required double originalAmount,
  required String originalReason,
  CorrectionBucket originalBucket = CorrectionBucket.drawer,
}) =>
    UndoDrawerCorrection(
      day: day,
      amount: -originalAmount,
      reason: undoCorrectionReason(originalReason),
      bucket: originalBucket,
    );

/// A pool transfer or owner draw (Phase 2): money moving BETWEEN the
/// cash and online pools, or OUT of a pool to the owner. Stored under
/// `cash_movements` (same shape as `daily_cash_adjustments`: a push-id
/// node the phone writes and the desktop ingests). [amount] is always
/// positive; the direction comes from [kind] + [sourcePool].
///
/// - [deposit]: Cash → Online. Cash Pool −amount, Online Pool +amount.
///   (Cash taken to the bank / JazzCash account.)
/// - [withdrawal]: Online → Cash. Online Pool −amount, Cash Pool +amount.
/// - [ownerDraw]: money taken by the owner from [sourcePool] ('cash'
///   or 'online'). That pool −amount, the other untouched.
///
/// INVARIANT: a movement NEVER affects totalSale, extraCashSales or
/// extraOnlineSales. [DayAccounting] is built without movements and
/// [summarizeDailyCash] folds movement deltas into the carried-forward
/// balances only — after the day model is built, exactly like drawer
/// corrections. A movement is not a sale, not Wasool, not an expense.
enum CashMovementKind { deposit, withdrawal, ownerDraw }

/// Parses a stored movement kind: 'deposit', 'withdrawal',
/// 'owner_draw' / 'ownerDraw' / 'draw'. Null when unrecognised — the
/// caller skips the record instead of inventing a direction.
CashMovementKind? tryParseCashMovementKind(String? raw) {
  final v = (raw ?? '').trim().toLowerCase();
  if (v == 'deposit' || v == 'cash_to_online') return CashMovementKind.deposit;
  if (v == 'withdrawal' || v == 'online_to_cash') {
    return CashMovementKind.withdrawal;
  }
  if (v == 'owner_draw' || v == 'ownerdraw' || v == 'draw') {
    return CashMovementKind.ownerDraw;
  }
  return null;
}

class CashMovement {
  final String id;
  final CashMovementKind kind;

  /// Owner-draw source pool: 'cash' or 'online'. Meaningful only for
  /// [CashMovementKind.ownerDraw]; deposits always leave cash and
  /// withdrawals always leave online.
  final String sourcePool;
  final double amount;
  final String note;
  final String timestamp;

  /// Which cash the movement came out of (v2.7.96): 'today' or
  /// 'saved', recorded at entry time by the pool-transfer sheet.
  /// Null for movements recorded before v2.7.96 — legacy movements
  /// keep their pool booking and show no source label. The source is
  /// display only: it never re-buckets a movement (pool booking
  /// preserved), so Dec 7 figures are unchanged either way.
  final String? cashSource;

  const CashMovement({
    required this.id,
    required this.kind,
    required this.sourcePool,
    required this.amount,
    required this.note,
    required this.timestamp,
    this.cashSource,
  });

  /// Null when the stored kind is unrecognised, the amount is not
  /// positive, or the timestamp cannot be parsed — the stream skips
  /// such a record rather than guessing its direction.
  static CashMovement? tryFromMap(
    String id,
    Map<dynamic, dynamic> json,
  ) {
    final kind = tryParseCashMovementKind(json['kind']?.toString() ??
        json['type']?.toString());
    if (kind == null) return null;
    final raw = json['amount'];
    final amount = raw is num
        ? raw.toDouble()
        : (double.tryParse(raw?.toString() ?? '') ?? 0.0);
    if (amount <= 0) return null;
    final timestamp = json['timestamp']?.toString() ?? '';
    if (cashFlowDay(timestamp) == null) return null;
    final pool = (json['source_pool']?.toString() ??
            json['pool']?.toString() ??
            'cash')
        .trim()
        .toLowerCase();
    final rawSource = json['cash_source']?.toString().trim().toLowerCase();
    final cashSource =
        rawSource == 'today' || rawSource == 'saved' ? rawSource : null;
    return CashMovement(
      id: id,
      kind: kind,
      sourcePool: pool == 'online' ? 'online' : 'cash',
      amount: amount,
      note: json['note']?.toString() ?? json['reason']?.toString() ?? '',
      timestamp: timestamp,
      cashSource: cashSource,
    );
  }

  DateTime? get day => cashFlowDay(timestamp);

  /// The pool-transfer list suffix: "· Today's cash" /
  /// "· Yesterday's cash", empty for legacy movements with no source.
  String get cashSourceSuffix => switch (cashSource) {
        'today' => " · Today's cash",
        'saved' => " · Yesterday's cash",
        _ => '',
      };
}

/// Signed Cash Pool delta of a movement: negative when cash leaves
/// the drawer (deposit, cash owner draw), positive when cash arrives
/// (withdrawal), zero for an online owner draw.
double movementCashDelta(CashMovement m) {
  switch (m.kind) {
    case CashMovementKind.deposit:
      return -m.amount;
    case CashMovementKind.withdrawal:
      return m.amount;
    case CashMovementKind.ownerDraw:
      return m.sourcePool == 'cash' ? -m.amount : 0.0;
  }
}

/// Signed Online Pool delta of a movement: the mirror of
/// [movementCashDelta]. Zero for a cash owner draw.
double movementOnlineDelta(CashMovement m) {
  switch (m.kind) {
    case CashMovementKind.deposit:
      return m.amount;
    case CashMovementKind.withdrawal:
      return -m.amount;
    case CashMovementKind.ownerDraw:
      return m.sourcePool == 'online' ? -m.amount : 0.0;
  }
}

/// Plain-English direction label for a movement, for the Daily Cash
/// "Pool transfers" list.
String cashMovementDescription(CashMovement m) {
  switch (m.kind) {
    case CashMovementKind.deposit:
      return 'Cash → Online deposit';
    case CashMovementKind.withdrawal:
      return 'Online → Cash withdrawal';
    case CashMovementKind.ownerDraw:
      return m.sourcePool == 'online'
          ? 'Owner draw (online)'
          : 'Owner draw (cash)';
  }
}

/// Today's-cash deposits that count as OPERATING out (v2.7.97): a
/// Cash → Online deposit made from today's drawer cash is money
/// that left the drawer, so it enters the till check and the sale
/// exactly like a vendor payment. Deposits from saved cash, owner
/// draws and withdrawals never count. Legacy movements (recorded
/// before v2.7.96, no `cash_source`) count as today's cash: the
/// deposit left the drawer and the shop had no source recording
/// then. The correction-paired portion never counts: a deposit that
/// moves drawer-correction money (a re-baseline, not sales) is
/// capped by the day's positive corrections, so a correction and
/// its paired deposit net to zero in the sale — Dec 7: deposits
/// 9,390 − positive corrections 6,390 = 3,000; Dec 5: 4,150 −
/// 4,150 = 0.
double operatingDepositOut(
  List<CashMovement> movements,
  double positiveCorrections,
) {
  var deposits = 0.0;
  for (final m in movements) {
    if (m.kind != CashMovementKind.deposit) continue;
    if (m.cashSource == 'saved') continue;
    deposits += m.amount;
  }
  final paired =
      deposits < positiveCorrections ? deposits : positiveCorrections;
  return deposits - paired;
}

/// Positive drawer corrections for one day, from the adjustments
/// list: the cap behind [operatingDepositOut]. Only positive
/// amounts pair with a deposit (a re-baseline INTO the drawer);
/// negative corrections are cash removals and never pair. Only
/// DRAWER corrections count (v2.7.200): a saved-cash correction is
/// pile money that was never in the drawer, so a deposit out of the
/// drawer can never be moving it — counting it would wrongly keep
/// the deposit out of the sale. Legacy records read as drawer, so
/// their pairing is unchanged.
double positiveCorrectionsOnDay(
  List<DailyCashAdjustment> adjustments,
  DateTime day,
) {
  final dayKey = DateTime(day.year, day.month, day.day);
  var total = 0.0;
  for (final a in adjustments) {
    if (cashFlowDay(a.timestamp) != dayKey) continue;
    if (a.bucket != CorrectionBucket.drawer) continue;
    if (a.amount > 0) total += a.amount;
  }
  return total;
}

/// A refund outflow posted onto TODAY's ledger for a bill sold on an
/// already-closed previous day (Phase 2, item 3a). The refund is
/// dated the day the money is handed back — never the sale's day —
/// so the closed day's counted closing figures are never rewritten.
/// [paymentMethod] is the refunded leg's method ('Cash', 'Bank
/// Transfer', …): it decides the pool, exactly like a sale leg.
/// A khata/credit leg moves no pool money and is skipped by the pool
/// walk (see [refundMovesCash]/[refundMovesOnline]); the goods return
/// still restocks, and the credit itself is settled on the khata.
class SaleRefundOutflow {
  final String saleId;
  final double amount;
  final String paymentMethod;
  final String timestamp;
  final String note;

  const SaleRefundOutflow({
    required this.saleId,
    required this.amount,
    required this.paymentMethod,
    required this.timestamp,
    this.note = '',
  });

  DateTime? get day => cashFlowDay(timestamp);
}

/// Whether a refund outflow moves drawer cash (its leg was cash).
bool refundMovesCash(String? paymentMethod) =>
    isCashMethod(paymentMethod);

/// Whether a refund outflow moves the online balance (its leg was
/// online). Disjoint from [refundMovesCash]: no method is both.
bool refundMovesOnline(String? paymentMethod) =>
    isOnlineMethod(paymentMethod);

/// Whether refunding/voiding a bill sold on [saleDay] must post onto
/// TODAY's ledger: the sale day is strictly before [today] and that
/// day already has a usable Daily Closing record ([closedDays]).
/// Same-day refunds keep current behaviour (they are NOT
/// closed-day refunds); a prior day with no closing record is not
/// a closed day either.
bool closedDayRefundPostsToToday({
  required DateTime saleDay,
  required DateTime today,
  required Set<DateTime> closedDays,
}) {
  final s = DateTime(saleDay.year, saleDay.month, saleDay.day);
  final t = DateTime(today.year, today.month, today.day);
  if (!s.isBefore(t)) return false;
  return closedDays.contains(s);
}
/// Whether a stored `wasool_for` value means the Wasool is for
/// credit given TODAY ('today' / 'for_today' / 'for-today') — the
/// only Wasool that counts in today's sale (v2.7.97). Any other
/// value, including a missing field, means the Wasool is for OLDER
/// credit: it is excluded from the sale and only feeds the cash
/// inflow. Legacy entries (recorded before v2.7.97, no field) are
/// older by default; the read-time matcher
/// ([sameDayWasoolByKey]) can still prove one same-day when it
/// repays a same-day loan of the same customer and amount.
String? tryParseWasoolFor(dynamic raw) {
  final v = (raw ?? '').toString().trim().toLowerCase();
  if (v == 'today' || v == 'for_today' || v == 'for-today' || v == 'for today') {
    return 'today';
  }
  if (v == 'older' ||
      v == 'for_older' ||
      v == 'for-older' ||
      v == 'for older' ||
      v == 'old' ||
      v == 'previous') {
    return 'older';
  }
  return null;
}

/// [saleId] is set only for entries written by a sale (desktop rows carry
/// the sale id; phone sale entries carry none but are marked by their
/// 'Khata Bill #…' payment method instead — see [khataEntryMovesCash]).
class KhataCashEntry {
  final String customerId;
  final String key;
  final String type; // 'LOAN' (Udhaar) or 'PAYMENT' (Wasool)
  final double amount;
  final String paymentMethod;
  final String timestamp;
  final dynamic saleId;

  /// Display name for a name-only quick-khata ledger (`quick_name` on
  /// the entry); empty for normal customer ledgers, whose names come
  /// from the customers node instead.
  final String quickName;

  /// Which credit this Wasool repays (v2.7.97): 'today' when the
  /// shopkeeper marked it for credit given TODAY, 'older' when it is
  /// for previous days' credit, null when the entry predates the
  /// field (legacy — treated as 'older' unless the read-time
  /// matcher proves it same-day). Meaningful only for PAYMENT
  /// (Wasool) entries; null on LOAN entries.
  final String? wasoolFor;

  /// The entry's notes, '' when absent. Carried so source markers
  /// (e.g. 'Batch khata paste…', v2.7.204) can be recognised
  /// read-side — the batch-sale repair (.208) finds already-pasted
  /// udhaar entries by this marker, never by guessing.
  final String notes;

  const KhataCashEntry({
    required this.customerId,
    required this.key,
    required this.type,
    required this.amount,
    required this.paymentMethod,
    required this.timestamp,
    this.saleId,
    this.quickName = '',
    this.wasoolFor,
    this.notes = '',
  });

  bool get isPayment => type.toUpperCase() == 'PAYMENT';
}

/// The customer identity a wasool/loan match keys on: the ledger id
/// plus the quick-ledger display name, so a name-only quick ledger
/// matches its own entries and never a different customer's.
String _khataMatchKey(KhataCashEntry e) =>
    '${e.customerId}::${e.quickName.trim().toLowerCase()}';

/// Read-time Wasool classification for one day (v2.7.97): for every
/// PAYMENT (Wasool) entry on [day], whether it is for credit given
/// TODAY. An explicit `wasool_for` field wins. A legacy entry (no
/// field) counts as same-day ONLY when it repays a same-day MANUAL
/// cash loan — same customer, same day, same amount — each loan
/// consumed once, so one loan can never prove two repayments.
/// Everything unmatched is OLDER: it feeds the cash inflow but
/// never the sale. Sale-linked credit loans move no cash and never
/// match (they are goods, not money given). Returns entry key →
/// is-today, for the day's PAYMENT entries only.
Map<String, bool> sameDayWasoolByKey(
  List<KhataCashEntry> entries,
  DateTime day,
) {
  final dayKey = DateTime(day.year, day.month, day.day);
  final out = <String, bool>{};
  // Manual cash loans of the day, by customer + amount: the pool a
  // legacy Wasool can match against. Sale-linked loans move no cash
  // (khataEntryMovesCash false) and are not in the pool.
  final loans = <String, int>{};
  for (final e in entries) {
    if (e.isPayment) continue;
    if (cashFlowDay(e.timestamp) != dayKey) continue;
    if (!khataEntryMovesCash(
      type: e.type,
      paymentMethod: e.paymentMethod,
      saleId: e.saleId,
    ) &&
        !khataEntryMovesSavedCash(
          type: e.type,
          paymentMethod: e.paymentMethod,
          saleId: e.saleId,
        )) {
      continue;
    }
    final key = '${_khataMatchKey(e)}::${e.amount.toStringAsFixed(2)}';
    loans[key] = (loans[key] ?? 0) + 1;
  }
  for (final e in entries) {
    if (!e.isPayment) continue;
    if (cashFlowDay(e.timestamp) != dayKey) continue;
    if (e.wasoolFor == 'today') {
      out[e.key] = true;
      continue;
    }
    if (e.wasoolFor == 'older') {
      out[e.key] = false;
      continue;
    }
    final key = '${_khataMatchKey(e)}::${e.amount.toStringAsFixed(2)}';
    final remaining = loans[key] ?? 0;
    if (remaining > 0) {
      loans[key] = remaining - 1;
      out[e.key] = true;
    } else {
      out[e.key] = false;
    }
  }
  return out;
}

/// [sameDayWasoolByKey] across every day present in [entries]:
/// entry key → is-today. The event builders call this once and
/// look each Wasool entry up, instead of re-matching per entry.
Map<String, bool> wasoolTodayByKeyAllDays(List<KhataCashEntry> entries) {
  final out = <String, bool>{};
  final days = <DateTime>{};
  for (final e in entries) {
    final d = cashFlowDay(e.timestamp);
    if (d != null) days.add(d);
  }
  for (final d in days) {
    out.addAll(sameDayWasoolByKey(entries, d));
  }
  return out;
}

/// The computed drawer state for one day.
class DailyCashSummary {
  final DateTime day;
  final double openingCash;

  /// The online money the day opens with: the SUM over all earlier
  /// days in the same month, from the 1st, of [that day's take − that
  /// day's online outflows] (v2.7.31). The take is the larger of the
  /// day's typed closing onlineAmount and its computed online in —
  /// the typed split is the shopkeeper's own statement of the day's
  /// take and wins when the events undercount it. Zero on the 1st.
  /// It is NEVER added into [closingCash]/Expected: online money
  /// lives outside the drawer. [onlineClosing] (Expected online) is
  /// the online counterpart of [closingCash].
  final double openingOnline;
  final double cashSales;
  final int cashSaleCount;

  /// Today's cash in from Wasool: same-day Wasool ONLY (v2.7.113).
  /// Older Wasool counts in previous cash (the Cash Pool / pile) —
  /// see [khataReceivedOlder] — never in today's cash in, drawer
  /// cash or cash total. The two legs below sum to the day's TOTAL
  /// Wasool, not to this field.
  final double khataReceived;
  final int khataReceivedCount;

  /// The Wasool split for the day (v2.7.97): same-day Wasool is
  /// inside the unbilled sale; older Wasool is subtracted from it.
  /// The two legs always sum to the day's total Wasool
  /// ([khataReceived] + [khataReceivedOlder] /
  /// [onlineKhataReceived] + [onlineKhataReceivedOlder]). From the
  /// event flag set by the builders from the entry's `wasool_for`
  /// field or the read-time same-day-loan match; unproven Wasool is
  /// older.
  final double khataReceivedSameDay;
  final double khataReceivedOlder;
  final double onlineKhataReceivedSameDay;
  final double onlineKhataReceivedOlder;
  final double khataLoans;
  final int khataLoanCount;
  final double vendorPayments;
  final int vendorPaymentCount;
  final double expenses;
  final int expenseCount;
  final double adjustmentsIn;
  final int adjustmentInCount;
  final double adjustmentsOut;
  final int adjustmentOutCount;

  /// Today's YESTERDAY'S-SAVED-CASH corrections (v2.7.200): the
  /// saved-bucket half of the day's corrections. Pile money, never
  /// today's drawer — so they are NOT in [totalIn]/[totalOut], the
  /// day's cash-in card, or the sale (older Wasool is the precedent:
  /// previous cash rides the balance, never the day's in). They fold
  /// into [closingCashBalance] and [tomorrowOpeningCash] exactly like
  /// the drawer half, and into the pool chain via the same
  /// [adjustmentNetByDay] walk — a saved correction dated on a
  /// closed day rides on top of that day's take into every later
  /// opening, and on an unclosed day it is already inside the day's
  /// computed net. Drawer-only readers ([adjustmentsIn],
  /// [adjustmentsOut], the deposit cap) never see them.
  final double savedAdjustmentsIn;
  final int savedAdjustmentInCount;
  final double savedAdjustmentsOut;
  final int savedAdjustmentOutCount;

  /// Today's ONLINE movements (v2.7.25), from the separate online
  /// event list — see [buildOnlineFlowEvents]. Zero when the caller
  /// did not pass online events (the Daily Cash drawer view, which
  /// reads cash only). The card's ONLINE section reads these.
  final double onlineSales;
  final int onlineSaleCount;

  /// Today's online in from Wasool: same-day Wasool ONLY (v2.7.113),
  /// the mirror of [khataReceived]. Older online Wasool counts in
  /// previous cash (the online pool) — see
  /// [onlineKhataReceivedOlder] — never in today's online in.
  final double onlineKhataReceived;
  final int onlineKhataReceivedCount;
  final double onlineKhataLoans;
  final int onlineKhataLoanCount;
  final double onlineVendorPayments;
  final int onlineVendorPaymentCount;
  final double onlineExpenses;
  final int onlineExpenseCount;

  /// The shopkeeper's counted figure from a Daily Closing record, when one
  /// exists for this day. For THIS day it is comparison-only (see
  /// [countedDifference], the today-scoped till gap); for LATER days
  /// the day's typed take anchors the pool chain (see
  /// [summarizeDailyCash]): the cash counted at closing IS the
  /// closing cash tomorrow's pool opens from, minus that day's
  /// saved-cash outflows.
  final double? countedClosing;

  /// The unified day model (v2.7.44) for this day: unbilled sales
  /// recovered from the closing count, effective in, shortages and
  /// carried-forward balances. Built from the same events and takes
  /// as the fields above via [DayAccounting.fromParts], so the Daily
  /// Cash screen, the dashboard card and the detail sheet can never
  /// disagree. Defaults are zeroed so a manually constructed summary
  /// (the degrade fallback) still compiles; [summarizeDailyCash]
  /// always fills them. Drawer corrections are NOT part of the day
  /// model: they are count adjustments, folded into the balances
  /// ([closingCashBalance]/[closingOnlineBalance]) by
  /// [summarizeDailyCash] after the model is built.
  final bool hasClosingRecord;
  final double closingCashTake;
  final double closingOnlineTake;
  final double extraCashSales;
  final double extraOnlineSales;
  final double effectiveCashIn;
  final double effectiveOnlineIn;
  final double todayCashOut;
  final double savedCashOut;
  final double todayVendorPayments;
  final double todayExpenses;
  final double todayKhataLoans;

  /// The today's-cash deposits leg of [todayCashOut] (v2.7.97):
  /// Cash → Online deposits from today's drawer cash, net of the
  /// correction-paired portion. Display only — [todayCashOut]
  /// already includes it.
  final double todayDepositOut;
  final double savedVendorPayments;
  final double savedExpenses;
  final double savedKhataLoans;
  final int todayVendorPaymentCount;
  final int todayExpenseCount;
  final int todayKhataLoanCount;
  final int savedVendorPaymentCount;
  final int savedExpenseCount;
  final int savedKhataLoanCount;
  final double cashShortage;
  final double onlineShortage;
  final double expectedTillCash;
  final double expectedTillOnline;
  final double closingCashBalance;
  final double closingOnlineBalance;

  /// Phase 2 pool movements for this day (see [CashMovement]): the
  /// signed pool deltas, the count, and the day's movements, newest
  /// first. Movements fold into the carried-forward balances only —
  /// never into [DayAccounting], so totalSale is untouched.
  final double movementCashNet;
  final double movementOnlineNet;
  final int movementCount;
  final List<CashMovement> movementsToday;

  /// Phase 2 closed-day refund outflows posted onto this day (see
  /// [SaleRefundOutflow]): money handed back today for bills sold on
  /// already-closed days. They reduce the carried-forward balances
  /// and [totalOut], never the day model's till check or totalSale.
  final double refundCashOut;
  final int refundCashCount;
  final double refundOnlineOut;
  final int refundOnlineCount;
  final List<SaleRefundOutflow> refundsToday;

  /// Today's movements, newest first, for the detail list.
  final List<CashFlowEvent> todaysEvents;

  /// True when at least one earlier recorded day exists, i.e. the opening
  /// figure comes from the chain rather than from the start of records.
  final bool hasHistory;

  const DailyCashSummary({
    required this.day,
    required this.openingCash,
    this.openingOnline = 0.0,
    required this.cashSales,
    required this.cashSaleCount,
    required this.khataReceived,
    required this.khataReceivedCount,
    this.khataReceivedSameDay = 0.0,
    this.khataReceivedOlder = 0.0,
    this.onlineKhataReceivedSameDay = 0.0,
    this.onlineKhataReceivedOlder = 0.0,
    required this.khataLoans,
    required this.khataLoanCount,
    required this.vendorPayments,
    required this.vendorPaymentCount,
    required this.expenses,
    required this.expenseCount,
    required this.adjustmentsIn,
    required this.adjustmentInCount,
    required this.adjustmentsOut,
    required this.adjustmentOutCount,
    this.savedAdjustmentsIn = 0.0,
    this.savedAdjustmentInCount = 0,
    this.savedAdjustmentsOut = 0.0,
    this.savedAdjustmentOutCount = 0,
    this.onlineSales = 0.0,
    this.onlineSaleCount = 0,
    this.onlineKhataReceived = 0.0,
    this.onlineKhataReceivedCount = 0,
    this.onlineKhataLoans = 0.0,
    this.onlineKhataLoanCount = 0,
    this.onlineVendorPayments = 0.0,
    this.onlineVendorPaymentCount = 0,
    this.onlineExpenses = 0.0,
    this.onlineExpenseCount = 0,
    required this.countedClosing,
    required this.todaysEvents,
    required this.hasHistory,
    this.hasClosingRecord = false,
    this.closingCashTake = 0.0,
    this.closingOnlineTake = 0.0,
    this.extraCashSales = 0.0,
    this.extraOnlineSales = 0.0,
    this.effectiveCashIn = 0.0,
    this.effectiveOnlineIn = 0.0,
    this.todayCashOut = 0.0,
    this.savedCashOut = 0.0,
    this.todayVendorPayments = 0.0,
    this.todayExpenses = 0.0,
    this.todayKhataLoans = 0.0,
    this.todayDepositOut = 0.0,
    this.savedVendorPayments = 0.0,
    this.savedExpenses = 0.0,
    this.savedKhataLoans = 0.0,
    this.todayVendorPaymentCount = 0,
    this.todayExpenseCount = 0,
    this.todayKhataLoanCount = 0,
    this.savedVendorPaymentCount = 0,
    this.savedExpenseCount = 0,
    this.savedKhataLoanCount = 0,
    this.cashShortage = 0.0,
    this.onlineShortage = 0.0,
    this.expectedTillCash = 0.0,
    this.expectedTillOnline = 0.0,
    this.closingCashBalance = 0.0,
    this.closingOnlineBalance = 0.0,
    this.movementCashNet = 0.0,
    this.movementOnlineNet = 0.0,
    this.movementCount = 0,
    this.movementsToday = const [],
    this.refundCashOut = 0.0,
    this.refundCashCount = 0,
    this.refundOnlineOut = 0.0,
    this.refundOnlineCount = 0,
    this.refundsToday = const [],
  });

  double get totalIn => cashSales + khataReceived + adjustmentsIn;
  double get totalOut =>
      khataLoans + vendorPayments + expenses + adjustmentsOut + refundCashOut;
  double get net => totalIn - totalOut;

  /// The carried-forward cash balance: opening + effective in −
  /// today's + saved out. On a day with no closing record this is
  /// the computed closing (opening + net); on a closed day it
  /// includes the unbilled sales recovered from the count.
  double get closingCash => closingCashBalance;

  /// Effective cash sales: recorded cash bills plus the unbilled
  /// cash sales recovered from the closing count.
  double get effectiveCashSales => cashSales + extraCashSales;

  /// Effective online sales: recorded online bills plus the unbilled
  /// online sales recovered from the closing count.
  double get effectiveOnlineSales => onlineSales + extraOnlineSales;

  /// All cash outflows: today's drawer plus saved cash.
  double get cashOutTotal => todayCashOut + savedCashOut;

  /// Online counterparts of [totalIn]/[totalOut]/[net]/[closingCash]:
  /// Expected online = opening online + online in − online out. There
  /// is no counted online figure: online balances are not physically
  /// counted; the opening is the sum over earlier days of each day's
  /// take minus its online outflows (see [openingOnline]).
  double get onlineTotalIn => onlineSales + onlineKhataReceived;
  double get onlineTotalOut =>
      onlineKhataLoans + onlineVendorPayments + onlineExpenses;
  double get onlineNet => onlineTotalIn - onlineTotalOut;

  /// The carried-forward online balance: opening + effective online
  /// in − online out. On a day with no closing record this is the
  /// computed online closing (opening + online net).
  double get onlineClosing => closingOnlineBalance;

  /// Tomorrow's opening cash is the pool through today: the opening
  /// carried INTO this day plus the day's pool contribution (the
  /// counted take minus the day's saved-cash outflows, drawer
  /// corrections, movements and refunds) when a closing record
  /// exists, else the computed carried-forward balance — so a vendor
  /// payment made today automatically reduces tomorrow's cash unless
  /// today's count, taken after the payment, supersedes it. The
  /// opening term is load-bearing: without it the getter returned
  /// only the day's own contribution and dropped every earlier day's
  /// money from tomorrow's opening, disagreeing with both
  /// [closingCashBalance] and the pool chain in [summarizeDailyCash]
  /// (which sums contributions across days). Pool movements,
  /// closed-day refunds and drawer corrections posted today move the
  /// pools too, so they enter the closed-day figure the same way the
  /// pool chain does.
  DateTime get tomorrow => DateTime(day.year, day.month, day.day + 1);
  double get tomorrowOpeningCash => hasClosingRecord
      ? openingCash +
          closingCashTake -
          savedCashOut +
          (adjustmentsIn - adjustmentsOut) +
          (savedAdjustmentsIn - savedAdjustmentsOut) +
          movementCashNet -
          refundCashOut
      : closingCashBalance;

  /// The TODAY-SCOPED till gap: counted take minus what today's
  /// recorded flows say the till should hold (bills + OLDER Wasool
  /// − today's outflows on days before 2026-12-08; bills − today's
  /// outflows from that day on, because older Wasool cash goes
  /// straight to the pile and is never in the drawer, v2.7.115;
  /// same-day Wasool is inside the unbilled sale, v2.7.97).
  /// Positive = extra / unbilled cash sales; negative = short.
  /// Zero means the count matches the day. It is NEVER computed
  /// against opening + todayIn (that comparison made the fake
  /// −10,540). Null when no counted figure exists.
  double? get countedDifference => countedClosing == null
      ? null
      : countedClosing! - expectedTillCash;
}

/// The day the counted drawer stopped holding older Wasool cash
/// (v2.7.115, the shopkeeper's word 2026-12-08 23:49 PKT): from
/// 2026-12-08 older Wasool cash goes straight to the pile and is
/// never in the drawer, so the count-time inference must not
/// subtract it. Before that date the older Wasool cash WAS in the
/// drawer — Dec 7's subtraction is correct and its figures are
/// locked (sale 28,330, unbilled 21,650, closing 16,810) — so the
/// old math is kept for earlier days. The pile leg is never gated:
/// the money sits in previous cash either way.
final DateTime _olderWasoolLeavesDrawerOn = DateTime(2026, 12, 8);

/// Whether the counted drawer of [day] holds older Wasool cash.
/// True before 2026-12-08, false from that day on.
bool countedDrawerHoldsOlderWasool(DateTime day) =>
    DateTime(day.year, day.month, day.day)
        .isBefore(_olderWasoolLeavesDrawerOn);

/// The unrecorded hard-cash part of the counted drawer pile, before
/// clamping: counted minus recorded cash bills and OLDER Wasool,
/// plus TODAY's cash paid out (saved-cash outflows come from the
/// pool, not today's drawer, so they never enter it — see
/// [DayAccounting.extraCashSales]). Same-day Wasool is NOT
/// subtracted: it is inside the unbilled sale (v2.7.97). From
/// 2026-12-08 older Wasool is not subtracted either: it goes
/// straight to the pile and was never in the counted drawer
/// (v2.7.115). May be negative — cash left the drawer unrecorded.
/// Zero when no counted closing exists.
double drawerCashUnrecorded(DailyCashSummary s) {
  final counted = s.countedClosing;
  if (counted == null) return 0;
  final older =
      countedDrawerHoldsOlderWasool(s.day) ? s.khataReceivedOlder : 0.0;
  return counted - s.cashSales - older + s.todayCashOut;
}

/// The drawer extra that counts as sale: [drawerCashUnrecorded]
/// clamped at zero. Null when no counted closing exists — the card
/// hides the drawer row then. The Daily Closing card's caption shows
/// this same arithmetic, so the two can never disagree.
double? drawerCashExtra(DailyCashSummary s) {
  if (s.countedClosing == null) return null;
  final unrecorded = drawerCashUnrecorded(s);
  return unrecorded < 0 ? 0 : unrecorded;
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool _isBeforeDay(DateTime a, DateTime b) {
  if (a.year != b.year) return a.year < b.year;
  if (a.month != b.month) return a.month < b.month;
  return a.day < b.day;
}

/// Whether a payment-method string means drawer cash. Empty / missing
/// counts as cash: every writer defaults to 'Cash' and pre-method records
/// were all cash. 'Cash (Previous Day)' is drawer cash too — cash
/// belonging to the previous day (see [isPreviousDayCashMethod]).
bool isCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m.isEmpty || m == 'cash' || isPreviousDayCashMethod(method);
}

/// Whether a payment-method string is the previous-day cash method:
/// cash belonging to the PREVIOUS day ("kal", the day that went away).
/// Matches BOTH the old stored string 'Cash (Tomorrow)' and the
/// stored string 'Cash (Previous Day)' (case-insensitive, trimmed),
/// so existing records re-bucket without any data migration. The
/// DISPLAY string 'Cash (Saved / Prev. Day)' is also recognised:
/// it must never be stored, but if any writer ever stores it, the
/// record must still bucket as saved cash — never silently vanish
/// from every bucket, as an unrecognised method would.
///
/// Bucketing (v2.7.44): khata ledger entries with this method keep
/// their timestamp-day placement (the v2.7.28 day-1 attribution —
/// entered on the 3rd with a 2nd timestamp, it counts on the 2nd).
/// Vendor payments, expenses and manual khata loans with this method
/// are SAVED-cash outflows: they deduct from the Cash Pool ON THEIR
/// ENTRY DATE and never shift into day−1's todayCashOut (shifting
/// them would inflate yesterday's sale).
bool isPreviousDayCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m == 'cash (tomorrow)' ||
      m == 'cash (previous day)' ||
      m == 'cash (saved / prev. day)';
}

/// Display form of a payment-method string: both stored forms of the
/// saved-cash method ('Cash (Tomorrow)' and 'Cash (Previous Day)')
/// render as 'Cash (Saved / Prev. Day)' (v2.7.44). The stored value
/// is never rewritten — only recognition and display change, so no
/// data migration is needed.
String displayPaymentMethod(String method) {
  if (isPreviousDayCashMethod(method)) {
    return 'Cash (Saved / Prev. Day)';
  }
  return method;
}

/// Whether a payment method is explicitly NOT drawer cash (bank, wallet,
/// card, cheque) — as opposed to a credit/loan marker, which says nothing
/// about cash movement on its own.
bool _isExplicitNonCashMethod(String? method) => isOnlineMethod(method);

/// Whether a payment method means online money: bank, wallet, card,
/// cheque, or an explicit 'online' label. Disjoint from [isCashMethod]:
/// no method string is both, and an empty/missing method is cash, never
/// online (the historical default). 'JazzCash' is online-only here —
/// the Copy Note's dual cash+online bucket for it is a separate,
/// deliberately preserved display behavior and is NOT reused.
/// 'Cash (Previous Day)' (old label 'Cash (Tomorrow)') is cash, not
/// online: it counts on the previous day and never enters the online
/// bucket.
bool isOnlineMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m.contains('bank') ||
      m.contains('jazzcash') ||
      m.contains('easypaisa') ||
      m.contains('card') ||
      m.contains('cheque') ||
      m.contains('online');
}

/// Whether a khata ledger entry is credit FROM A SALE (goods sold on
/// credit) — the entry is the ledger side of a sale, not a standalone
/// cash loan. Recognised by ANY of:
/// - a linked sale id (`sale_id`, desktop rows),
/// - the 'Khata Bill #…' payment-method marker (phone sale entries),
/// - an entry key starting with 'khata_sale_' (the key embeds the sale
///   id; phone sale entries carry no `sale_id` field, so the key is
///   the only link they carry).
/// PAYMENT entries (wasool) are never sale-linked udhaar, linked or
/// not. Manual cash loans (no linked sale, no marker, no sale key)
/// are not sale-linked: they move drawer cash and are counted as
/// [CashFlowKind.khataLoan] by [buildCashFlowEvents] instead.
///
/// This predicate feeds ONLY the "of which Udhaar" classification
/// (dashboard). It never changes what moves cash or online: the event
/// builders keep deciding that with [khataEntryMovesCash]/
/// [khataEntryMovesOnline], which already return false for
/// sale-linked entries. Recognition is read-time only; no stored
/// record is rewritten, so entries written by older writers become
/// visible without any migration (v2.7.43 — general-items khata
/// entries whose only link is implicit must never be skipped).
bool isSaleLinkedKhataEntry(KhataCashEntry entry) {
  if (entry.isPayment) return false;
  final hasSale = entry.saleId != null &&
      entry.saleId.toString().isNotEmpty &&
      entry.saleId.toString() != '0';
  if (hasSale) return true;
  if (entry.paymentMethod.trim().toLowerCase().startsWith('khata bill')) {
    return true;
  }
  return entry.key.trim().toLowerCase().startsWith('khata_sale_');
}

/// Whether a khata ledger entry moves drawer cash, and therefore belongs
/// in Daily Cash for its day.
///
/// - Wasool (PAYMENT): only when the money came in as cash.
/// - Udhaar (LOAN): cash handed to the customer moves cash OUT — but
///   only for a manual cash loan. A loan created BY A SALE (goods on
///   credit) moves no cash: the sale itself is the record, and its
///   payment was credit, so it already contributes zero cash. Sale
///   loans are recognised by a linked sale id (desktop) or by the
///   'Khata Bill #…' method marker (phone). A manual loan stored with
///   the 'Credit / Loan' marker and no linked sale is a cash loan
///   taken by the customer, so it deducts from today's drawer.
bool khataEntryMovesCash({
  required String type,
  required String? paymentMethod,
  required dynamic saleId,
  String? notes,
}) {
  if (_isExplicitNonCashMethod(paymentMethod)) return false;
  final m = (paymentMethod ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  final isPayment = type.toUpperCase() == 'PAYMENT';
  if (isPayment) return isCashMethod(paymentMethod);
  final hasSale =
      saleId != null && saleId.toString().isNotEmpty && saleId.toString() != '0';
  if (hasSale) return false;
  if (m.isEmpty || m == 'cash' || m == 'credit / loan') return true;
  if ((notes ?? '').contains('Store POS Order #')) return false;
  return false;
}

/// Whether a khata ledger entry moves the ONLINE balance, and therefore
/// belongs in the online flow for its day. The exact mirror of
/// [khataEntryMovesCash] with the method test flipped:
/// - Wasool (PAYMENT): only when the money came in online.
/// - Udhaar (LOAN): only a manual loan handed over online (no linked
///   sale, no 'Khata Bill #…' marker, no 'Store POS Order #' note).
///   A loan stored with the 'Credit / Loan' marker says nothing about
///   the medium, so — as with cash — it is NOT online: it stays in the
///   cash bucket by the historical default. Sale-linked loans move no
///   money in either bucket.
bool khataEntryMovesOnline({
  required String type,
  required String? paymentMethod,
  required dynamic saleId,
  String? notes,
}) {
  final m = (paymentMethod ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  final hasSale =
      saleId != null && saleId.toString().isNotEmpty && saleId.toString() != '0';
  if (hasSale) return false;
  if ((notes ?? '').contains('Store POS Order #')) return false;
  return isOnlineMethod(paymentMethod);
}

/// Whether a khata ledger entry moves SAVED / previous-day cash out of
/// the Cash Pool: only a MANUAL loan (no linked sale, no 'Khata Bill'
/// marker) paid with the saved-cash method. Sale-linked credit loans
/// move no money in any bucket, and Wasool (PAYMENT) is a recovery —
/// it lands in the drawer on its timestamp day and is never saved
/// cash. Disjoint from [khataEntryMovesCash] and [khataEntryMovesOnline]:
/// no entry moves two buckets.
bool khataEntryMovesSavedCash({
  required String type,
  required String? paymentMethod,
  required dynamic saleId,
  String? notes,
}) {
  if (type.toUpperCase() == 'PAYMENT') return false;
  final m = (paymentMethod ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  final hasSale =
      saleId != null && saleId.toString().isNotEmpty && saleId.toString() != '0';
  if (hasSale) return false;
  if ((notes ?? '').contains('Store POS Order #')) return false;
  return isPreviousDayCashMethod(paymentMethod);
}

/// The drawer-cash part of a sale: split payments contribute only their
/// cash part; otherwise the whole total when the method is cash.
double cashFromSale(Sale sale) {
  final payments = sale.payments;
  if (payments != null && payments.isNotEmpty) {
    var cash = 0.0;
    for (final p in payments) {
      if (isCashMethod(p.method)) cash += p.amount;
    }
    return cash;
  }
  return isCashMethod(sale.paymentMethod) ? sale.total : 0.0;
}

/// The online part of a sale: split payments contribute only their
/// online legs; otherwise the whole total when the method is online.
/// Credit ('Khata (Udhaar)') sales contribute nothing to either bucket.
/// 'Cash (Previous Day)' legs (old label 'Cash (Tomorrow)') are cash, never online.
double onlineFromSale(Sale sale) {
  final payments = sale.payments;
  if (payments != null && payments.isNotEmpty) {
    var online = 0.0;
    for (final p in payments) {
      if (isOnlineMethod(p.method)) online += p.amount;
    }
    return online;
  }
  return isOnlineMethod(sale.paymentMethod) ? sale.total : 0.0;
}

/// Summarizes one day from the full event history. Events from earlier days
/// in the SAME calendar month build the opening chain; events from
/// later days are ignored, and events from earlier MONTHS never count:
/// the running balance restarts at 0 on the 1st of every month.
///
/// [allEvents] must be the CASH event list from [buildCashFlowEvents]
/// only: the kind dispatch below counts anything unrecognized as an
/// expense, so online events must never be mixed in — pass them
/// separately as [onlineEvents].
///
/// The opening chain is the POOL chain (v2.7.44): every earlier day
/// in the month contributes to the opening — a closed day
/// contributes its typed take minus its saved-cash outflows, an
/// unclosed day its computed net (events, saved outflows included).
/// The chain restarts at 0 on the 1st and never crosses a month
/// boundary. [countedClosing] (the target day's own display figure)
/// is taken from the closing records when not passed explicitly.
///
/// The online opening is the same pool rule for the online bucket:
/// a closed day contributes its typed online take minus its online
/// outflows, an unclosed day its computed online in minus its
/// outflows (the v2.7.31 take-max is the closed-day case of it).
/// Closing records hold only their own day's amounts, so no record
/// anchors or supersedes any earlier day. With no earlier days (the
/// 1st) the figures are 0. Callers that do not pass [onlineEvents]
/// get zero online figures: the online walk runs only when the event
/// list is provided, so the drawer view (cash only) is untouched.
///
/// The day's effective figures (unbilled sales, shortages,
/// carried-forward balances) come from the same [DayAccounting]
/// formula core the dashboard uses: [closingRecordsByDay] carries
/// the latest Daily Closing record per day (see
/// [latestClosingsByDay]); when it is absent, the legacy
/// [countedClosingsByDay]/[onlineClosingAmountsByDay] maps stand in
/// for the takes.
DailyCashSummary summarizeDailyCash(
  DateTime day,
  List<CashFlowEvent> allEvents, {
  double? countedClosing,
  Map<DateTime, double>? countedClosingsByDay,
  // The online event list from [buildOnlineFlowEvents], or null when
  // the caller does not need the online section (the Daily Cash
  // drawer view). Online nets feed the [DailyCashSummary.openingOnline]
  // walk and the day's online totals.
  List<CashFlowEvent>? onlineEvents,
  // The typed online take per day from the latest Daily Closing
  // record for that day ([onlineClosingAmountsByDay]). Consulted
  // only when [onlineEvents] is provided; see the opening-online
  // computation below.
  Map<DateTime, double>? onlineClosingAmountsByDay,
  // The latest Daily Closing record per day ([latestClosingsByDay]).
  // Preferred source for the typed takes; the legacy maps above are
  // the fallback when it is absent.
  Map<DateTime, DailyClosingModel>? closingRecordsByDay,
  // Phase 2 pool movements ([CashMovement]) and closed-day refund
  // outflows ([SaleRefundOutflow]). They fold into the pool chain
  // and the carried-forward balances ONLY — [DayAccounting] is built
  // without them, so totalSale / extra sales can never move. Empty
  // by default: callers that do not load them get the old figures.
  List<CashMovement> movements = const [],
  List<SaleRefundOutflow> refunds = const [],
}) {
  final dayStart = DateTime(day.year, day.month, day.day);
  final monthStart = DateTime(day.year, day.month, 1);
  var hasHistory = false;

  var cashSales = 0.0;
  var cashSaleCount = 0;
  var khataReceived = 0.0;
  var khataReceivedCount = 0;
  // The Wasool split (v2.7.97): same-day Wasool is inside the
  // unbilled sale; older Wasool is subtracted from it on days
  // before 2026-12-08 and never enters it from that day on — the
  // counted drawer no longer holds it (v2.7.115). From the event
  // flag the builders set from `wasool_for` or the read-time
  // same-day-loan match. The summary's [khataReceived] is the
  // same-day leg only (v2.7.113): older Wasool counts in previous
  // cash, never in today's cash in — so the same-day count is
  // tracked apart from the total count.
  var khataReceivedSameDay = 0.0;
  var khataReceivedSameDayCount = 0;
  var khataReceivedOlder = 0.0;
  var khataLoans = 0.0;
  var khataLoanCount = 0;
  var vendorPayments = 0.0;
  var vendorPaymentCount = 0;
  var expenses = 0.0;
  var expenseCount = 0;
  var adjustmentsIn = 0.0;
  var adjustmentInCount = 0;
  var adjustmentsOut = 0.0;
  var adjustmentOutCount = 0;
  // Saved-bucket corrections for today (v2.7.200): pile money, kept
  // apart from the drawer half above so no drawer-only reader (the
  // deposit cap, the cash-in card, totalIn) ever sees them.
  var savedAdjustmentsIn = 0.0;
  var savedAdjustmentInCount = 0;
  var savedAdjustmentsOut = 0.0;
  var savedAdjustmentOutCount = 0;
  var onlineSales = 0.0;
  var onlineSaleCount = 0;
  var onlineKhataReceived = 0.0;
  var onlineKhataReceivedCount = 0;
  var onlineKhataReceivedSameDay = 0.0;
  var onlineKhataReceivedSameDayCount = 0;
  var onlineKhataReceivedOlder = 0.0;
  var onlineKhataLoans = 0.0;
  var onlineKhataLoanCount = 0;
  var onlineVendorPayments = 0.0;
  var onlineVendorPaymentCount = 0;
  var onlineExpenses = 0.0;
  var onlineExpenseCount = 0;
  // Saved-cash splits for today, and saved outflows per earlier day
  // (for the pool chain): saved outflows deduct from the Cash Pool
  // on their entry date and never from the entry day's drawer.
  var todayVendorPayments = 0.0;
  var todayExpenses = 0.0;
  var todayKhataLoans = 0.0;
  var savedVendorPayments = 0.0;
  var savedExpenses = 0.0;
  var savedKhataLoans = 0.0;
  var todayVendorPaymentCount = 0;
  var todayExpenseCount = 0;
  var todayKhataLoanCount = 0;
  var savedVendorPaymentCount = 0;
  var savedExpenseCount = 0;
  var savedKhataLoanCount = 0;
  final savedOutByDay = <DateTime, double>{};
  // Older Wasool per earlier day (v2.7.117): from 2026-12-08 the
  // counted take never holds it (it goes straight to the pile,
  // v2.7.115), so the closed-day chain contribution below must add
  // it back — otherwise the money is in the day's closing balance
  // but vanishes from every later opening (Dec 8 closed 22,320 and
  // Dec 9 opened 16,220, 6,100 short).
  final olderWasoolCashByDay = <DateTime, double>{};
  // Net corrections per earlier day, for the pool chain: a
  // correction is a count adjustment recorded apart from the typed
  // take, so on a CLOSED day it must ride on top of the take exactly
  // like a movement or refund — the take anchors the day's sales,
  // not post-count corrections. Both buckets ride this one map
  // (v2.7.200): a drawer correction and a saved-cash correction move
  // the carried-forward balance by the same amount, so the chain
  // cannot tell them apart and must not. Unclosed days already carry
  // corrections inside netsByDay (signed amounts), so only the
  // closed-day branch reads this map; adding it there too would
  // double-count.
  final adjustmentNetByDay = <DateTime, double>{};
  final todays = <CashFlowEvent>[];

  double signed(CashFlowEvent e) =>
      e.kind == CashFlowKind.adjustment
          ? e.amount // signed as stored
          : (e.kind.isIn ? e.amount : -e.amount);

  // Net cash per earlier day in this month, for the opening chain.
  final netsByDay = <DateTime, double>{};
  for (final e in allEvents) {
    if (_isBeforeDay(e.day, dayStart)) {
      // The chain never crosses a month boundary: an event from an
      // earlier month never enters this month's opening — not even
      // one recorded late, after the new month began.
      if (_isBeforeDay(e.day, monthStart)) continue;
      hasHistory = true;
      final d = DateTime(e.day.year, e.day.month, e.day.day);
      netsByDay[d] = (netsByDay[d] ?? 0.0) + signed(e);
      if (e.kind == CashFlowKind.adjustment) {
        adjustmentNetByDay[d] =
            (adjustmentNetByDay[d] ?? 0.0) + e.amount;
      }
      if (e.kind == CashFlowKind.khataReceived && !e.isSameDayWasool) {
        olderWasoolCashByDay[d] =
            (olderWasoolCashByDay[d] ?? 0.0) + e.amount;
      }
      if (e.isSavedCash) {
        savedOutByDay[d] = (savedOutByDay[d] ?? 0.0) + e.amount;
      }
    } else if (_isSameDay(e.day, dayStart)) {
      todays.add(e);
      if (e.kind == CashFlowKind.cashSale) {
        cashSales += e.amount;
        cashSaleCount++;
      } else if (e.kind == CashFlowKind.khataReceived) {
        khataReceived += e.amount;
        khataReceivedCount++;
        if (e.isSameDayWasool) {
          khataReceivedSameDay += e.amount;
          khataReceivedSameDayCount++;
        } else {
          khataReceivedOlder += e.amount;
        }
      } else if (e.kind == CashFlowKind.khataLoan) {
        khataLoans += e.amount;
        khataLoanCount++;
      } else if (e.kind == CashFlowKind.vendorPayment) {
        vendorPayments += e.amount;
        vendorPaymentCount++;
      } else if (e.kind == CashFlowKind.adjustment) {
        // Split by bucket (v2.7.200): a saved correction moves the
        // pile, never the drawer — and never the day's cash-in card,
        // totalIn, or the deposit cap, which all stay drawer-only.
        if (e.adjustmentBucket == CorrectionBucket.saved) {
          if (e.amount >= 0) {
            savedAdjustmentsIn += e.amount;
            savedAdjustmentInCount++;
          } else {
            savedAdjustmentsOut += -e.amount;
            savedAdjustmentOutCount++;
          }
        } else {
          if (e.amount >= 0) {
            adjustmentsIn += e.amount;
            adjustmentInCount++;
          } else {
            adjustmentsOut += -e.amount;
            adjustmentOutCount++;
          }
        }
      } else {
        expenses += e.amount;
        expenseCount++;
      }
      // Today/saved split: the outflow rows show today's drawer
      // outflows apart from saved-cash outflows.
      if (e.isSavedCash) {
        if (e.kind == CashFlowKind.vendorPayment) {
          savedVendorPayments += e.amount;
          savedVendorPaymentCount++;
        } else if (e.kind == CashFlowKind.expense) {
          savedExpenses += e.amount;
          savedExpenseCount++;
        } else if (e.kind == CashFlowKind.khataLoan) {
          savedKhataLoans += e.amount;
          savedKhataLoanCount++;
        }
      } else {
        if (e.kind == CashFlowKind.vendorPayment) {
          todayVendorPayments += e.amount;
          todayVendorPaymentCount++;
        } else if (e.kind == CashFlowKind.expense) {
          todayExpenses += e.amount;
          todayExpenseCount++;
        } else if (e.kind == CashFlowKind.khataLoan) {
          todayKhataLoans += e.amount;
          todayKhataLoanCount++;
        }
      }
    }
  }

  // Online in/out per earlier day in this month, and today's online
  // totals: the same walk over the separate online event list. Only
  // online kinds are counted; anything else in the list is ignored,
  // so a mixed list can never leak cash figures into the online
  // section (and vice versa — the cash walk above never sees these).
  // Earlier days keep in and out separate: the opening computation
  // below needs each day's take and outflows apart.
  final onlineInByDay = <DateTime, double>{};
  final onlineOutByDay = <DateTime, double>{};
  for (final e in onlineEvents ?? const <CashFlowEvent>[]) {
    if (!e.kind.isOnline) continue;
    if (_isBeforeDay(e.day, dayStart)) {
      if (_isBeforeDay(e.day, monthStart)) continue;
      final d = DateTime(e.day.year, e.day.month, e.day.day);
      if (e.kind.isIn) {
        onlineInByDay[d] = (onlineInByDay[d] ?? 0.0) + e.amount;
      } else {
        onlineOutByDay[d] = (onlineOutByDay[d] ?? 0.0) + e.amount;
      }
    } else if (_isSameDay(e.day, dayStart)) {
      if (e.kind == CashFlowKind.onlineSale) {
        onlineSales += e.amount;
        onlineSaleCount++;
      } else if (e.kind == CashFlowKind.onlineKhataReceived) {
        onlineKhataReceived += e.amount;
        onlineKhataReceivedCount++;
        if (e.isSameDayWasool) {
          onlineKhataReceivedSameDay += e.amount;
          onlineKhataReceivedSameDayCount++;
        } else {
          onlineKhataReceivedOlder += e.amount;
        }
      } else if (e.kind == CashFlowKind.onlineKhataLoan) {
        onlineKhataLoans += e.amount;
        onlineKhataLoanCount++;
      } else if (e.kind == CashFlowKind.onlineVendorPayment) {
        onlineVendorPayments += e.amount;
        onlineVendorPaymentCount++;
      } else if (e.kind == CashFlowKind.onlineExpense) {
        onlineExpenses += e.amount;
        onlineExpenseCount++;
      }
    }
  }

  todays.sort((a, b) {
    final ta = a.timestamp;
    final tb = b.timestamp;
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return tb.compareTo(ta);
  });

  // Phase 2 pool deltas, per day: movements (signed per pool) and
  // closed-day refund outflows (cash/online amounts handed back).
  // Movements and refunds dated in an earlier month never enter
  // this month's chain, and later days are ignored — the same
  // month-boundary rule as the event walks above. Today's figures
  // are kept apart for the carried-forward balances below.
  final movementCashByDay = <DateTime, double>{};
  final movementOnlineByDay = <DateTime, double>{};
  final refundCashByDay = <DateTime, double>{};
  final refundOnlineByDay = <DateTime, double>{};
  final movementsToday = <CashMovement>[];
  final refundsToday = <SaleRefundOutflow>[];
  var movementCashNet = 0.0;
  var movementOnlineNet = 0.0;
  var refundCashOut = 0.0;
  var refundCashCount = 0;
  var refundOnlineOut = 0.0;
  var refundOnlineCount = 0;
  for (final m in movements) {
    final d = m.day;
    if (d == null || _isBeforeDay(d, monthStart)) continue;
    final cashDelta = movementCashDelta(m);
    final onlineDelta = movementOnlineDelta(m);
    if (_isSameDay(d, dayStart)) {
      movementsToday.add(m);
      movementCashNet += cashDelta;
      movementOnlineNet += onlineDelta;
    } else if (_isBeforeDay(d, dayStart)) {
      hasHistory = true;
      movementCashByDay[d] =
          (movementCashByDay[d] ?? 0.0) + cashDelta;
      movementOnlineByDay[d] =
          (movementOnlineByDay[d] ?? 0.0) + onlineDelta;
    }
  }
  for (final r in refunds) {
    final d = r.day;
    if (d == null || r.amount <= 0 || _isBeforeDay(d, monthStart)) {
      continue;
    }
    final movesCash = refundMovesCash(r.paymentMethod);
    final movesOnline = refundMovesOnline(r.paymentMethod);
    if (_isSameDay(d, dayStart)) {
      refundsToday.add(r);
      if (movesCash) {
        refundCashOut += r.amount;
        refundCashCount++;
      }
      if (movesOnline) {
        refundOnlineOut += r.amount;
        refundOnlineCount++;
      }
    } else if (_isBeforeDay(d, dayStart)) {
      hasHistory = true;
      if (movesCash) {
        refundCashByDay[d] = (refundCashByDay[d] ?? 0.0) + r.amount;
      }
      if (movesOnline) {
        refundOnlineByDay[d] = (refundOnlineByDay[d] ?? 0.0) + r.amount;
      }
    }
  }
  movementsToday.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  refundsToday.sort((a, b) => b.timestamp.compareTo(a.timestamp));

  // Typed takes per day: the latest Daily Closing record for the
  // day, via the records map when provided, else the legacy take
  // maps. A day is closed only when its record carries a usable
  // take (see closingTake); a zero record counts as no closing.
  final takesByDay = <DateTime, ({double cash, double online})>{};
  if (closingRecordsByDay != null) {
    for (final entry in closingRecordsByDay.entries) {
      final d = DateTime(entry.key.year, entry.key.month, entry.key.day);
      final take = closingTake(entry.value);
      if (take != null) takesByDay[d] = take;
    }
  } else {
    if (countedClosingsByDay != null) {
      for (final entry in countedClosingsByDay.entries) {
        final d = DateTime(entry.key.year, entry.key.month, entry.key.day);
        final prev = takesByDay[d];
        takesByDay[d] = (cash: entry.value, online: prev?.online ?? 0.0);
      }
    }
    if (onlineClosingAmountsByDay != null) {
      for (final entry in onlineClosingAmountsByDay.entries) {
        final d = DateTime(entry.key.year, entry.key.month, entry.key.day);
        final prev = takesByDay[d];
        takesByDay[d] = (cash: prev?.cash ?? 0.0, online: entry.value);
      }
    }
  }
  // An explicitly passed counted figure stands in as today's take
  // when no closing record exists for the day (legacy callers).
  if (countedClosing != null && !takesByDay.containsKey(dayStart)) {
    takesByDay[dayStart] = (cash: countedClosing, online: 0.0);
  }

  // The pool chain: every earlier day in this month contributes —
  // a closed day its typed take minus its saved-cash outflows plus
  // its net drawer corrections, an unclosed day its computed net
  // (which already carries its corrections, signed). An earlier
  // closing record is history even when the day has no events. Pool movements and
  // closed-day refunds dated on an earlier day move the pools
  // whether or not that day is closed: a typed take anchors the
  // day's SALES, not money moved after the count, so the deltas are
  // added on top of the take (never folded into it, never lost).
  var opening = 0.0;
  final poolDays = <DateTime>{
    ...netsByDay.keys,
    ...savedOutByDay.keys,
    ...adjustmentNetByDay.keys,
    ...movementCashByDay.keys,
    ...refundCashByDay.keys,
  };
  for (final entry in takesByDay.entries) {
    if (_isBeforeDay(entry.key, dayStart) &&
        !_isBeforeDay(entry.key, monthStart)) {
      poolDays.add(entry.key);
      hasHistory = true;
    }
  }
  for (final d in poolDays) {
    final take = takesByDay[d];
    final moveDelta = movementCashByDay[d] ?? 0.0;
    final refundDelta = refundCashByDay[d] ?? 0.0;
    if (take != null) {
      // Closed day: typed take, minus saved-cash outflows (pool
      // money, never drawer money), PLUS net corrections (they are
      // counted in this day's closing balance and would otherwise
      // vanish from every later opening), plus movement and refund
      // deltas on top. From 2026-12-08 the take never
      // holds older Wasool (v2.7.115: it goes straight to the pile),
      // so the day's older Wasool is added back here too — without
      // it the money is in the closing balance but vanishes from
      // every later opening (Dec 8 closed 22,320, Dec 9 opened
      // 16,220). Before that day the take held it, so nothing is
      // added back. The online chain needs no such term: the online
      // take still holds older online Wasool on every day.
      final olderWasoolInPile = countedDrawerHoldsOlderWasool(d)
          ? 0.0
          : (olderWasoolCashByDay[d] ?? 0.0);
      opening += take.cash -
          (savedOutByDay[d] ?? 0.0) +
          (adjustmentNetByDay[d] ?? 0.0) +
          moveDelta -
          refundDelta +
          olderWasoolInPile;
    } else {
      opening += (netsByDay[d] ?? 0.0) + moveDelta - refundDelta;
    }
  }

  // Opening online is the same pool rule for the online bucket: a
  // closed day contributes its typed online take minus its online
  // outflows, an unclosed day its computed online in minus its
  // outflows. The walk runs only when the caller provided the online
  // event list; without it the online figures stay zero (the drawer
  // view's contract). Movement and refund deltas enter the same way
  // as on the cash side, so a deposit made on an earlier day is
  // already in today's opening online.
  var openingOnline = 0.0;
  if (onlineEvents != null) {
    final days = <DateTime>{
      ...onlineInByDay.keys,
      ...onlineOutByDay.keys,
      ...takesByDay.keys,
      ...movementOnlineByDay.keys,
      ...refundOnlineByDay.keys,
    };
    for (final d in days) {
      if (!_isBeforeDay(d, dayStart) || _isBeforeDay(d, monthStart)) {
        continue;
      }
      final take = takesByDay[d];
      final moveDelta = movementOnlineByDay[d] ?? 0.0;
      final refundDelta = refundOnlineByDay[d] ?? 0.0;
      if (take != null) {
        openingOnline +=
            take.online - (onlineOutByDay[d] ?? 0.0) + moveDelta - refundDelta;
      } else {
        openingOnline += (onlineInByDay[d] ?? 0.0) -
            (onlineOutByDay[d] ?? 0.0) +
            moveDelta -
            refundDelta;
      }
    }
  }

  // Today's-cash deposits are operating out (v2.7.97): they leave
  // the drawer like a vendor payment. [adjustmentsIn] is the day's
  // positive drawer corrections — the cap that keeps a
  // correction-paired deposit out of the sale.
  final todayDepositOut =
      operatingDepositOut(movementsToday, adjustmentsIn);
  final todayCashOut = todayVendorPayments +
      todayExpenses +
      todayKhataLoans +
      todayDepositOut;
  final todaySavedCashOut =
      savedVendorPayments + savedExpenses + savedKhataLoans;
  final takeToday = takesByDay[dayStart];
  final accounting = DayAccounting.fromParts(
    day: dayStart,
    cashBills: cashSales,
    onlineBills: onlineSales,
    // Event lists carry no udhaar classification: the day model's
    // udhaar term is assembled by computeDayAccounting from the raw
    // nodes. It never affects the cash/online figures here.
    udhaarBills: 0.0,
    khataWasoolCash: khataReceived,
    khataWasoolOnline: onlineKhataReceived,
    khataWasoolSameDayCash: khataReceivedSameDay,
    khataWasoolOlderCash: khataReceivedOlder,
    khataWasoolSameDayOnline: onlineKhataReceivedSameDay,
    khataWasoolOlderOnline: onlineKhataReceivedOlder,
    todayCashOut: todayCashOut,
    savedCashOut: todaySavedCashOut,
    onlineOut: onlineKhataLoans + onlineVendorPayments + onlineExpenses,
    todayVendorPayments: todayVendorPayments,
    todayExpenses: todayExpenses,
    todayKhataLoans: todayKhataLoans,
    todayDepositOut: todayDepositOut,
    savedVendorPayments: savedVendorPayments,
    savedExpenses: savedExpenses,
    savedKhataLoans: savedKhataLoans,
    onlineVendorPayments: onlineVendorPayments,
    onlineExpenses: onlineExpenses,
    onlineKhataLoans: onlineKhataLoans,
    closingCash: takeToday?.cash,
    closingOnline: takeToday?.online,
    openingCash: opening,
    openingOnline: openingOnline,
  );

  return DailyCashSummary(
    day: dayStart,
    openingCash: opening,
    openingOnline: openingOnline,
    cashSales: cashSales,
    cashSaleCount: cashSaleCount,
    // Today's cash in is the same-day leg only (v2.7.113): the
    // older leg counts in previous cash and is carried by
    // [khataReceivedOlder] below. The fromParts call above still
    // receives the TOTAL Wasool, so the sale inference, the till
    // check and the carried-forward balances keep the full split.
    khataReceived: khataReceivedSameDay,
    khataReceivedCount: khataReceivedSameDayCount,
    khataReceivedSameDay: khataReceivedSameDay,
    khataReceivedOlder: khataReceivedOlder,
    onlineKhataReceivedSameDay: onlineKhataReceivedSameDay,
    onlineKhataReceivedOlder: onlineKhataReceivedOlder,
    khataLoans: khataLoans,
    khataLoanCount: khataLoanCount,
    vendorPayments: vendorPayments,
    vendorPaymentCount: vendorPaymentCount,
    expenses: expenses,
    expenseCount: expenseCount,
    adjustmentsIn: adjustmentsIn,
    adjustmentInCount: adjustmentInCount,
    adjustmentsOut: adjustmentsOut,
    adjustmentOutCount: adjustmentOutCount,
    savedAdjustmentsIn: savedAdjustmentsIn,
    savedAdjustmentInCount: savedAdjustmentInCount,
    savedAdjustmentsOut: savedAdjustmentsOut,
    savedAdjustmentOutCount: savedAdjustmentOutCount,
    onlineSales: onlineSales,
    onlineSaleCount: onlineSaleCount,
    onlineKhataReceived: onlineKhataReceivedSameDay,
    onlineKhataReceivedCount: onlineKhataReceivedSameDayCount,
    onlineKhataLoans: onlineKhataLoans,
    onlineKhataLoanCount: onlineKhataLoanCount,
    onlineVendorPayments: onlineVendorPayments,
    onlineVendorPaymentCount: onlineVendorPaymentCount,
    onlineExpenses: onlineExpenses,
    onlineExpenseCount: onlineExpenseCount,
    countedClosing: countedClosing ?? takeToday?.cash,
    todaysEvents: todays,
    hasHistory: hasHistory,
    hasClosingRecord: takeToday != null,
    closingCashTake: takeToday?.cash ?? 0.0,
    closingOnlineTake: takeToday?.online ?? 0.0,
    extraCashSales: accounting.extraCashSales,
    extraOnlineSales: accounting.extraOnlineSales,
    effectiveCashIn: accounting.effectiveCashIn,
    effectiveOnlineIn: accounting.effectiveOnlineIn,
    todayCashOut: todayCashOut,
    savedCashOut: todaySavedCashOut,
    todayVendorPayments: todayVendorPayments,
    todayExpenses: todayExpenses,
    todayKhataLoans: todayKhataLoans,
    todayDepositOut: todayDepositOut,
    savedVendorPayments: savedVendorPayments,
    savedExpenses: savedExpenses,
    savedKhataLoans: savedKhataLoans,
    todayVendorPaymentCount: todayVendorPaymentCount,
    todayExpenseCount: todayExpenseCount,
    todayKhataLoanCount: todayKhataLoanCount,
    savedVendorPaymentCount: savedVendorPaymentCount,
    savedExpenseCount: savedExpenseCount,
    savedKhataLoanCount: savedKhataLoanCount,
    cashShortage: accounting.cashShortage,
    onlineShortage: accounting.onlineShortage,
    expectedTillCash: accounting.expectedTillCash,
    expectedTillOnline: accounting.expectedTillOnline,
    // Drawer corrections are count adjustments, not flows: they move
    // the carried-forward balance but never the till check or the
    // pool identity. Saved-bucket corrections are the same kind of
    // movement on the pile (v2.7.200): they move the balance by the
    // same amount, never the till check, the sale, or the deposit
    // cap. Pool movements and closed-day refunds are the same kind
    // of post-model balance movement: they move the pools without
    // ever entering [DayAccounting], so totalSale and the
    // extra-sales recovery cannot move.
    closingCashBalance: accounting.closingCashBalance +
        adjustmentsIn -
        adjustmentsOut +
        savedAdjustmentsIn -
        savedAdjustmentsOut +
        movementCashNet -
        refundCashOut,
    closingOnlineBalance:
        accounting.closingOnlineBalance + movementOnlineNet - refundOnlineOut,
    movementCashNet: movementCashNet,
    movementOnlineNet: movementOnlineNet,
    movementCount: movementsToday.length,
    movementsToday: movementsToday,
    refundCashOut: refundCashOut,
    refundCashCount: refundCashCount,
    refundOnlineOut: refundOnlineOut,
    refundOnlineCount: refundOnlineCount,
    refundsToday: refundsToday,
  );
}

/// The recorded (counted) closing for every day that has one, keyed by
/// local calendar day. Latest Daily Closing record per day wins; the
/// figure is the record's cash amount when positive, else its total —
/// only when positive. This is the chain-anchor map for
/// [summarizeDailyCash]: a day's counted closing is the closing cash
/// the next day opens with.
/// The latest Daily Closing record per local calendar day: latest
/// timestamp wins, malformed date keys skipped. The ONE latest-record
/// rule — [countedClosingsByDay] and [latestClosingForDay] both read
/// it, so the card's Counted figure and its Cash/Online rows can
/// never be built from different records.
Map<DateTime, DailyClosingModel> latestClosingsByDay(
  List<DailyClosingModel> closings,
) {
  final latestByDay = <DateTime, DailyClosingModel>{};
  for (final c in closings) {
    final d = closingDateKeyDay(c.date);
    if (d == null) continue;
    final prev = latestByDay[d];
    if (prev == null || c.timestamp.compareTo(prev.timestamp) > 0) {
      latestByDay[d] = c;
    }
  }
  return latestByDay;
}

Map<DateTime, double> countedClosingsByDay(
  List<DailyClosingModel> closings,
) {
  final map = <DateTime, double>{};
  for (final entry in latestClosingsByDay(closings).entries) {
    final v =
        entry.value.cashAmount > 0 ? entry.value.cashAmount : entry.value.total;
    if (v > 0) map[entry.key] = v;
  }
  return map;
}

/// The typed online take per local calendar day from the latest Daily
/// Closing record for that day: latest timestamp wins, malformed date
/// keys skipped — the same latest-record rule as
/// [countedClosingsByDay]. A day is listed even when its onlineAmount
/// is 0: a typed 0 take still means "a record exists", and
/// max(0, computed in) is the computed in either way.
Map<DateTime, double> onlineClosingAmountsByDay(
  List<DailyClosingModel> closings,
) {
  final map = <DateTime, double>{};
  for (final entry in latestClosingsByDay(closings).entries) {
    map[entry.key] = entry.value.onlineAmount;
  }
  return map;
}

/// The latest Daily Closing record for [day], or null when none was
/// recorded that day. Same latest-record rule as
/// [countedClosingsByDay]: the Cash/Online rows read the SAME record
/// the Counted figure is built from.
DailyClosingModel? latestClosingForDay(
  List<DailyClosingModel> closings,
  DateTime day,
) {
  return latestClosingsByDay(closings)[DateTime(day.year, day.month, day.day)];
}

/// The local calendar day of a stored timestamp, or null when it cannot
/// be parsed. Same UTC-to-local rule as the sales date views.
DateTime? cashFlowDay(dynamic timestamp) {
  final parsed = AppDateUtils.parseDateTime(timestamp);
  if (parsed == null) return null;
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  return DateTime(local.year, local.month, local.day);
}

/// 'HH:mm' label for a stored timestamp, '' when it cannot be parsed.
String cashFlowTimeLabel(dynamic timestamp) {
  final parsed = AppDateUtils.parseDateTime(timestamp);
  if (parsed == null) return '';
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

/// Builds the full drawer-movement history from the nodes the shop
/// already writes. This is the ONE place the cash event mapping lives:
/// the Daily Cash page stream and the dashboard's latest-closing
/// stream both call it, so the two views can never drift apart.
/// Online movements live in the parallel [buildOnlineFlowEvents];
/// the two lists partition the sources exactly (see its doc).
///
/// [customerNames] maps both a customer's numeric id and its database
/// key to the display name (the caller owns the customer list).
List<CashFlowEvent> buildCashFlowEvents({
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required Map<String, String> customerNames,
  required List<DailyCashAdjustment> adjustments,
}) {
  final events = <CashFlowEvent>[];
  // The Wasool period per entry (v2.7.97): same-day Wasool is
  // inside the sale, older Wasool is old-debt recovery.
  final wasoolTodayByKey = wasoolTodayByKeyAllDays(khata);
  for (final s in sales) {
    final d = cashFlowDay(s.timestamp);
    if (d == null) continue;
    final cash = cashFromSale(s);
    if (cash <= 0) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.cashSale,
      day: d,
      amount: cash,
      label: 'Sale ${s.id}',
      detail: cashFlowTimeLabel(s.timestamp),
      timestamp: AppDateUtils.parseDateTime(s.timestamp),
    ));
  }
  for (final e in expenses) {
    final d = cashFlowDay(e.timestamp);
    if (d == null) continue;
    // Online-method expenses move the online balance, not the
    // drawer: they belong to [buildOnlineFlowEvents]. Legacy rows
    // carry no method and read as 'Cash', so they stay here exactly
    // as before. Saved-cash expenses deduct from the Cash Pool on
    // their entry date (v2.7.44) — never from the day's drawer.
    if (isOnlineMethod(e.paymentMethod)) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.expense,
      day: d,
      amount: e.amount,
      label: e.description.isEmpty ? 'Expense' : e.description,
      detail: '${cashFlowTimeLabel(e.timestamp)} · ${e.category}'
          '${isPreviousDayCashMethod(e.paymentMethod) ? ' · Saved cash' : ''}',
      timestamp: AppDateUtils.parseDateTime(e.timestamp),
      isSavedCash: isPreviousDayCashMethod(e.paymentMethod),
    ));
  }
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (!isCashMethod(pay['payment_method']?.toString() ?? 'Cash')) {
        continue;
      }
      // 'Cash (Saved / Prev. Day)' (stored 'Cash (Previous Day)' /
      // 'Cash (Tomorrow)') is a SAVED-cash outflow: it deducts from
      // the Cash Pool ON ITS ENTRY DATE and never shifts into day−1
      // (v2.7.44 — shifting it inflated yesterday's sale). The
      // v2.7.28 day-1 rule survives ONLY for khata ledger entries,
      // whose placement follows their timestamp. The month-boundary
      // chain rule is unchanged: an event from the previous month
      // never enters the new month's opening.
      final stampDay = cashFlowDay(pay['timestamp']);
      if (stampDay == null) continue;
      final d = stampDay;
      final rawAmount = pay['amount'];
      final amount = rawAmount is num
          ? rawAmount.toDouble()
          : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
      if (amount <= 0) continue;
      events.add(CashFlowEvent(
        kind: CashFlowKind.vendorPayment,
        day: d,
        amount: amount,
        label: po.vendorName.isEmpty ? 'Vendor payment' : po.vendorName,
        detail: '${cashFlowTimeLabel(pay['timestamp'])} · PO #${po.id}'
            '${isPreviousDayCashMethod(pay['payment_method']?.toString()) ? ' · Saved cash' : ''}',
        timestamp: AppDateUtils.parseDateTime(pay['timestamp']),
        isSavedCash: isPreviousDayCashMethod(pay['payment_method']?.toString()),
      ));
    }
  }
  for (final k in khata) {
    // Manual cash loans (cash taken by the customer) deduct from
    // today's drawer the moment they are added; sale-linked credit
    // loans move no cash and are skipped — see khataEntryMovesCash.
    // A manual loan paid from saved cash deducts from the Cash Pool
    // on its entry date instead — see khataEntryMovesSavedCash.
    final movesSaved = khataEntryMovesSavedCash(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    );
    if (!movesSaved &&
        !khataEntryMovesCash(
          type: k.type,
          paymentMethod: k.paymentMethod,
          saleId: k.saleId,
        )) {
      continue;
    }
    final d = cashFlowDay(k.timestamp);
    if (d == null) continue;
    events.add(CashFlowEvent(
      kind: k.isPayment ? CashFlowKind.khataReceived : CashFlowKind.khataLoan,
      day: d,
      amount: k.amount,
      label: customerNames[k.customerId] ?? 'Customer ${k.customerId}',
      detail: '${cashFlowTimeLabel(k.timestamp)}'
          '${movesSaved ? ' · Saved cash' : ''}'
          // The Wasool period (v2.7.97): same-day Wasool is inside
          // the sale, older Wasool is old-debt recovery. Shown on
          // the line so the shopkeeper can see which it is.
          '${k.isPayment ? (wasoolTodayByKey[k.key] == true ? ' · Today’s credit' : ' · Older credit') : ''}',
      timestamp: AppDateUtils.parseDateTime(k.timestamp),
      isSavedCash: movesSaved,
      isSameDayWasool: k.isPayment && (wasoolTodayByKey[k.key] ?? false),
    ));
  }
  for (final a in adjustments) {
    final d = cashFlowDay(a.timestamp);
    if (d == null) continue;
    if (a.amount == 0) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.adjustment,
      day: d,
      amount: a.amount,
      label: a.reason.isEmpty
          ? (a.bucket == CorrectionBucket.saved
              ? 'Saved cash correction'
              : 'Drawer correction')
          : a.reason,
      detail: cashFlowTimeLabel(a.timestamp),
      timestamp: AppDateUtils.parseDateTime(a.timestamp),
      adjustmentId: a.id,
      adjustmentBucket: a.bucket,
    ));
  }
  return events;
}

/// Builds the full ONLINE-movement history from the same nodes
/// [buildCashFlowEvents] reads: the online-bucket counterpart of the
/// drawer list. Every event here moves the online balance, never the
/// drawer; every cash-moving record is excluded, so the two lists
/// partition the sources exactly — no record is counted twice and
/// none is dropped. Drawer corrections (adjustments) have no payment
/// method and never appear here. Online events bucket to their
/// timestamp day. Saved-cash outflows never appear here: they are a
/// cash-pool concept, not an online one.
///
/// Only the dashboard's latest-closing stream calls this today (the
/// Daily Cash drawer view reads cash events only).
List<CashFlowEvent> buildOnlineFlowEvents({
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required Map<String, String> customerNames,
}) {
  final events = <CashFlowEvent>[];
  // The Wasool period per entry (v2.7.97): same-day Wasool is
  // inside the sale, older Wasool is old-debt recovery.
  final wasoolTodayByKey = wasoolTodayByKeyAllDays(khata);
  for (final s in sales) {
    final d = cashFlowDay(s.timestamp);
    if (d == null) continue;
    final online = onlineFromSale(s);
    if (online <= 0) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.onlineSale,
      day: d,
      amount: online,
      label: 'Sale ${s.id}',
      detail: cashFlowTimeLabel(s.timestamp),
      timestamp: AppDateUtils.parseDateTime(s.timestamp),
    ));
  }
  for (final e in expenses) {
    final d = cashFlowDay(e.timestamp);
    if (d == null) continue;
    if (!isOnlineMethod(e.paymentMethod)) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.onlineExpense,
      day: d,
      amount: e.amount,
      label: e.description.isEmpty ? 'Expense' : e.description,
      detail: '${cashFlowTimeLabel(e.timestamp)} · ${e.category}',
      timestamp: AppDateUtils.parseDateTime(e.timestamp),
    ));
  }
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (!isOnlineMethod(pay['payment_method']?.toString())) {
        continue;
      }
      final d = cashFlowDay(pay['timestamp']);
      if (d == null) continue;
      final rawAmount = pay['amount'];
      final amount = rawAmount is num
          ? rawAmount.toDouble()
          : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
      if (amount <= 0) continue;
      events.add(CashFlowEvent(
        kind: CashFlowKind.onlineVendorPayment,
        day: d,
        amount: amount,
        label: po.vendorName.isEmpty ? 'Vendor payment' : po.vendorName,
        detail: '${cashFlowTimeLabel(pay['timestamp'])} · PO #${po.id}',
        timestamp: AppDateUtils.parseDateTime(pay['timestamp']),
      ));
    }
  }
  for (final k in khata) {
    // Mirror of the cash loop: online Wasool adds to the online
    // balance the moment it is recorded; a manual loan handed over
    // online deducts from it. Sale-linked credit loans move no money
    // in either bucket — see khataEntryMovesOnline.
    if (!khataEntryMovesOnline(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    final d = cashFlowDay(k.timestamp);
    if (d == null) continue;
    events.add(CashFlowEvent(
      kind: k.isPayment
          ? CashFlowKind.onlineKhataReceived
          : CashFlowKind.onlineKhataLoan,
      day: d,
      amount: k.amount,
      label: customerNames[k.customerId] ?? 'Customer ${k.customerId}',
      detail: '${cashFlowTimeLabel(k.timestamp)}'
          // The Wasool period (v2.7.97): same-day Wasool is inside
          // the sale, older Wasool is old-debt recovery.
          '${k.isPayment ? (wasoolTodayByKey[k.key] == true ? ' · Today’s credit' : ' · Older credit') : ''}',
      timestamp: AppDateUtils.parseDateTime(k.timestamp),
      isSameDayWasool: k.isPayment && (wasoolTodayByKey[k.key] ?? false),
    ));
  }
  return events;
}

/// The counted figure from the latest Daily Closing record for [day],
/// or null when no closing was recorded that day. Closing records carry
/// a 'YYYY-MM-DD' date key; [day] is a local calendar day. Delegates to
/// [countedClosingsByDay] so the latest-record rule lives in one place.
double? countedClosingForDay(
  List<DailyClosingModel> closings,
  DateTime day,
) {
  return countedClosingsByDay(closings)[
      DateTime(day.year, day.month, day.day)];
}

/// Parses a Daily Closing 'YYYY-MM-DD' date key into a local calendar
/// day, or null when malformed. Built by hand: DateTime.parse treats
/// date-only strings as UTC, which would shift the day.
DateTime? closingDateKeyDay(String dateKey) {
  final parts = dateKey.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  return DateTime(y, m, d);
}

/// Asia/Karachi is UTC+05:00 year-round (Pakistan has no daylight
/// saving), so the PKT business day is a fixed offset from UTC —
/// never the device's local zone, which may be set anywhere. All
/// helpers here take a UTC instant and return PKT wall-clock
/// values (a [DateTime] whose fields ARE the PKT date/time, in the
/// local constructor's sense). Pure: no clock reads, fully
/// unit-testable.
const Duration pktUtcOffset = Duration(hours: 5);

/// The PKT wall clock for a UTC instant.
DateTime pktWallClock(DateTime utcNow) =>
    utcNow.toUtc().add(pktUtcOffset);

/// The PKT business day (local calendar day) containing [utcNow].
DateTime pktBusinessDay(DateTime utcNow) {
  final pkt = pktWallClock(utcNow);
  return DateTime(pkt.year, pkt.month, pkt.day);
}

/// How long until the next PKT midnight, from [utcNow]. The
/// dashboard's rollover timer sleeps for this long, then re-derives
/// the business day and re-arms itself for the following midnight.
Duration durationUntilNextPktMidnight(DateTime utcNow) {
  final today = pktBusinessDay(utcNow);
  final nextMidnightPkt = today.add(const Duration(days: 1));
  final nextMidnightUtc = DateTime.utc(
    nextMidnightPkt.year,
    nextMidnightPkt.month,
    nextMidnightPkt.day,
  ).subtract(pktUtcOffset);
  final wait = nextMidnightUtc.difference(utcNow.toUtc());
  // Never arm a zero/negative timer: a clock that jumped past
  // midnight re-fires immediately and re-derives the day.
  return wait.isNegative || wait == Duration.zero
      ? const Duration(seconds: 1)
      : wait;
}

/// True between 00:00 (inclusive) and 03:00 (exclusive) PKT: the
/// late-closing window, when a closing saved "tonight" usually
/// belongs to yesterday.
bool isLateClosingWindowPkt(DateTime pktNow) => pktNow.hour < 3;

/// The day a fresh "+ Add" Daily Closing should offer when opened
/// late at night: YESTERDAY (PKT), but only when the shop is in the
/// late-closing window AND yesterday has no usable Daily Closing
/// record yet. Null in every other case — at/after 03:00, or when
/// yesterday is already closed — so the prompt can never steer a
/// closing onto a date that already has one. Callers pass
/// [DateTime.now().toUtc()]; the decision itself is pure.
DateTime? lateClosingPromptDay({
  required DateTime nowUtc,
  required List<DailyClosingModel> closings,
}) {
  final pkt = pktWallClock(nowUtc);
  if (!isLateClosingWindowPkt(pkt)) return null;
  final yesterday =
      DateTime(pkt.year, pkt.month, pkt.day).subtract(const Duration(days: 1));
  if (closedDays(closings).contains(yesterday)) return null;
  return yesterday;
}

/// The latest day with any drawer activity: the newest cash-flow event
/// day or Daily Closing date, whichever is later. Null when there is
/// nothing at all (fresh shop, no records yet).
DateTime? latestCashDay(
  List<CashFlowEvent> events,
  List<DailyClosingModel> closings,
) {
  DateTime? latest;
  for (final e in events) {
    if (latest == null || e.day.isAfter(latest)) latest = e.day;
  }
  for (final c in closings) {
    final d = closingDateKeyDay(c.date);
    if (d == null) continue;
    if (latest == null || d.isAfter(latest)) latest = d;
  }
  return latest;
}

/// The day the dashboard closing card summarizes: the latest day with
/// drawer activity — except in a new month with no activity yet, the
/// card shows the month-start baseline day (opening 0, zeros) instead
/// of the previous month's closing as "today". With no records at
/// all, null (the card keeps its "no closing recorded yet" state).
DateTime? dashboardClosingDay(
  List<CashFlowEvent> events,
  List<DailyClosingModel> closings,
  DateTime today,
) {
  final latest = latestCashDay(events, closings);
  if (latest == null) return null;
  final monthStart = DateTime(today.year, today.month, 1);
  if (latest.isBefore(monthStart)) return monthStart;
  return latest;
}

/// The first day of the calendar month before [day]'s month.
DateTime previousMonthOf(DateTime day) => day.month == 1
    ? DateTime(day.year - 1, 12, 1)
    : DateTime(day.year, day.month - 1, 1);

/// The totals for one calendar month, for the "Previous month" card.
/// [month] is any day in the month. The month opens at 0 (monthly
/// reset), so the final expected closing is the month's net.
class MonthCashSummary {
  /// First day of the month.
  final DateTime month;
  final double cashIn;
  final double cashOut;
  final double net;
  final double expectedClosing;

  /// The last counted figure from a Daily Closing record in the
  /// month, when one exists. Comparison-only, never part of the math.
  final double? countedClosing;

  /// True when the month has any drawer movement or closing record.
  final bool hasActivity;

  const MonthCashSummary({
    required this.month,
    required this.cashIn,
    required this.cashOut,
    required this.net,
    required this.expectedClosing,
    required this.countedClosing,
    required this.hasActivity,
  });

  /// Final expected closing minus the last counted closing, when a
  /// count exists. Positive means the count is short of the computed
  /// closing; negative means the count exceeds it.
  double? get countedDifference =>
      countedClosing == null ? null : expectedClosing - countedClosing!;
}

/// Aggregates one calendar month from the full event history. Events
/// from other months never count — including late entries dated in
/// another month. The counted figure is the latest Daily Closing
/// record in the month (its cash amount when positive, else its
/// total, only when positive), mirroring [countedClosingForDay].
MonthCashSummary summarizeMonthCash(
  DateTime month,
  List<CashFlowEvent> allEvents,
  List<DailyClosingModel> closings, {
  // Phase 2: the cash-pool leg of movements and closed-day refunds
  // folds into the month's cash in/out (a deposit is cash out of the
  // month's drawer, a withdrawal is cash in). Online legs never
  // enter this cash-only summary.
  List<CashMovement> movements = const [],
  List<SaleRefundOutflow> refunds = const [],
}) {
  final monthStart = DateTime(month.year, month.month, 1);
  final nextMonth = month.month == 12
      ? DateTime(month.year + 1, 1, 1)
      : DateTime(month.year, month.month + 1, 1);
  var cashIn = 0.0;
  var cashOut = 0.0;
  var hasActivity = false;

  double signed(CashFlowEvent e) =>
      e.kind == CashFlowKind.adjustment
          ? e.amount // signed as stored
          : (e.kind.isIn ? e.amount : -e.amount);

  for (final e in allEvents) {
    if (_isBeforeDay(e.day, monthStart) || !_isBeforeDay(e.day, nextMonth)) {
      continue;
    }
    hasActivity = true;
    final s = signed(e);
    if (s >= 0) {
      cashIn += s;
    } else {
      cashOut += -s;
    }
  }

  for (final m in movements) {
    final d = m.day;
    if (d == null) continue;
    if (_isBeforeDay(d, monthStart) || !_isBeforeDay(d, nextMonth)) {
      continue;
    }
    hasActivity = true;
    final delta = movementCashDelta(m);
    if (delta >= 0) {
      cashIn += delta;
    } else {
      cashOut += -delta;
    }
  }

  for (final r in refunds) {
    final d = r.day;
    if (d == null || r.amount <= 0) continue;
    if (_isBeforeDay(d, monthStart) || !_isBeforeDay(d, nextMonth)) {
      continue;
    }
    if (!refundMovesCash(r.paymentMethod)) continue;
    hasActivity = true;
    cashOut += r.amount;
  }

  DailyClosingModel? latest;
  for (final c in closings) {
    final d = closingDateKeyDay(c.date);
    if (d == null) continue;
    if (_isBeforeDay(d, monthStart) || !_isBeforeDay(d, nextMonth)) continue;
    hasActivity = true;
    if (latest == null || c.timestamp.compareTo(latest.timestamp) > 0) {
      latest = c;
    }
  }
  double? counted;
  if (latest != null) {
    final v = latest.cashAmount > 0 ? latest.cashAmount : latest.total;
    if (v > 0) counted = v;
  }

  final net = cashIn - cashOut;
  return MonthCashSummary(
    month: monthStart,
    cashIn: cashIn,
    cashOut: cashOut,
    net: net,
    expectedClosing: net,
    countedClosing: counted,
    hasActivity: hasActivity,
  );
}

/// The typed take of a Daily Closing record: its (cashAmount,
/// onlineAmount) split when the record carries one, else (total, 0)
/// for a legacy total-only record, else null when the record carries
/// nothing. A record with a zero split and a zero total is not a
/// usable closing: the day is treated as unclosed.
({double cash, double online})? closingTake(DailyClosingModel? record) {
  if (record == null) return null;
  final cash = record.cashAmount;
  final online = record.onlineAmount;
  if (cash + online > 0) return (cash: cash, online: online);
  if (record.total > 0) return (cash: record.total, online: 0.0);
  return null;
}

/// One component of a day's sale-linked udhaar: either a khata ledger
/// entry recognised as sale-linked, or the credit leg of a sale with
/// no khata entry at all. Direct money loans never appear here: the
/// breakdown is goods sold on credit only (the locked spec), so a
/// manual cash loan is absent by construction, not filtered out at
/// display time.
enum UdhaarBreakdownKind {
  /// A khata LOAN entry recognised as sale-linked (predicate, key
  /// prefix, or the smart-matching safety net).
  saleLinkedEntry,

  /// The credit leg of a sale with no khata entry: the sale total
  /// minus its cash and online legs.
  unmatchedSaleLeg,
}

class UdhaarBreakdownEntry {
  final UdhaarBreakdownKind kind;
  final double amount;

  /// The customer node key, '' when the sale/entry names no customer.
  final String customerId;

  /// Display name for a name-only quick-khata ledger, '' otherwise.
  final String quickName;

  /// The sale's recorded customer name (legs only), '' otherwise.
  final String fallbackName;

  /// Raw stored timestamp (entry or sale), for display formatting.
  final String timestamp;

  /// Short source label: 'POS bill', 'Items-mode entry',
  /// 'Khata bill', 'Khata entry', or 'Bill, no khata entry'.
  final String source;

  /// Khata entry key (entries) or sale id (legs), for widget keys.
  final String entryKey;

  /// The Sale this row is built from, for unmatched-sale legs only
  /// (v2.7.196): the sale as the sales stream parsed it. The Day
  /// Udhaar screen passes it to the link call, so the link never
  /// depends on a one-shot SDK re-read of the sale — that re-read
  /// returned an all-zero sale (total 0, no items, no payments) for
  /// 1797090829616 on .194 and .195 alike, while the stream holds
  /// the same sale in full. Null for every other row kind.
  final Sale? sale;

  const UdhaarBreakdownEntry({
    required this.kind,
    required this.amount,
    required this.customerId,
    required this.timestamp,
    required this.source,
    required this.entryKey,
    this.quickName = '',
    this.fallbackName = '',
    this.sale,
  });
}

/// The itemised day-udhaar verification list (v2.7.54): every
/// component of [saleLinkedUdhaarForDay], in chronological order,
/// summing EXACTLY to [total]. The day-udhaar screen renders this
/// and nothing else — there is no second computation of the figure.
class DayUdhaarBreakdown {
  final DateTime day;
  final List<UdhaarBreakdownEntry> entries;

  const DayUdhaarBreakdown({required this.day, required this.entries});

  double get total =>
      entries.fold<double>(0.0, (sum, e) => sum + e.amount);

  bool get isEmpty => entries.isEmpty;
  bool get isNotEmpty => entries.isNotEmpty;
}

/// Source label for a sale-linked khata entry, from the same markers
/// the sale-link predicate reads: a stored sale id means the desktop
/// or POS bill wrote it, a `khata_sale_` key means the phone's
/// Items-mode checkout wrote it, a 'Khata Bill #…' method means the
/// phone marked it as a khata bill.
String _udhaarEntrySource(KhataCashEntry entry) {
  final saleId = entry.saleId;
  if (saleId != null &&
      saleId.toString().isNotEmpty &&
      saleId.toString() != '0') {
    return 'POS bill';
  }
  if (entry.key.trim().toLowerCase().startsWith('khata_sale_')) {
    return 'Items-mode entry';
  }
  if (entry.paymentMethod.trim().toLowerCase().startsWith('khata bill')) {
    return 'Khata bill';
  }
  return 'Khata entry';
}

/// Sale-linked udhaar for one day (v2.7.43, preserved verbatim in
/// v2.7.44): goods sold on credit, counted exactly once. Entries the
/// shared predicate recognises directly consume their sale first, so
/// a second entry can never re-link the same sale; invisible-class
/// entries (no link, moves no cash, moves no online) link only
/// against a still-unmatched same-customer/day/amount sale. Each
/// sale satisfies at most one entry and each entry counts at most
/// once — smart dedup that never skips an entry outright (the
/// shopkeeper's rule: check for duplication, but count the sale
/// exactly once instead of dropping it). Manual cash loans are
/// never reclassified: a cash-moving or online-moving loan keeps
/// deducting even when a same-amount sale exists that day.
///
/// v2.7.54 returns the components instead of just the total, so the
/// day-udhaar verification screen can list exactly what the hero's
/// "of which Udhaar" line is made of. The total is unchanged.
DayUdhaarBreakdown dayUdhaarBreakdown({
  required DateTime day,
  required List<Sale> sales,
  required List<KhataCashEntry> khata,
}) {
  final dayKey = DateTime(day.year, day.month, day.day);
  final unmatchedSales = <Sale>[];
  for (final s in sales) {
    if (cashFlowDay(s.timestamp) == dayKey) unmatchedSales.add(s);
  }
  bool consumeMatchingSale(KhataCashEntry entry) {
    for (var i = 0; i < unmatchedSales.length; i++) {
      final s = unmatchedSales[i];
      final customer = s.customerId;
      if (customer == null || customer != entry.customerId) continue;
      if ((s.total - entry.amount).abs() >= 0.005) continue;
      unmatchedSales.removeAt(i);
      return true;
    }
    return false;
  }

  final entries = <UdhaarBreakdownEntry>[];
  // Sales claimed by an explicit sale_id link: a linked entry whose
  // amount differs from its sale must not ALSO release the sale's
  // credit leg below (that would count the goods twice).
  final claimedSaleIds = <String>{};
  for (final k in khata) {
    if (cashFlowDay(k.timestamp) != dayKey) continue;
    if (k.isPayment) continue;
    if (isSaleLinkedKhataEntry(k)) {
      entries.add(
        UdhaarBreakdownEntry(
          kind: UdhaarBreakdownKind.saleLinkedEntry,
          amount: k.amount,
          customerId: k.customerId,
          quickName: k.quickName,
          timestamp: k.timestamp,
          source: _udhaarEntrySource(k),
          entryKey: k.key,
        ),
      );
      final saleId = k.saleId;
      if (saleId != null && saleId.toString().isNotEmpty) {
        claimedSaleIds.add(saleId.toString());
      }
      // Phone sale entries carry no `sale_id` field — the entry key
      // is the only link they carry. Claim the sale by the key too
      // (shared helper in khata_utils, which also falls back to the
      // 'Khata Bill #<saleId>' method marker), so a linked leg whose
      // amount is only the credit share of a split bill still
      // releases the sale's credit leg instead of counting it a
      // second time (v2.7.189 link repair).
      final keySaleId = saleIdFromKhataSaleKey(k.key, k.paymentMethod);
      if (keySaleId != null) claimedSaleIds.add(keySaleId);
      if (!consumeMatchingSale(k)) {
        // Linked, but no sale matched on customer + amount: claim
        // the first unmatched sale of the same total (the entry
        // DECLARES the linkage, so amount-only claiming here is not
        // the invisible matching the second loop guards), else the
        // first unmatched sale of the same customer — so its credit
        // leg is not ALSO counted below (the entry already stands
        // in for those goods).
        var claimed = false;
        for (var i = 0; i < unmatchedSales.length; i++) {
          if ((unmatchedSales[i].total - k.amount).abs() < 0.005) {
            unmatchedSales.removeAt(i);
            claimed = true;
            break;
          }
        }
        if (!claimed) {
          for (var i = 0; i < unmatchedSales.length; i++) {
            final customer = unmatchedSales[i].customerId;
            if (customer != null && customer == k.customerId) {
              unmatchedSales.removeAt(i);
              break;
            }
          }
        }
      }
    }
  }
  for (final k in khata) {
    if (cashFlowDay(k.timestamp) != dayKey) continue;
    if (k.isPayment) continue;
    if (isSaleLinkedKhataEntry(k)) continue;
    if (khataEntryMovesCash(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    if (khataEntryMovesOnline(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    if (consumeMatchingSale(k)) {
      entries.add(
        UdhaarBreakdownEntry(
          kind: UdhaarBreakdownKind.saleLinkedEntry,
          amount: k.amount,
          customerId: k.customerId,
          quickName: k.quickName,
          timestamp: k.timestamp,
          source: _udhaarEntrySource(k),
          entryKey: k.key,
        ),
      );
    }
  }
  // Every remaining sale's credit leg counts once. A sale recorded
  // on credit with NO khata entry at all is still goods sold on
  // credit — dropping it would repeat the v2.7.43 miss in reverse
  // (the hero missing khata sales). The leg is the sale total minus
  // its cash and online legs, so a split sale never double-counts
  // the cash/online part, and a sale already consumed by a matched
  // entry above is never counted again. A linked entry whose amount
  // differs from its sale is the one pathological case: the entry
  // amount counts above and the sale is claimed by id, so the leg
  // is not added again.
  for (final s in unmatchedSales) {
    if (claimedSaleIds.contains(s.id.toString())) continue;
    final leg = s.total - cashFromSale(s) - onlineFromSale(s);
    if (leg > 0.005) {
      entries.add(
        UdhaarBreakdownEntry(
          kind: UdhaarBreakdownKind.unmatchedSaleLeg,
          amount: leg,
          customerId: s.customerId ?? '',
          fallbackName: s.customerName ?? '',
          timestamp: s.timestamp,
          source: 'Bill, no khata entry',
          entryKey: s.id,
          sale: s,
        ),
      );
    }
  }
  // Chronological order for the verification list (stable: ties keep
  // insertion order). Unparseable timestamps sort last, never first.
  final indexed = entries.indexed.toList();
  indexed.sort((a, b) {
    final ta = _breakdownTime(a.$2.timestamp);
    final tb = _breakdownTime(b.$2.timestamp);
    if (ta == null && tb == null) return a.$1.compareTo(b.$1);
    if (ta == null) return 1;
    if (tb == null) return -1;
    final byTime = ta.compareTo(tb);
    return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
  });
  return DayUdhaarBreakdown(
    day: dayKey,
    entries: indexed.map((e) => e.$2).toList(),
  );
}

/// Local wall-clock time of a stored timestamp, or null when it cannot
/// be parsed — the same UTC-to-local rule [cashFlowDay] uses.
DateTime? _breakdownTime(String timestamp) {
  final parsed = AppDateUtils.parseDateTime(timestamp);
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

/// Sale-linked udhaar TOTAL for one day: [dayUdhaarBreakdown]'s total,
/// so the hero, the history rows, and the verification list can never
/// disagree — one computation, three readers.
double saleLinkedUdhaarForDay({
  required DateTime day,
  required List<Sale> sales,
  required List<KhataCashEntry> khata,
}) {
  return dayUdhaarBreakdown(day: day, sales: sales, khata: khata).total;
}

/// ONE single-source-of-truth day model (v2.7.44): the dashboard hero,
/// the grid cards, the Daily Closing card and the detail sheet all
/// read the same figures from the same formulas. Built by
/// [DayAccounting.fromParts] from classified inputs — never by
/// re-deriving the arithmetic in a widget — so the hero and the
/// closing headline can never disagree.
///
/// Meanings (the shopkeeper's locked spec, 2026-12-05, as amended
/// 2026-12-08 — the Wasool rule below supersedes the Dec 5
/// wasool-exclusion):
/// - [cashBills]/[onlineBills]: POS bills recorded in each bucket.
/// - [udhaarBills]: goods sold on credit ONLY — never cash/online
///   udhaar-out loans.
/// - [khataWasoolCash]/[khataWasoolOnline]: khata recoveries, split
///   into SAME-DAY (for credit given today — counts in the sale,
///   inside the unbilled inference) and OLDER (previous days'
///   credit — feeds the cash inflow but is subtracted when the
///   unbilled sale is inferred, so old debt recovery is never
///   counted as today's sale). The split comes from the entry's
///   `wasool_for` field, or the read-time same-day-loan match for
///   legacy entries; unproven Wasool is older by default.
/// - [todayCashOut]: vendor payments + expenses + udhaar cash-out
///   paid from TODAY's cash drawer, PLUS today's-cash deposits
///   ([todayDepositOut]) — a deposit from today's cash leaves the
///   drawer, so it enters the till check and the sale exactly like
///   a vendor payment. Only Today's-Cash expenses count here.
/// - [savedCashOut]: paid from previous-day/saved cash. Deducts
///   from the Cash Pool on its entry date; never shifts into day−1.
///   It stays out of the till check, so the day's inferred unbilled
///   sales are lower than if the same outflow were today's cash —
///   the source choice DOES move totalSale (v2.7.96 correction).
/// - [onlineOut]: online vendor payments + online expenses +
///   online udhaar out.
/// - [closingCash]: TODAY's cash take left in the drawer at
///   closing, AFTER today's cash payouts, EXCLUDING carried-over
///   cash. [closingOnline]: GROSS online money received today,
///   BEFORE any online vendor payments/expenses. Null when the day
///   has no usable closing record.
/// - The shopkeeper does NOT keep prior days' cash in the drawer
///   overnight: the till check is today-scoped only, never against
///   opening + todayIn.
class DayAccounting {
  final DateTime day;
  final double cashBills;
  final double onlineBills;
  final double udhaarBills;
  final double khataWasoolCash;
  final double khataWasoolOnline;

  /// The Wasool split (v2.7.97): same-day Wasool is inside the
  /// unbilled sale; older Wasool is subtracted from it. The two
  /// legs always sum to [khataWasoolCash] / [khataWasoolOnline].
  final double khataWasoolSameDayCash;
  final double khataWasoolOlderCash;
  final double khataWasoolSameDayOnline;
  final double khataWasoolOlderOnline;
  final double todayCashOut;
  final double savedCashOut;
  final double onlineOut;

  /// Outflow components behind [todayCashOut], [savedCashOut] and
  /// [onlineOut], from the same accumulation — display only, for
  /// the history row's outflow reconciliation line. The three
  /// aggregates above are their sums; nothing is computed twice.
  /// [savedCashOut] is carried whole as the saved-cash leg (its own
  /// vendor/expense/loan split is not shown separately).
  /// [todayDepositOut] is the today's-cash deposits leg of
  /// [todayCashOut] (v2.7.97): deposits from today's drawer cash,
  /// net of the correction-paired portion.
  final double todayVendorPayments;
  final double todayExpenses;
  final double todayKhataLoans;
  final double todayDepositOut;
  final double savedVendorPayments;
  final double savedExpenses;
  final double savedKhataLoans;
  final double onlineVendorPayments;
  final double onlineExpenses;
  final double onlineKhataLoans;

  final double? closingCash;
  final double? closingOnline;
  final double openingCash;
  final double openingOnline;

  /// Unbilled cash sales recovered from the closing count: payouts
  /// made before counting lower the take, so adding them back
  /// recovers the gross cash sales.
  final double extraCashSales;
  final double effectiveCashSales;
  final double effectiveCashIn;
  final double extraOnlineSales;
  final double effectiveOnlineSales;
  final double effectiveOnlineIn;

  /// Money that should be in the drawer/online balance but is not:
  /// recorded in exceeds the counted take. Zero on balanced days.
  final double cashShortage;
  final double onlineShortage;

  /// What the till should hold from TODAY's recorded flows alone:
  /// bills + Wasool − today's outflows (cash). The online figure is
  /// the GROSS recorded inflow — online bills + Wasool, with NO
  /// outflow subtraction: the typed online take is gross money
  /// received before online payouts, so comparing it against a net
  /// figure invented a meaningless gap (Dec 4: typed 500 against
  /// −2,000). The shortage basis ([onlineShortage]) was always
  /// gross; the till check now matches it.
  final double expectedTillCash;
  final double expectedTillOnline;

  /// Carried-forward balances: opening + effective in − out.
  final double closingCashBalance;
  final double closingOnlineBalance;

  const DayAccounting._({
    required this.day,
    required this.cashBills,
    required this.onlineBills,
    required this.udhaarBills,
    required this.khataWasoolCash,
    required this.khataWasoolOnline,
    required this.khataWasoolSameDayCash,
    required this.khataWasoolOlderCash,
    required this.khataWasoolSameDayOnline,
    required this.khataWasoolOlderOnline,
    required this.todayCashOut,
    required this.savedCashOut,
    required this.onlineOut,
    required this.todayVendorPayments,
    required this.todayExpenses,
    required this.todayKhataLoans,
    required this.todayDepositOut,
    required this.savedVendorPayments,
    required this.savedExpenses,
    required this.savedKhataLoans,
    required this.onlineVendorPayments,
    required this.onlineExpenses,
    required this.onlineKhataLoans,
    required this.closingCash,
    required this.closingOnline,
    required this.openingCash,
    required this.openingOnline,
    required this.extraCashSales,
    required this.effectiveCashSales,
    required this.effectiveCashIn,
    required this.extraOnlineSales,
    required this.effectiveOnlineSales,
    required this.effectiveOnlineIn,
    required this.cashShortage,
    required this.onlineShortage,
    required this.expectedTillCash,
    required this.expectedTillOnline,
    required this.closingCashBalance,
    required this.closingOnlineBalance,
  });

  /// True when the day has a usable Daily Closing record (a typed
  /// take on either side).
  bool get hasClosing => closingCash != null || closingOnline != null;

  /// All recorded POS bills: cash + online + credit.
  double get recordedBills => cashBills + onlineBills + udhaarBills;

  /// The hero number, identical on the dashboard and the Daily
  /// Closing headline. NEVER adds onlineOut, expenses or vendors
  /// on top of bills. Wasool for TODAY's credit counts in it (it
  /// is inside the unbilled inference, v2.7.97); Wasool for OLDER
  /// credit never does — on days before 2026-12-08 it is subtracted
  /// from the unbilled inference, and from that day on it was never
  /// in the counted drawer at all (v2.7.115), so old debt recovery
  /// is never today's sale either way.
  double get totalSale =>
      effectiveCashSales + effectiveOnlineSales + udhaarBills;

  /// All cash outflows: today's drawer plus saved cash.
  double get cashOut => todayCashOut + savedCashOut;

  /// The till identity (must hold on every closed day, shortage or
  /// not): opening + effective in + older Wasool − today's out −
  /// shortage == opening + typed take. The older-Wasool term is the
  /// v2.7.113 counterpart of the cash-in rule: today's cash in
  /// excludes it, but the counted take holds it (the unchanged
  /// v2.7.99 assumption), so it is added back here and only here —
  /// on days before 2026-12-08. From that day on the take never
  /// holds older Wasool cash (v2.7.115), so nothing is added back.
  /// Saved-cash outflows are deliberately absent: they come from the
  /// pool, not from today's drawer.
  bool get cashTillIdentityHolds {
    if (!hasClosing) return true;
    final olderInTake = countedDrawerHoldsOlderWasool(day)
        ? khataWasoolOlderCash
        : 0.0;
    final left = openingCash +
        effectiveCashIn +
        olderInTake -
        todayCashOut -
        cashShortage;
    final right = openingCash + (closingCash ?? 0.0);
    return (left - right).abs() < 0.005;
  }

  /// The online till identity (must hold on every closed day,
  /// shortage or not): opening + effective in + older Wasool −
  /// shortage == opening + typed take. The take is GROSS online
  /// money received, BEFORE online outflows — so outflows never
  /// enter this identity (unlike the cash take, which is counted
  /// AFTER today's payouts). The carried-forward balance is opening
  /// + take − out. The older-Wasool term is the v2.7.113 counterpart
  /// of the cash-in rule, as on the cash side.
  bool get onlineTillIdentityHolds {
    if (!hasClosing) return true;
    final left = openingOnline +
        effectiveOnlineIn +
        khataWasoolOlderOnline -
        onlineShortage;
    final right = openingOnline + (closingOnline ?? 0.0);
    return (left - right).abs() < 0.005;
  }

  /// The single formula core: every assembler (raw inputs via
  /// [computeDayAccounting], event lists via [summarizeDailyCash])
  /// funnels through here, so the two can never diverge.
  ///
  /// Wasool rule (v2.7.97, the shopkeeper's final word 2026-12-08,
  /// superseding the Dec 5 wasool-exclusion): Wasool for credit
  /// given TODAY counts in the sale — it is inside the unbilled
  /// inference, because the counted take holds it and only the
  /// OLDER Wasool is subtracted. Wasool for previous days' credit
  /// is subtracted from the unbilled inference and never counts as
  /// today's sale. The cash bucketing follows the selection too
  /// (v2.7.113, his word the same day, reversing the Dec 7 "Leave
  /// it"): same-day Wasool counts in today's cash in, older Wasool
  /// counts in previous cash (the Cash Pool / pile) — so
  /// [effectiveCashIn] is the sales figure alone on a closed day
  /// and bills + same-day Wasool with no closing, while the older
  /// Wasool lands only in the carried-forward balances, never in
  /// today's cash in, drawer cash or cash total. The cash that came
  /// in is the same either way — only the bucket moves — so the
  /// balances never move for the re-bucketing.
  factory DayAccounting.fromParts({
    required DateTime day,
    required double cashBills,
    required double onlineBills,
    required double udhaarBills,
    required double khataWasoolCash,
    required double khataWasoolOnline,
    double khataWasoolSameDayCash = 0.0,
    double khataWasoolOlderCash = 0.0,
    double khataWasoolSameDayOnline = 0.0,
    double khataWasoolOlderOnline = 0.0,
    required double todayCashOut,
    required double savedCashOut,
    required double onlineOut,
    double todayVendorPayments = 0.0,
    double todayExpenses = 0.0,
    double todayKhataLoans = 0.0,
    double todayDepositOut = 0.0,
    double savedVendorPayments = 0.0,
    double savedExpenses = 0.0,
    double savedKhataLoans = 0.0,
    double onlineVendorPayments = 0.0,
    double onlineExpenses = 0.0,
    double onlineKhataLoans = 0.0,
    double? closingCash,
    double? closingOnline,
    double openingCash = 0.0,
    double openingOnline = 0.0,
  }) {
    final hasClosing = closingCash != null || closingOnline != null;
    final takeCash = closingCash ?? 0.0;
    final takeOnline = closingOnline ?? 0.0;
    // A caller that passes a Wasool total without the split (the
    // pre-v2.7.97 call shape) means "no period recorded": the legacy
    // default is OLDER, so any of the total the split does not
    // account for is older credit. The desktop mirror
    // (dayAccountingFromParts) defaults the same way; the two must
    // never disagree on an unsplit total.
    final khataWasoolSameDayCashEff = khataWasoolSameDayCash;
    final khataWasoolOlderCashEff = khataWasoolOlderCash +
        math.max(
          0.0,
          khataWasoolCash - khataWasoolSameDayCash - khataWasoolOlderCash,
        );
    final khataWasoolSameDayOnlineEff = khataWasoolSameDayOnline;
    final khataWasoolOlderOnlineEff = khataWasoolOlderOnline +
        math.max(
          0.0,
          khataWasoolOnline -
              khataWasoolSameDayOnline -
              khataWasoolOlderOnline,
        );
    // Same-day Wasool stays inside the unbilled inference; only the
    // older Wasool is subtracted — that is the whole rule, on days
    // before 2026-12-08. From that day on the counted take never
    // holds older Wasool cash (it goes straight to the pile,
    // v2.7.115), so nothing is subtracted: the older leg is absent
    // from the inference, not removed from it. The balance leg below
    // keeps the FULL older amount either way — the money is still in
    // the shop, in previous cash.
    final khataWasoolOlderCashInTake =
        countedDrawerHoldsOlderWasool(day) ? khataWasoolOlderCashEff : 0.0;
    final extraCashSales = hasClosing
        ? math.max(
            0.0,
            (takeCash + todayCashOut) -
                (cashBills + khataWasoolOlderCashInTake),
          )
        : 0.0;
    final effectiveCashSales = cashBills + extraCashSales;
    // The cash that came in TODAY (v2.7.113, the shopkeeper's word
    // 2026-12-08, reversing the Dec 7 "Leave it"): Wasool marked
    // for TODAY's credit counts in today's cash in — on a closed day
    // it is already inside effectiveCashSales via the take, and with
    // no closing it is the recorded inflow next to the bills. Wasool
    // marked for PREVIOUS (older) credit does NOT count in today's
    // cash in, drawer cash or cash total: it counts in previous cash
    // (the Cash Pool / pile), so it is added back only in the
    // carried-forward balance below — never in effectiveCashIn. The
    // sale inference above is untouched (v2.7.99): same-day Wasool
    // stays inside the unbilled sale, older Wasool is subtracted
    // from it on days before 2026-12-08 and never enters it from
    // that day on (v2.7.115 — the take no longer holds it).
    final effectiveCashIn = hasClosing
        ? effectiveCashSales
        : cashBills + khataWasoolSameDayCashEff;
    final extraOnlineSales = hasClosing
        ? math.max(
            0.0,
            takeOnline - (onlineBills + khataWasoolOlderOnlineEff),
          )
        : 0.0;
    final effectiveOnlineSales = onlineBills + extraOnlineSales;
    // Same rule as cash (v2.7.113): older online Wasool is previous
    // cash (the online pool), not today's online in.
    final effectiveOnlineIn = hasClosing
        ? effectiveOnlineSales
        : onlineBills + khataWasoolSameDayOnlineEff;
    final expectedTillCash =
        cashBills + khataWasoolOlderCashInTake - todayCashOut;
    // The online till check compares the typed take against the
    // GROSS recorded inflow (bills + older Wasool) with NO outflow
    // subtraction: the take is gross money received, before online
    // payouts. Subtracting onlineOut invented a meaningless gap
    // (Dec 4: typed 500 against −2,000). The shortage below uses
    // the same gross basis, so the till check and the shortage can
    // never disagree. The desktop mirror (dayAccountingFromParts in
    // src/utils/dailyCash.ts) uses the identical formula; no total
    // moves — [expectedTillOnline] feeds display only (the till
    // check), never totalSale, the balances, or the shortages.
    final expectedTillOnline = onlineBills + khataWasoolOlderOnlineEff;
    final cashShortage = hasClosing
        ? math.max(0.0, expectedTillCash - takeCash)
        : 0.0;
    final onlineShortage = hasClosing
        ? math.max(0.0, (onlineBills + khataWasoolOlderOnlineEff) - takeOnline)
        : 0.0;
    return DayAccounting._(
      day: DateTime(day.year, day.month, day.day),
      cashBills: cashBills,
      onlineBills: onlineBills,
      udhaarBills: udhaarBills,
      khataWasoolCash: khataWasoolCash,
      khataWasoolOnline: khataWasoolOnline,
      khataWasoolSameDayCash: khataWasoolSameDayCashEff,
      khataWasoolOlderCash: khataWasoolOlderCashEff,
      khataWasoolSameDayOnline: khataWasoolSameDayOnlineEff,
      khataWasoolOlderOnline: khataWasoolOlderOnlineEff,
      todayCashOut: todayCashOut,
      savedCashOut: savedCashOut,
      onlineOut: onlineOut,
      todayVendorPayments: todayVendorPayments,
      todayExpenses: todayExpenses,
      todayKhataLoans: todayKhataLoans,
      todayDepositOut: todayDepositOut,
      savedVendorPayments: savedVendorPayments,
      savedExpenses: savedExpenses,
      savedKhataLoans: savedKhataLoans,
      onlineVendorPayments: onlineVendorPayments,
      onlineExpenses: onlineExpenses,
      onlineKhataLoans: onlineKhataLoans,
      closingCash: closingCash,
      closingOnline: closingOnline,
      openingCash: openingCash,
      openingOnline: openingOnline,
      extraCashSales: extraCashSales,
      effectiveCashSales: effectiveCashSales,
      effectiveCashIn: effectiveCashIn,
      extraOnlineSales: extraOnlineSales,
      effectiveOnlineSales: effectiveOnlineSales,
      effectiveOnlineIn: effectiveOnlineIn,
      cashShortage: cashShortage,
      onlineShortage: onlineShortage,
      expectedTillCash: expectedTillCash,
      expectedTillOnline: expectedTillOnline,
      // A today's-cash deposit is operating out (it left the drawer,
      // so the till check treats it as sales) AND a pool movement
      // (the summary's movementCashNet already subtracts it from the
      // balance). On a closed day the inferred sale offsets the out,
      // so the balance is right. With no counted cash take there is
      // no inference — the deposit would be subtracted twice — so
      // add it back here; the movement delta still carries the real
      // −D. (A saved-cash deposit never enters todayCashOut, so it
      // needs no add-back.)
      // Older Wasool lands here, in the carried-forward balance:
      // the money came in and sits in previous cash (the pool /
      // pile), so the balance keeps it whole even though today's
      // cash in excludes it (v2.7.113). Without this the money would
      // vanish from every later opening. The till identities below
      // add it back the same way on days before 2026-12-08, when the
      // counted take held the older Wasool (the unchanged v2.7.99
      // assumption); from that day on the take never holds it
      // (v2.7.115), so the identity adds nothing back.
      closingCashBalance:
          openingCash + effectiveCashIn - (todayCashOut + savedCashOut) +
              khataWasoolOlderCashEff +
              (closingCash == null ? todayDepositOut : 0.0),
      closingOnlineBalance:
          openingOnline + effectiveOnlineIn - onlineOut +
              khataWasoolOlderOnlineEff,
    );
  }
}

/// Assembles a [DayAccounting] from the raw nodes (sales, expenses,
/// orders, khata) plus the day's closing record. Pure: no streams,
/// no Firebase. Outflows bucket to their ENTRY date by method —
/// never shifted. Khata entries keep their timestamp-day placement
/// (the v2.7.28 day-1 attribution); the no-shift rule governs
/// vendor/expense outflow bucketing only.
DayAccounting computeDayAccounting({
  required DateTime day,
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  DailyClosingModel? closing,
  double openingCash = 0.0,
  double openingOnline = 0.0,
  // Pool transfers and drawer corrections for the day (v2.7.97):
  // today's-cash deposits are operating out (they leave the
  // drawer), net of the correction-paired portion. Default empty
  // keeps older callers compiling; the dashboard/history callers
  // pass the real lists so the hero and the history agree.
  List<CashMovement> movements = const [],
  List<DailyCashAdjustment> adjustments = const [],
}) {
  final dayKey = DateTime(day.year, day.month, day.day);
  var cashBills = 0.0;
  var onlineBills = 0.0;
  for (final s in sales) {
    if (cashFlowDay(s.timestamp) != dayKey) continue;
    cashBills += cashFromSale(s);
    onlineBills += onlineFromSale(s);
  }
  final udhaarBills =
      saleLinkedUdhaarForDay(day: dayKey, sales: sales, khata: khata);
  var khataWasoolCash = 0.0;
  var khataWasoolOnline = 0.0;
  var khataWasoolSameDayCash = 0.0;
  var khataWasoolOlderCash = 0.0;
  var khataWasoolSameDayOnline = 0.0;
  var khataWasoolOlderOnline = 0.0;
  // The Wasool split for the day: the `wasool_for` field, or the
  // read-time same-day-loan match for legacy entries (v2.7.97).
  final wasoolTodayByKey = sameDayWasoolByKey(khata, dayKey);
  var todayCashOut = 0.0;
  var savedCashOut = 0.0;
  var onlineOut = 0.0;
  // Component splits for the history row's outflow line: the same
  // accumulation, kept per source so the display never recomputes.
  var todayVendorPayments = 0.0;
  var todayExpenses = 0.0;
  var todayKhataLoans = 0.0;
  var todayDepositOut = 0.0;
  var savedVendorPayments = 0.0;
  var savedExpenses = 0.0;
  var savedKhataLoans = 0.0;
  var onlineVendorPayments = 0.0;
  var onlineExpenses = 0.0;
  var onlineKhataLoans = 0.0;
  for (final k in khata) {
    if (cashFlowDay(k.timestamp) != dayKey) continue;
    if (k.isPayment) {
      final isToday = wasoolTodayByKey[k.key] ?? false;
      if (khataEntryMovesCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        khataWasoolCash += k.amount;
        if (isToday) {
          khataWasoolSameDayCash += k.amount;
        } else {
          khataWasoolOlderCash += k.amount;
        }
      }
      if (khataEntryMovesOnline(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        khataWasoolOnline += k.amount;
        if (isToday) {
          khataWasoolSameDayOnline += k.amount;
        } else {
          khataWasoolOlderOnline += k.amount;
        }
      }
    } else {
      if (khataEntryMovesSavedCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        savedCashOut += k.amount;
        savedKhataLoans += k.amount;
      } else if (khataEntryMovesCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        todayCashOut += k.amount;
        todayKhataLoans += k.amount;
      } else if (khataEntryMovesOnline(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        onlineOut += k.amount;
        onlineKhataLoans += k.amount;
      }
    }
  }
  for (final e in expenses) {
    if (cashFlowDay(e.timestamp) != dayKey) continue;
    if (isOnlineMethod(e.paymentMethod)) {
      onlineOut += e.amount;
      onlineExpenses += e.amount;
    } else if (isPreviousDayCashMethod(e.paymentMethod)) {
      savedCashOut += e.amount;
      savedExpenses += e.amount;
    } else {
      todayCashOut += e.amount;
      todayExpenses += e.amount;
    }
  }
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (cashFlowDay(pay['timestamp']) != dayKey) continue;
      final rawAmount = pay['amount'];
      final amount = rawAmount is num
          ? rawAmount.toDouble()
          : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
      if (amount <= 0) continue;
      final method = pay['payment_method']?.toString();
      if (isOnlineMethod(method)) {
        onlineOut += amount;
        onlineVendorPayments += amount;
      } else if (isPreviousDayCashMethod(method)) {
        savedCashOut += amount;
        savedVendorPayments += amount;
      } else if (isCashMethod(method)) {
        todayCashOut += amount;
        todayVendorPayments += amount;
      }
      // Methods matching neither bucket (e.g. 'Visa', 'Raast') move
      // no money in either bucket — the known method hole, preserved
      // deliberately here so the model never invents a movement.
    }
  }
  // Today's-cash deposits are operating out (v2.7.97): they leave
  // the drawer like a vendor payment. The correction-paired
  // portion never counts (a re-baseline, not sales). Only the
  // day's own movements count; other days' transfers are their
  // own days' business.
  final todaysMovements =
      movements.where((m) => cashFlowDay(m.timestamp) == dayKey).toList();
  todayDepositOut = operatingDepositOut(
    todaysMovements,
    positiveCorrectionsOnDay(adjustments, dayKey),
  );
  todayCashOut += todayDepositOut;
  final take = closingTake(closing);
  return DayAccounting.fromParts(
    day: dayKey,
    cashBills: cashBills,
    onlineBills: onlineBills,
    udhaarBills: udhaarBills,
    khataWasoolCash: khataWasoolCash,
    khataWasoolOnline: khataWasoolOnline,
    khataWasoolSameDayCash: khataWasoolSameDayCash,
    khataWasoolOlderCash: khataWasoolOlderCash,
    khataWasoolSameDayOnline: khataWasoolSameDayOnline,
    khataWasoolOlderOnline: khataWasoolOlderOnline,
    todayCashOut: todayCashOut,
    savedCashOut: savedCashOut,
    onlineOut: onlineOut,
    todayVendorPayments: todayVendorPayments,
    todayExpenses: todayExpenses,
    todayKhataLoans: todayKhataLoans,
    todayDepositOut: todayDepositOut,
    savedVendorPayments: savedVendorPayments,
    savedExpenses: savedExpenses,
    savedKhataLoans: savedKhataLoans,
    onlineVendorPayments: onlineVendorPayments,
    onlineExpenses: onlineExpenses,
    onlineKhataLoans: onlineKhataLoans,
    closingCash: take?.cash,
    closingOnline: take?.online,
    openingCash: openingCash,
    openingOnline: openingOnline,
  );
}

/// The local calendar days that already have a usable Daily Closing
/// record — for the post-closing payout guardrail: a vendor payment
/// or expense added on one of these days defaults to (or hints) the
/// saved-cash source, so it never edits the closing. A zero record
/// counts as no closing (see [closingTake]).
Set<DateTime> closedDays(List<DailyClosingModel> closings) {
  final days = <DateTime>{};
  for (final entry in latestClosingsByDay(closings).entries) {
    if (closingTake(entry.value) != null) days.add(entry.key);
  }
  return days;
}

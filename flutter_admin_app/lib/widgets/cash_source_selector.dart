import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// The cash source of a money-out entry (v2.7.96): whether the money
/// came out of today's sale cash or yesterday's (saved) cash. The user
/// orders it on every money-out entry, at the moment of entry.
///
/// The stored payment method is the single source of truth — 'Cash'
/// for today's cash, 'Cash (Previous Day)' for yesterday's — so no new
/// stored field is needed for vendor payments, expenses or khata loans
/// (see [cashMethodForSource]); pool transfers carry it separately
/// (see [CashMovement.cashSource]).
enum CashSource { today, saved }

/// The stored payment method for a cash source: today's cash is plain
/// 'Cash'; yesterday's (saved) cash is the long-standing
/// 'Cash (Previous Day)' method the day model already routes to
/// savedCashOut (deducts from the Cash Pool on the entry date, never
/// shifts into day-1). The choice moves the day's figures: a saved
/// outflow stays out of the till check, so inferred unbilled sales
/// — and hence totalSale — are lower than for today's cash.
String cashMethodForSource(CashSource source) =>
    source == CashSource.saved ? 'Cash (Previous Day)' : 'Cash';

/// The cash source a stored method means: the saved method, or plain
/// cash. Non-cash methods have no source (null).
CashSource? cashSourceForMethod(String method) {
  if (isPreviousDayCashMethod(method)) return CashSource.saved;
  if (method.trim().toLowerCase() == 'cash') return CashSource.today;
  return null;
}

/// The two-choice selector shown under a cash method on every
/// money-out dialog: "Today's cash" (default) or "Yesterday's (saved)
/// cash". Visible before saving; the choice is stored with the entry
/// via [cashMethodForSource].
class CashSourceSelector extends StatelessWidget {
  final CashSource value;
  final ValueChanged<CashSource> onChanged;

  const CashSourceSelector({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        const Text(
          'Cash source:',
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: CashSource.values.map((source) {
            final isSelected = value == source;
            final label = source == CashSource.today
                ? "Today's cash"
                : "Yesterday's (saved) cash";
            return ChoiceChip(
              label: Text(label),
              selected: isSelected,
              selectedColor: AppTheme.primaryTeal.withValues(alpha: 0.3),
              backgroundColor: AppTheme.cardBackground,
              labelStyle: TextStyle(
                color: isSelected
                    ? AppTheme.primaryTeal
                    : GraphiteTheme.slate,
                fontWeight:
                    isSelected ? FontWeight.bold : FontWeight.normal,
              ),
              onSelected: (val) {
                if (val) onChanged(source);
              },
            );
          }).toList(),
        ),
        if (value == CashSource.saved)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              "Paid from previous days' cash — deducts from the saved-cash pile, not from today's drawer.",
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }
}

/// The saved-cash pile available to fund a yesterday's-cash payment on
/// this day: the cash carried into the day, plus corrections (drawer
/// and yesterday's saved cash — a saved correction dated today IS
/// pile money, v2.7.200), plus the day's pool transfers (deposits and
/// owner draws already taken out), minus the saved-cash outflows
/// already recorded. A payment larger than this drives the pile
/// negative — the entry dialogs warn instead of saving silently
/// (v2.7.96 guard).
///
/// Dec 7 proof: opening 9,694 + net corrections 6,386 + pool
/// transfers −9,590 − saved out 2,000 = 4,490 available; the 6,000
/// loan exceeds it by 1,510, so the pile would go to −1,510.
double availableSavedCashPile(DailyCashSummary summary) =>
    summary.openingCash +
    (summary.adjustmentsIn - summary.adjustmentsOut) +
    (summary.savedAdjustmentsIn - summary.savedAdjustmentsOut) +
    summary.movementCashNet -
    summary.savedCashOut;

/// Loads the available saved-cash pile for [day]. Returns null when it
/// cannot be loaded in 5 seconds (fail-open: no guard) or when the day
/// looks unloaded — all zeros with no history is indistinguishable
/// from a failed read, so the guard never warns on it.
Future<double?> loadAvailableSavedCashPile(
  FirebaseService service,
  DateTime day,
) async {
  try {
    final summary = await service
        .getDailyCashStream(day)
        .first
        .timeout(const Duration(seconds: 5));
    if (!summary.hasHistory &&
        summary.openingCash == 0 &&
        summary.adjustmentsIn == 0 &&
        summary.adjustmentsOut == 0 &&
        summary.savedAdjustmentsIn == 0 &&
        summary.savedAdjustmentsOut == 0 &&
        summary.movementCashNet == 0 &&
        summary.savedCashOut == 0) {
      return null;
    }
    return availableSavedCashPile(summary);
  } catch (_) {
    return null;
  }
}

/// The pile guard (v2.7.96): when a yesterday's-cash payment of
/// [amount] exceeds the available [pile], ask the user to confirm
/// instead of silently driving the pile negative. Returns true when
/// the save may proceed (pile covers it, or the user confirmed).
Future<bool> confirmSavedCashPile(
  BuildContext context, {
  required double amount,
  required double pile,
}) async {
  if (amount <= pile) return true;
  final shortfall = amount - pile;
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Saved cash is short'),
      content: Text(
        'Saved cash available is Rs. ${pile.toStringAsFixed(0)}. '
        'This payment of Rs. ${amount.toStringAsFixed(0)} is '
        'Rs. ${shortfall.toStringAsFixed(0)} more — the pile would go '
        'negative. Save it anyway?',
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Go back'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Save anyway'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

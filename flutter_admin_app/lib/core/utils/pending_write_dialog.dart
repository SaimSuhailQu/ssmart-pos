import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Shared pending-write dialog (v2.7.183): one tap dialog for every
/// pending row outside the khata ledger (expenses, cash movements,
/// vendor bills/payments, closings). Same contract as the khata
/// detail sheet's `_showPendingEntryDialog`: Retry now (flushes just
/// this entry), Discard (drops it from the outbox — it never landed,
/// so nothing is lost from the server), or Close. When the flush
/// flagged the entry as a possible duplicate (same entry entered on
/// another device while this phone was offline), the dialog leads
/// with that and the primary action is "Send anyway" — a genuine
/// repeat — instead of Retry.
Future<void> showPendingWriteDialog(
  BuildContext context,
  PendingWrite item,
) async {
  final svc = context.read<FirebaseService>();
  final isDup = item.duplicateSuspected;
  final dupDetail = item.duplicateDetail;
  final action = await showDialog<String>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: GraphiteTheme.modalFill,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(
            CupertinoIcons.clock,
            color: isDup ? AppTheme.errorRed : AppTheme.warningOrange,
            size: 28,
          ),
          const SizedBox(width: 10),
          Text(
            isDup ? 'Possible duplicate' : 'Pending ${pendingKindLabel(item.kind)}',
            style: const TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      content: Text(
        isDup
            ? 'An entry just like this is already on the server — ${dupDetail ?? 'same day, same amount.'}\n\nIt may be the same entry typed on another device. Send it anyway only if it is a genuine repeat.\n\nIt IS counted in the totals (marked Pending) until you decide — Discard takes it back off.'
            : 'This ${pendingKindLabel(item.kind)} of ${AppDateUtils.formatCurrency(item.amount)} is saved on this phone but not yet on the server — it will send when you are back online.\n\nIt IS counted in the totals (marked Pending) — the totals will stay the same once it lands.',
        style: const TextStyle(
          color: AppTheme.textSecondary,
          fontSize: 14,
          height: 1.4,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx, 'close'),
          child: const Text(
            'Close',
            style: TextStyle(color: GraphiteTheme.slate),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx, 'discard'),
          child: const Text(
            'Discard',
            style: TextStyle(color: AppTheme.errorRed),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor:
                isDup ? AppTheme.errorRed : AppTheme.warningOrange,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: () =>
              Navigator.pop(dialogCtx, isDup ? 'sendAnyway' : 'retry'),
          child: Text(
            isDup ? 'Send anyway' : 'Retry now',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    ),
  );
  if (action == null || action == 'close' || !context.mounted) return;
  if (action == 'discard') {
    svc.discardPending(item.key);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'Pending ${pendingKindLabel(item.kind)} of ${AppDateUtils.formatCurrency(item.amount)} discarded — it came off the totals. It was never on the server.'),
        backgroundColor: AppTheme.warningOrange,
      ),
    );
    return;
  }
  // Send-anyway and Retry both flush just this entry; the result is
  // judged on whether THIS entry is still pending afterwards, not on
  // the outbox total (other entries may still be queued).
  if (action == 'sendAnyway') {
    await svc.sendPendingAnyway(item.key);
  } else {
    await svc.retryPending(item.key);
  }
  if (!context.mounted) return;
  final remaining =
      svc.pendingOutbox.where((p) => p.key == item.key).firstOrNull;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        remaining == null
            ? 'Pending entry sent and confirmed on the server.'
            : remaining.duplicateSuspected
                ? 'Still held as a possible duplicate — tap the '
                    'pending row to decide: send anyway or discard.'
                : 'Still pending — will send when you are back online.',
      ),
      backgroundColor: remaining == null
          ? AppTheme.successGreen
          : AppTheme.warningOrange,
    ),
  );
}

/// Try to send the queued entries now instead of waiting for the
/// reconnect flush. Reports how many landed — and when what
/// remains is duplicate-held, says so instead of blaming the
/// connection (v2.7.205).
Future<void> retryPendingWritesNow(BuildContext context) async {
  final svc = context.read<FirebaseService>();
  final (:sent, :stillPending) = await svc.flushOutbox();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(pendingFlushSnackText(
        sent: sent,
        stillPending: stillPending,
        heldCount: pendingHeldCount(svc.pendingOutbox),
      )),
      backgroundColor:
          stillPending == 0 ? AppTheme.successGreen : AppTheme.warningOrange,
    ),
  );
}

/// What a pending banner tap does (v2.7.205): exactly one item
/// opens its decision dialog directly; several open a chooser
/// list leading to the same dialog. Before this, every banner tap
/// only retried the flush — and a duplicate-held item is skipped
/// by every flush, so the tap silently did nothing and Send
/// anyway / Discard were unreachable from the banner ("Cant do
/// anythung", 2026-12-17). [onItemTap] lets the khata sheet keep
/// its own balance-worded dialog.
Future<void> showPendingBannerAction(
  BuildContext context,
  List<PendingWrite> items, {
  Future<void> Function(BuildContext, PendingWrite)? onItemTap,
}) async {
  if (items.isEmpty) return;
  final open = onItemTap ?? showPendingWriteDialog;
  if (items.length == 1) {
    await open(context, items.single);
    return;
  }
  final picked = await showModalBottomSheet<PendingWrite>(
    context: context,
    backgroundColor: AppTheme.surfaceDark,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Pending entries',
              style: TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Tap one to retry, send anyway, or discard it.',
              style:
                  TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (_, i) {
                  final item = items[i];
                  final when = DateTime.tryParse(item.timestampIso);
                  final dateLabel = when == null
                      ? ''
                      : '${when.day}-${when.month}-${when.year}';
                  final who = item.customerName.trim();
                  return InkWell(
                    onTap: () => Navigator.pop(sheetCtx, item),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: item.duplicateSuspected
                              ? AppTheme.errorRed.withValues(alpha: 0.4)
                              : AppTheme.warningOrange
                                  .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${pendingKindLabel(item.kind)} · '
                                  '${AppDateUtils.formatCurrency(item.amount)}',
                                  style: const TextStyle(
                                    color: GraphiteTheme.ink,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (who.isNotEmpty || dateLabel.isNotEmpty)
                                  Text(
                                    [
                                      if (who.isNotEmpty) who,
                                      if (dateLabel.isNotEmpty) dateLabel,
                                    ].join(' · '),
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                      fontSize: 11,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          pendingChip(
                              duplicateSuspected: item.duplicateSuspected),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () async {
                  Navigator.pop(sheetCtx);
                  await retryPendingWritesNow(context);
                },
                child: const Text('Retry all now'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  await open(context, picked);
}

/// Plain-words label for a pending kind, for dialogs and banners.
String pendingKindLabel(PendingWriteKind kind) {
  switch (kind) {
    case PendingWriteKind.khataMoney:
    case PendingWriteKind.khataSaleLeg:
      return 'khata entry';
    case PendingWriteKind.sale:
      return 'sale';
    case PendingWriteKind.expense:
      return 'expense';
    case PendingWriteKind.cashMovement:
      return 'cash movement';
    case PendingWriteKind.vendorBill:
    case PendingWriteKind.vendorPo:
      return 'vendor bill';
    case PendingWriteKind.vendorPayment:
      return 'vendor payment';
    case PendingWriteKind.dailyClosing:
      return 'daily closing';
    case PendingWriteKind.countedPile:
      return 'counted pile';
  }
}

/// The small amber "Pending" chip used on pending rows in the
/// expense, cash, vendor and closing lists.
Widget pendingChip({bool duplicateSuspected = false}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: (duplicateSuspected ? AppTheme.errorRed : AppTheme.warningOrange)
          .withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(
        color: (duplicateSuspected
                ? AppTheme.errorRed
                : AppTheme.warningOrange)
            .withValues(alpha: 0.4),
      ),
    ),
    child: Text(
      duplicateSuspected ? 'Possible duplicate' : 'Pending',
      style: TextStyle(
        color: duplicateSuspected
            ? AppTheme.errorRed
            : AppTheme.warningOrange,
        fontSize: 10,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

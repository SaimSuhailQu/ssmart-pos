import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/ai_interpreter.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/utils/whatsapp_helper.dart';
import 'package:ssmart_pos_admin/core/utils/statement_pdf_helper.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/khata_photo_picker.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/khata_photo_review_sheet.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';

/// Full Customer Khata Statement & Details Modal Sheet.
/// For a name-only quick ledger, [customer] is the synthetic row built
/// by [QuickKhata.asCustomer] (phone empty, dbKey = quick key) and
/// [onPromote] is set: the sheet offers "Make full customer".
class CustomerKhataDetailsSheet extends StatefulWidget {
  final CustomerModel customer;
  final VoidCallback onAddEntry;

  /// Null for normal customers. Set for quick ledgers: tapping the
  /// promote action pops this sheet, then the caller runs promotion.
  final VoidCallback? onPromote;

  const CustomerKhataDetailsSheet({
    super.key,
    required this.customer,
    required this.onAddEntry,
    this.onPromote,
  });

  @override
  State<CustomerKhataDetailsSheet> createState() =>
      _CustomerKhataDetailsSheetState();
}

class _CustomerKhataDetailsSheetState
    extends State<CustomerKhataDetailsSheet> {
  CustomerModel get customer => widget.customer;

  /// Ledger stream created once in initState: creating it in build()
  /// would resubscribe — and replay every entry — on each rebuild.
  late final Stream<List<Map<String, dynamic>>> _khataStream;

  /// Khata photo (v2.7.155): the vision read runs inline on this
  /// sheet — a banner under the profile card while it reads, an
  /// error banner with Retry when it fails. [_keptPhotoBytes] keeps
  /// the photo so a retry re-reads it without retaking it.
  bool _readingPhoto = false;
  String? _photoReadError;
  List<int>? _keptPhotoBytes;
  List<Map<String, dynamic>>? _keptPhotoEntries;
  double? _keptPhotoBalance;

  /// Pending outbox (v2.7.183): the balance card adds the pending
  /// delta (a wasool deducts at once, marked Pending), so the sheet
  /// rebuilds whenever the outbox changes — a queue, a flush, or a
  /// discard moves the shown balance. The ledger stream is created
  /// once and is not resubscribed by the rebuild.
  late final ValueNotifier<int> _outboxVersion;
  VoidCallback? _outboxListener;

  @override
  void initState() {
    super.initState();
    // The ledger lives under the customer's DB node key (dbKey), not the
    // legacy numeric id: desktop-created customers use push keys, and
    // streaming under .id showed an empty ledger for them while writes
    // (which already use dbKey) landed elsewhere.
    _khataStream = context
        .read<FirebaseService>()
        .getCustomerKhataStream(widget.customer.dbKey);
    _outboxVersion = context.read<FirebaseService>().outboxVersion;
    _outboxListener = () {
      if (mounted) setState(() {});
    };
    _outboxVersion.addListener(_outboxListener!);
  }

  @override
  void dispose() {
    if (_outboxListener != null) {
      _outboxVersion.removeListener(_outboxListener!);
    }
    super.dispose();
  }

  /// Photograph this customer's paper khata page (v2.7.155): pick
  /// the photo, read it with the vision models (Gemini first,
  /// NVIDIA fallback — the same as the bill photo), and open the
  /// confirm card. The detail sheet stays open underneath: the
  /// review sheet stacks on top of it, and on Confirm the stream
  /// re-emits the new entries. Nothing is written until the review
  /// card's Confirm.
  Future<void> _photographKhataPage(
    List<Map<String, dynamic>> entries,
    double displayBalance,
  ) async {
    // Shared picker (the list screen uses the same one): camera or
    // gallery, then the photo bytes — null when backed out or failed.
    final bytes = await pickKhataPhotoImage(context);
    if (bytes == null || !mounted) return;
    _keptPhotoEntries = entries;
    _keptPhotoBalance = displayBalance;
    await _readKhataPhoto(bytes);
  }

  /// Run the vision read on [bytes] and open the confirm card.
  /// A failure leaves an error banner with a Retry that re-reads
  /// the kept bytes — the photo is never retaken for a read failure.
  /// No AI key saved is a plain message, never a silent nothing.
  Future<void> _readKhataPhoto(List<int> bytes) async {
    setState(() {
      _readingPhoto = true;
      _photoReadError = null;
      _keptPhotoBytes = bytes;
    });
    KhataPhotoRead? read;
    Object? failure;
    try {
      read = await AiCommandInterpreter.readKhataPhoto(bytes);
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() => _readingPhoto = false);
    if (read == null && failure == null) {
      setState(() => _photoReadError =
          'Add your Gemini or NVIDIA key in Settings → AI Settings to read photos.');
      return;
    }
    if (failure != null) {
      setState(
          () => _photoReadError = 'Could not read the page — $failure');
      return;
    }
    final entries = _keptPhotoEntries;
    final balance = _keptPhotoBalance;
    if (entries == null || balance == null) return;
    // The review sheet pops itself on Confirm (completeSheetSave)
    // and reports the save on this sheet; the stream re-emits the
    // new entries, so there is nothing to do with the result here.
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => KhataPhotoReviewSheet(
        allCustomers:
            context.read<FirebaseService>().cachedCustomers ?? const [],
        knownCustomer: customer,
        knownBalance: balance,
        knownLedgerEntries: entries,
        read: read!,
        photoBytes: bytes,
        screenContext: context,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firebaseService = context.read<FirebaseService>();
    final hasDebt = customer.balance > 0;

    return ThemedSheetSurface(
      topRadius: 24,
      child: Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: const BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Header / Drag Indicator
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: GraphiteTheme.slateDim.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Customer Profile Card
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: hasDebt ? GraphiteTheme.redAccent.withValues(alpha: 0.15) : GraphiteTheme.platinumFaint,
                  child: Icon(
                    CupertinoIcons.person_fill,
                    color: hasDebt ? GraphiteTheme.redAccent : GraphiteTheme.platinum,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        customer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GraphiteTheme.bodyStrong.copyWith(fontSize: 19),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          const Icon(CupertinoIcons.phone, size: 13, color: GraphiteTheme.slate),
                          const SizedBox(width: 4),
                          // Flexible so a long free-text phone (two
                          // numbers) ellipsizes instead of overflowing
                          // the header row (v2.7.203).
                          Flexible(
                            child: Text(
                              customer.phone.isNotEmpty ? customer.phone : 'No Phone',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: GraphiteTheme.slate, fontSize: 13),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Icon(CupertinoIcons.star_fill, size: 13, color: GraphiteTheme.platinum),
                          const SizedBox(width: 4),
                          Text(
                            '${customer.points} pts',
                            style: const TextStyle(color: GraphiteTheme.platinum, fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(CupertinoIcons.xmark_circle_fill, color: GraphiteTheme.slate, size: 28),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // Khata photo (v2.7.155): reading state / read error, inline
          // under the profile card. Retry re-reads the kept bytes.
          if (_readingPhoto)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      color: GraphiteTheme.platinum,
                      strokeWidth: 2,
                    ),
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Reading the khata page…',
                    style:
                        TextStyle(color: GraphiteTheme.slate, fontSize: 13),
                  ),
                ],
              ),
            ),
          if (_photoReadError != null)
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: GraphiteTheme.errorRed.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _photoReadError!,
                        style: const TextStyle(
                            color: GraphiteTheme.errorRed, fontSize: 13),
                      ),
                    ),
                    if (_keptPhotoBytes != null &&
                        _keptPhotoEntries != null &&
                        _keptPhotoBalance != null)
                      TextButton(
                        onPressed: () =>
                            _readKhataPhoto(_keptPhotoBytes!),
                        child: const Text('Retry',
                            style: TextStyle(
                                color: GraphiteTheme.platinum,
                                fontWeight: FontWeight.bold)),
                      ),
                  ],
                ),
              ),
            ),

          // Stream of ledger entries & live balance calculation
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _khataStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator(color: GraphiteTheme.platinum));
                }

                final entries = snapshot.data ?? [];

                // Authoritative live balance from entries (single shared
                // helper; the stream already filters tombstoned entries).
                final double computedBalance =
                    khataBalanceFromEntries(entries);

                // Confirmed balance: the ledger when it has entries,
                // else the stored balance. The DISPLAYED balance adds
                // the pending delta (v2.7.183: a pending wasool deducts
                // at once, marked Pending — never "saved"). Same
                // helper as the list screen, so the two can never
                // disagree. A pending row whose key the server already
                // holds (landed while its removal was in flight) is
                // already inside the confirmed balance — its delta
                // must not be added a second time.
                final double baseBalance =
                    entries.isNotEmpty ? computedBalance : customer.balance;
                final pending = firebaseService
                    .pendingForCustomer(customer.dbKey);
                final serverKeys = <String>{
                  for (final e in entries)
                    e['key']?.toString() ??
                        e['sync_id']?.toString() ??
                        e['id']?.toString() ??
                        '',
                };
                final livePending = pending
                    .where((p) => !serverKeys.contains(p.key))
                    .toList();
                final pendingDelta = pendingKhataDelta(livePending);
                final displayBalance = baseBalance + pendingDelta;
                final bool hasCurrentDebt = displayBalance > 0;
                final hasPending = livePending.isNotEmpty;
                final pendingNote = pendingDelta == 0
                    ? 'Includes pending entries not yet on the server'
                    : 'Includes ${AppDateUtils.formatCurrency(pendingDelta.abs())} pending ${pendingDelta < 0 ? 'wasool' : 'udhaar'} — not yet on the server';

                return Column(
                  children: [
                    // Total Balance Overview Bar — Noir Graphite Platinum Card
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: GraphiteTheme.heroGradient,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: hasCurrentDebt ? GraphiteTheme.redAccent.withValues(alpha: 0.3) : GraphiteTheme.platinumBorder,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.4),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Expanded so the amount column never squeezes
                            // the action buttons off the right edge.
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      hasCurrentDebt
                                          ? 'TOTAL UDHAAR (DUE BALANCE)'
                                          : 'ACCOUNT BALANCE',
                                      style: GraphiteTheme.eyebrow.copyWith(
                                        color: hasCurrentDebt ? GraphiteTheme.redAccent : GraphiteTheme.slate,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text('Rs. ', style: GraphiteTheme.heroCurrency),
                                        Text(
                                          AppDateUtils.formatAmount(displayBalance),
                                          style: GraphiteTheme.heroAmount.copyWith(
                                            fontSize: 28,
                                            color: hasCurrentDebt ? GraphiteTheme.redAccent : GraphiteTheme.platinumLight,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // Pending-inclusive balance (v2.7.183):
                                  // the figure above already counts
                                  // pending entries — this marker says
                                  // so, in plain words, until they land.
                                  if (hasPending)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppTheme.warningOrange
                                                  .withValues(alpha: 0.2),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                  color: AppTheme
                                                      .warningOrange
                                                      .withValues(alpha: 0.5)),
                                            ),
                                            child: const Text(
                                              'PENDING',
                                              style: TextStyle(
                                                  color: AppTheme
                                                      .warningOrange,
                                                  fontSize: 10,
                                                  fontWeight:
                                                      FontWeight.bold),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              pendingNote,
                                              style: const TextStyle(
                                                  color: AppTheme
                                                      .warningOrange,
                                                  fontSize: 11),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (customer.phone.isNotEmpty)
                                  _sheetAction(
                                    backgroundColor: const Color(0xFF25D366),
                                    icon: const Icon(
                                      CupertinoIcons.chat_bubble_2_fill,
                                      color: GraphiteTheme.platinumLight,
                                      size: 19,
                                    ),
                                    tooltip: 'Send WhatsApp Reminder',
                                    onPressed: (_) => WhatsAppHelper
                                        .sendCustomerKhataReminder(
                                      customer: customer
                                          .copyWith(balance: displayBalance),
                                    ),
                                  ),
                                if (widget.onPromote != null) ...[
                                  const SizedBox(width: 6),
                                  _sheetAction(
                                    backgroundColor: GraphiteTheme.platinum,
                                    icon: const Icon(
                                      CupertinoIcons
                                          .person_crop_circle_badge_plus,
                                      color: GraphiteTheme.graphiteDeep,
                                      size: 19,
                                    ),
                                    tooltip: 'Make full customer',
                                    onPressed: (_) {
                                      Navigator.pop(context);
                                      widget.onPromote!();
                                    },
                                  ),
                                ],
                                const SizedBox(width: 6),
                                _sheetAction(
                                  backgroundColor: GraphiteTheme.cardSurface,
                                  borderColor: GraphiteTheme.cardBorder,
                                  icon: const Icon(
                                    CupertinoIcons.arrow_up_doc_fill,
                                    color: GraphiteTheme.platinum,
                                    size: 19,
                                  ),
                                  tooltip:
                                      'Export PDF & Share (WhatsApp, Email…)',
                                  onPressed: (btnContext) async {
                                    try {
                                      await StatementPdfHelper.shareCustomerKhata(
                                        customerName: customer.name,
                                        phone: customer.phone,
                                        balance: displayBalance,
                                        entries: entries,
                                        sharePositionOrigin:
                                            StatementPdfHelper.shareOriginFromContext(btnContext),
                                      );
                                    } catch (err) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content:
                                                Text('Could not generate PDF: $err'),
                                            backgroundColor: GraphiteTheme.errorRed,
                                          ),
                                        );
                                      }
                                    }
                                  },
                                ),
                                const SizedBox(width: 6),
                                _sheetAction(
                                  backgroundColor: GraphiteTheme.cardSurface,
                                  borderColor: GraphiteTheme.cardBorder,
                                  icon: const Icon(
                                    CupertinoIcons.camera_fill,
                                    color: GraphiteTheme.platinum,
                                    size: 19,
                                  ),
                                  tooltip: 'Photograph khata page',
                                  onPressed: (_) => _photographKhataPage(
                                    entries,
                                    displayBalance,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                _sheetAction(
                                  backgroundColor: GraphiteTheme.platinum,
                                  icon: const Icon(
                                    CupertinoIcons.plus,
                                    color: GraphiteTheme.graphiteDeep,
                                    size: 19,
                                  ),
                                  tooltip: 'Add Khata Entry',
                                  onPressed: (_) {
                                    Navigator.pop(context);
                                    widget.onAddEntry();
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 8),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          Icon(CupertinoIcons.list_bullet_below_rectangle, size: 16, color: AppTheme.primaryCyan),
                          SizedBox(width: 6),
                          Text(
                            'Khata Statement / Audit History',
                            style: TextStyle(
                              color: GraphiteTheme.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Entries List — pending outbox rows (v2.7.178)
                    // merge in for display only; the balance card above
                    // is confirmed + pending delta (v2.7.183), never a
                    // sum over these merged rows — that would
                    // double-count once an entry lands.
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: context
                            .read<FirebaseService>()
                            .outboxVersion,
                        builder: (context, _, __) {
                          final pending = context
                              .read<FirebaseService>()
                              .pendingForCustomer(customer.dbKey);
                          final dupCount = pending
                              .where((p) => p.duplicateSuspected)
                              .length;
                          final shownEntries = mergeLedgerRows(
                            entries,
                            pending,
                          );
                          return Column(
                            children: [
                              if (pending.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      20, 0, 20, 8),
                                  child: InkWell(
                                    // Tap opens the decision dialog
                                    // (chooser when several) — retry-
                                    // only was a silent dead end for
                                    // a duplicate-held entry
                                    // (v2.7.205).
                                    onTap: () => showPendingBannerAction(
                                      context,
                                      pending,
                                      onItemTap: (ctx, item) =>
                                          _showPendingEntryDialog(
                                        ctx,
                                        item.toLedgerRow() ??
                                            {
                                              'key': item.key,
                                              'type': item.type,
                                              'amount': item.amount,
                                              'timestamp':
                                                  item.timestampIso,
                                            },
                                      ),
                                    ),
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: AppTheme.warningOrange
                                            .withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                            color: AppTheme.warningOrange
                                                .withValues(alpha: 0.4)),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(CupertinoIcons.clock,
                                              size: 16,
                                              color: AppTheme.warningOrange),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              pendingBannerText(
                                                count: pending.length,
                                                heldCount: dupCount,
                                                singularNoun: 'entry',
                                                pluralNoun: 'entries',
                                              ),
                                              style: const TextStyle(
                                                  color:
                                                      AppTheme.warningOrange,
                                                  fontSize: 12,
                                                  fontWeight:
                                                      FontWeight.bold),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: shownEntries.isEmpty
                                    ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(CupertinoIcons.doc_text, size: 48, color: GraphiteTheme.platinum.withValues(alpha: 0.2)),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'No individual audit transactions recorded yet.',
                                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                              itemCount: shownEntries.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final e = shownEntries[index];
                                final entryKey = e['key']?.toString() ?? e['sync_id']?.toString() ?? e['id']?.toString() ?? 'entry_$index';
                                final isPayment = (e['type']?.toString().toUpperCase() ?? 'LOAN') == 'PAYMENT';
                                final double amount = (e['amount'] is num)
                                    ? (e['amount'] as num).toDouble()
                                    : (double.tryParse(e['amount']?.toString() ?? '0') ?? 0.0);
                                final String notes = e['notes']?.toString() ?? '';
                                final String timestamp = e['timestamp']?.toString() ?? '';
                                final String paymentMethod = displayPaymentMethod(e['payment_method']?.toString() ?? 'Cash');

                                final parsedTime = AppDateUtils.parseDateTime(timestamp) ?? DateTime.now();

                                // The edit lock runs from when the entry was
                                // RECORDED, not the day it belongs to:
                                // backdated entries carry a past date in
                                // `timestamp`. Display below still uses
                                // parsedTime (the entry date).
                                final recordedTime = khataEntryRecordedAt(e, entryKey: entryKey) ?? parsedTime;

                                // Pending outbox row (v2.7.178): not on
                                // the server yet — no swipe-delete, no
                                // edit, tap opens Retry / Discard.
                                final bool isPending = e['pending'] == true;
                                final bool isEditable = DateTime.now().difference(recordedTime.isUtc ? recordedTime.toLocal() : recordedTime).inMinutes <= 30 && !isPending;
                                final int minsRemaining = (30 - DateTime.now().difference(recordedTime.isUtc ? recordedTime.toLocal() : recordedTime).inMinutes).clamp(0, 30);

                                return GestureDetector(
                                  // Pending row: tap opens Retry /
                                  // Discard; a saved row passes the tap
                                  // through (no-op handler).
                                  onTap: isPending
                                      ? () =>
                                          _showPendingEntryDialog(context, e)
                                      : null,
                                  child: Dismissible(
                                  key: ValueKey('khata_${entryKey}_$index'),
                                  direction: isPending
                                      ? DismissDirection.none
                                      : DismissDirection.endToStart,
                                  confirmDismiss: (direction) async {
                                    HapticFeedback.mediumImpact();
                                    final bool? confirmed = await showDialog<bool>(
                                      context: context,
                                      builder: (dialogCtx) => AlertDialog(
                                        backgroundColor: GraphiteTheme.modalFill,
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                        title: const Row(
                                          children: [
                                            Icon(CupertinoIcons.trash_circle_fill, color: AppTheme.errorRed, size: 28),
                                            SizedBox(width: 10),
                                            Text(
                                              'Delete Khata Entry?',
                                              style: TextStyle(color: GraphiteTheme.ink, fontSize: 18, fontWeight: FontWeight.bold),
                                            ),
                                          ],
                                        ),
                                        content: Text(
                                          'Are you sure you want to delete this ${isPayment ? 'Wasool (Payment)' : 'Udhaar (Loan)'} entry of ${AppDateUtils.formatCurrency(amount)}?\n\nThis will adjust the customer balance and ledger permanently.',
                                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 14, height: 1.4),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.pop(dialogCtx, false),
                                            child: const Text('Cancel', style: TextStyle(color: GraphiteTheme.slate)),
                                          ),
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: AppTheme.errorRed,
                                              foregroundColor: Colors.black,
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                            ),
                                            onPressed: () => Navigator.pop(dialogCtx, true),
                                            child: const Text('Delete Entry', style: TextStyle(fontWeight: FontWeight.bold)),
                                          ),
                                        ],
                                      ),
                                    );

                                    if (confirmed == true) {
                                      try {
                                        final String? rawKey = e['raw_key']?.toString();
                                        await firebaseService.deleteKhataTransaction(
                                          customerId: customer.dbKey,
                                          entryKey: entryKey,
                                          rawKey: rawKey,
                                        );
                                        HapticFeedback.heavyImpact();
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              content: Text('Entry deleted. Balance recalculated.'),
                                              backgroundColor: AppTheme.errorRed,
                                              behavior: SnackBarBehavior.floating,
                                              duration: Duration(seconds: 2),
                                            ),
                                          );
                                        }
                                        return true;
                                      } catch (err) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text('Failed to delete entry: $err'),
                                              backgroundColor: AppTheme.errorRed,
                                            ),
                                          );
                                        }
                                        return false;
                                      }
                                    }
                                    return false;
                                  },
                                  background: Container(
                                    alignment: Alignment.centerRight,
                                    padding: const EdgeInsets.only(right: 20),
                                    decoration: BoxDecoration(
                                      color: AppTheme.errorRed.withValues(alpha: 0.9),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Icon(CupertinoIcons.trash_fill, color: Colors.white, size: 22),
                                        SizedBox(width: 8),
                                        Text(
                                          'Delete Entry',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: AppTheme.cardBackground,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: isPending
                                            ? AppTheme.warningOrange.withValues(alpha: 0.4)
                                            : isPayment
                                                ? AppTheme.successGreen.withValues(alpha: 0.2)
                                                : GraphiteTheme.redAccent.withValues(alpha: 0.2),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: isPayment ? AppTheme.successGreen.withValues(alpha: 0.15) : GraphiteTheme.redAccent.withValues(alpha: 0.15),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Icon(
                                            isPayment ? CupertinoIcons.arrow_down_left : CupertinoIcons.arrow_up_right,
                                            color: isPayment ? AppTheme.successGreen : GraphiteTheme.redAccent,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Wrap(
                                                  crossAxisAlignment: WrapCrossAlignment.center,
                                                  spacing: 6,
                                                  runSpacing: 2,
                                                  children: [
                                                    Text(
                                                      isPayment ? 'Wasool / Payment Recv' : 'Udhaar Given (Loan)',
                                                      style: TextStyle(
                                                        color: isPayment ? AppTheme.successGreen : GraphiteTheme.redAccent,
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                    // Pending outbox row:
                                                    // amber chip — it IS
                                                    // counted in the
                                                    // balance above,
                                                    // marked Pending,
                                                    // until it lands.
                                                    if (isPending)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                        decoration: BoxDecoration(
                                                          color: AppTheme.warningOrange.withValues(alpha: 0.15),
                                                          borderRadius: BorderRadius.circular(4),
                                                          border: Border.all(color: AppTheme.warningOrange.withValues(alpha: 0.4), width: 0.5),
                                                        ),
                                                        child: const Text(
                                                          'Pending',
                                                          style: TextStyle(color: AppTheme.warningOrange, fontSize: 9, fontWeight: FontWeight.bold),
                                                        ),
                                                      ),
                                                    // Flush-time duplicate
                                                    // flag (v2.7.178):
                                                    // another device may
                                                    // have entered the
                                                    // same entry — red,
                                                    // so it stands out
                                                    // from plain pending.
                                                    if (isPending &&
                                                        e['duplicateSuspected'] == true)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                        decoration: BoxDecoration(
                                                          color: AppTheme.errorRed.withValues(alpha: 0.15),
                                                          borderRadius: BorderRadius.circular(4),
                                                          border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.4), width: 0.5),
                                                        ),
                                                        child: const Text(
                                                          'Possible duplicate',
                                                          style: TextStyle(color: AppTheme.errorRed, fontSize: 9, fontWeight: FontWeight.bold),
                                                        ),
                                                      ),
                                                    // Payment method shown as a
                                                    // compact chip so the title
                                                    // stays on a single line.
                                                    if (isPayment)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                        decoration: BoxDecoration(
                                                          color: AppTheme.successGreen.withValues(alpha: 0.12),
                                                          borderRadius: BorderRadius.circular(4),
                                                          border: Border.all(color: AppTheme.successGreen.withValues(alpha: 0.3), width: 0.5),
                                                        ),
                                                        child: Text(
                                                          paymentMethod,
                                                          style: const TextStyle(
                                                            color: AppTheme.textSecondary,
                                                            fontSize: 9,
                                                            fontWeight: FontWeight.bold,
                                                          ),
                                                        ),
                                                      ),
                                                    // v2.7.97: the Wasool period —
                                                    // which credit this Wasool
                                                    // repays — as a chip next to
                                                    // the method. Only when the
                                                    // entry recorded it; legacy
                                                    // entries carry no field and
                                                    // show no chip (their period
                                                    // is the read-time match in
                                                    // Daily Cash, not a record).
                                                    if (isPayment &&
                                                        (e['wasool_for']?.toString() == 'today' ||
                                                            e['wasool_for']?.toString() == 'older'))
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                        decoration: BoxDecoration(
                                                          color: AppTheme.primaryBlue.withValues(alpha: 0.12),
                                                          borderRadius: BorderRadius.circular(4),
                                                          border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.3), width: 0.5),
                                                        ),
                                                        child: Text(
                                                          e['wasool_for']?.toString() == 'today'
                                                              ? 'Today’s credit'
                                                              : 'Older credit',
                                                          style: const TextStyle(
                                                            color: AppTheme.textSecondary,
                                                            fontSize: 9,
                                                            fontWeight: FontWeight.bold,
                                                          ),
                                                        ),
                                                      ),
                                                    if (isEditable)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                        decoration: BoxDecoration(
                                                          color: AppTheme.primaryCyan.withValues(alpha: 0.15),
                                                          borderRadius: BorderRadius.circular(4),
                                                          border: Border.all(color: AppTheme.primaryCyan.withValues(alpha: 0.3), width: 0.5),
                                                        ),
                                                        child: Text(
                                                          '${minsRemaining}m edit',
                                                          style: const TextStyle(color: AppTheme.primaryCyan, fontSize: 9, fontWeight: FontWeight.bold),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                if (notes.isNotEmpty) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    notes,
                                                    style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                                                    maxLines: 2,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ],
                                                const SizedBox(height: 2),
                                                Text(
                                                  AppDateUtils.formatDateTime(parsedTime),
                                                  style: const TextStyle(color: GraphiteTheme.slateDim, fontSize: 11),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment: Alignment.centerRight,
                                                child: Text(
                                                  '${isPayment ? '-' : '+'}${AppDateUtils.formatCurrency(amount)}',
                                                  style: TextStyle(
                                                    color: isPayment ? AppTheme.successGreen : GraphiteTheme.redAccent,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    fontFeatures: const [FontFeature.tabularFigures()],
                                                  ),
                                                ),
                                              ),
                                              if (isEditable) ...[
                                                const SizedBox(height: 4),
                                                GestureDetector(
                                                  onTap: () => _showEditEntryDialog(
                                                    context,
                                                    firebaseService: firebaseService,
                                                    customerId: customer.dbKey,
                                                    entry: e,
                                                    recordedTime: recordedTime,
                                                  ),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: GraphiteTheme.cardSurface,
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: GraphiteTheme.cardBorder, width: 0.5),
                                                    ),
                                                    child: const Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        Icon(CupertinoIcons.pencil, size: 11, color: GraphiteTheme.ink),
                                                        SizedBox(width: 3),
                                                        Text('Edit', style: TextStyle(color: GraphiteTheme.ink, fontSize: 10, fontWeight: FontWeight.bold)),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                );
                              },
                            ),
                          ),
                        ],
                      );
                    },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ));
  }

  /// Compact filled action button (WhatsApp / PDF / Add) that shrink-wraps to
  /// its icon so three of them always fit inside the balance bar.
  static Widget _sheetAction({
    required Color backgroundColor,
    Color? borderColor,
    required Widget icon,
    required String tooltip,
    required void Function(BuildContext) onPressed,
  }) {
    return Builder(
      builder: (btnContext) => IconButton.filled(
        style: IconButton.styleFrom(
          backgroundColor: backgroundColor,
          side: borderColor != null ? BorderSide(color: borderColor) : null,
          minimumSize: const Size(38, 38),
          maximumSize: const Size(38, 38),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: icon,
        tooltip: tooltip,
        onPressed: () => onPressed(btnContext),
      ),
    );
  }

  /// Pending banner tap (v2.7.178): try to send the queued entries
  /// now instead of waiting for the reconnect flush.
  Future<void> _retryPendingNow(
      BuildContext context, List<PendingWrite> pending) async {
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
        backgroundColor: stillPending == 0
            ? AppTheme.successGreen
            : AppTheme.warningOrange,
      ),
    );
  }

  /// Tap on a pending row (v2.7.178): Retry now (flushes just this
  /// entry), Discard (drops it from the outbox — it never landed, so
  /// nothing is lost from the server), or Close. When the flush
  /// flagged the entry as a possible duplicate (same entry entered
  /// on another device while this phone was offline), the dialog
  /// leads with that and the primary action is "Send anyway" — a
  /// genuine repeat — instead of Retry.
  Future<void> _showPendingEntryDialog(
      BuildContext context, Map<String, dynamic> entry) async {
    final key = entry['key']?.toString() ??
        entry['sync_id']?.toString() ??
        entry['id']?.toString() ??
        '';
    final isPayment =
        (entry['type']?.toString().toUpperCase() ?? 'LOAN') == 'PAYMENT';
    final amount = (entry['amount'] is num)
        ? (entry['amount'] as num).toDouble()
        : (double.tryParse(entry['amount']?.toString() ?? '0') ?? 0.0);
    final svc = context.read<FirebaseService>();
    final pendingItem =
        svc.pendingOutbox.where((p) => p.key == key).firstOrNull;
    final isDup = pendingItem?.duplicateSuspected == true;
    final dupDetail = pendingItem?.duplicateDetail;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: GraphiteTheme.modalFill,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(CupertinoIcons.clock,
                color: isDup ? AppTheme.errorRed : AppTheme.warningOrange,
                size: 28),
            const SizedBox(width: 10),
            Text(isDup ? 'Possible duplicate' : 'Pending entry',
                style: const TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 18,
                    fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          isDup
              ? 'An entry just like this is already on the server — ${dupDetail ?? 'same day, same amount, same direction.'}\n\nIt may be the same entry typed on another device. Send it anyway only if it is a genuine repeat.\n\nIt IS counted in the balance above (marked Pending) until you decide — Discard takes it back off.'
              : 'This ${isPayment ? 'Wasool' : 'Udhaar'} of ${AppDateUtils.formatCurrency(amount)} is saved on this phone but not yet on the server — it will send when you are back online.\n\nIt IS counted in the balance above (marked Pending) — the balance will stay the same once it lands.',
          style: const TextStyle(
              color: AppTheme.textSecondary, fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'close'),
            child: const Text('Close',
                style: TextStyle(color: GraphiteTheme.slate)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, 'discard'),
            child: const Text('Discard',
                style: TextStyle(color: AppTheme.errorRed)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isDup
                  ? AppTheme.errorRed
                  : AppTheme.warningOrange,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () =>
                Navigator.pop(dialogCtx, isDup ? 'sendAnyway' : 'retry'),
            child: Text(isDup ? 'Send anyway' : 'Retry now',
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (action == null || action == 'close' || !context.mounted) return;
    if (action == 'discard') {
      svc.discardPending(key);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Pending ${isPayment ? 'wasool' : 'udhaar'} of ${AppDateUtils.formatCurrency(amount)} discarded — it came off the balance. It was never on the server.'),
          backgroundColor: AppTheme.warningOrange,
        ),
      );
      return;
    }
    // Send-anyway and Retry both flush just this entry; the result
    // is judged on whether THIS entry is still pending afterwards,
    // not on the outbox total (other entries may still be queued).
    if (action == 'sendAnyway') {
      await svc.sendPendingAnyway(key);
    } else {
      await svc.retryPending(key);
    }
    if (!context.mounted) return;
    final stillThere = svc.pendingOutbox.any((p) => p.key == key);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          stillThere
              ? 'Still pending — will send when you are back online.'
              : 'Pending entry sent and confirmed on the server.',
        ),
        backgroundColor:
            stillThere ? AppTheme.warningOrange : AppTheme.successGreen,
      ),
    );
  }

  void _showEditEntryDialog(
    BuildContext context, {
    required FirebaseService firebaseService,
    required String customerId,
    required Map<String, dynamic> entry,
    // Recording moment, NOT the entry date: the 30-minute gate runs
    // from when the entry was recorded (see khataEntryRecordedAt).
    required DateTime recordedTime,
  }) {
    final diff = DateTime.now().difference(recordedTime.isUtc ? recordedTime.toLocal() : recordedTime);
    if (diff.inMinutes > 30) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This entry was recorded more than 30 minutes ago and cannot be edited.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    // v2.7.141: the screen's context, captured BEFORE the sheet opens.
    // Inside the sheet the StatefulBuilder's builder parameter is also
    // named `context` and shadows this one — post-save feedback must
    // use [screenContext], never the sheet's own context (it is
    // unmounted by the pop, which made the old success snackbar dead).
    final screenContext = context;

    final entryKey = entry['key']?.toString() ?? entry['sync_id']?.toString() ?? entry['id']?.toString() ?? '';
    final isPayment = (entry['type']?.toString().toUpperCase() ?? 'LOAN') == 'PAYMENT';
    final double currentAmt = (entry['amount'] is num)
        ? (entry['amount'] as num).toDouble()
        : (double.tryParse(entry['amount']?.toString() ?? '0') ?? 0.0);

    final amountCtrl = TextEditingController(text: currentAmt > 0 ? currentAmt.toStringAsFixed(0) : '');
    final notesCtrl = TextEditingController(text: entry['notes']?.toString() ?? '');
    String paymentMethod = entry['payment_method']?.toString() ?? 'Cash';
    // v2.7.96: a cash loan can change its source here too. A non-cash
    // loan ('Credit / Loan' from the desktop, 'Khata (Udhaar)' goods)
    // keeps no method UI and no method write — today's behaviour.
    const loanMethods = [
      'Cash',
      'Bank Transfer',
      'JazzCash / EasyPaisa',
      'Card',
    ];
    final loanCashSource = cashSourceForMethod(paymentMethod);
    final bool loanMethodEditable = !isPayment &&
        (loanCashSource != null || loanMethods.contains(paymentMethod));
    String loanMethod = loanCashSource != null
        ? 'Cash'
        : (loanMethods.contains(paymentMethod) ? paymentMethod : 'Cash');
    CashSource cashSource = loanCashSource ?? CashSource.today;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          decoration: const BoxDecoration(
            color: AppTheme.surfaceDark,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + AppTheme.spacingL,
            top: AppTheme.spacingL,
            left: AppTheme.spacingL,
            right: AppTheme.spacingL,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(CupertinoIcons.pencil_circle_fill, color: AppTheme.primaryCyan, size: 24),
                        const SizedBox(width: 8),
                        Text(
                          'Edit ${isPayment ? 'Wasool' : 'Udhaar'} Entry',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: GraphiteTheme.ink),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(CupertinoIcons.xmark_circle_fill, color: AppTheme.textSecondary),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Entries can be edited within 30 minutes to correct accidental mistakes.',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: AppTheme.spacingM),

                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  autofocus: true,
                  style: const TextStyle(color: GraphiteTheme.ink, fontSize: 18, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    labelText: 'Corrected Amount (PKR) *',
                    prefixIcon: const Icon(CupertinoIcons.money_dollar),
                    filled: true,
                    fillColor: GraphiteTheme.inputFill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
                    ),
                  ),
                ),
                const SizedBox(height: AppTheme.spacingM),

                if (isPayment || loanMethodEditable) ...[
                  DropdownButtonFormField<String>(
                    initialValue: isPayment
                        ? (loanMethods.contains(paymentMethod)
                            ? paymentMethod
                            : 'Cash')
                        : loanMethod,
                    dropdownColor: AppTheme.surfaceDark,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      labelText: 'Payment Method',
                      prefixIcon: const Icon(CupertinoIcons.creditcard),
                      filled: true,
                      fillColor: GraphiteTheme.inputFill,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                      DropdownMenuItem(value: 'Bank Transfer', child: Text('Bank Transfer / Online')),
                      DropdownMenuItem(value: 'JazzCash / EasyPaisa', child: Text('JazzCash / EasyPaisa')),
                      DropdownMenuItem(value: 'Card', child: Text('Card')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setModalState(() {
                          if (isPayment) {
                            paymentMethod = val;
                          } else {
                            loanMethod = val;
                          }
                        });
                      }
                    },
                  ),
                  // v2.7.96: a cash loan asks its source — today's cash
                  // or yesterday's (saved) cash. Wasool never asks.
                  if (!isPayment && loanMethod == 'Cash')
                    CashSourceSelector(
                      value: cashSource,
                      onChanged: (source) =>
                          setModalState(() => cashSource = source),
                    ),
                  const SizedBox(height: AppTheme.spacingM),
                ],

                TextField(
                  controller: notesCtrl,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'Description / Notes',
                    prefixIcon: const Icon(CupertinoIcons.doc_text),
                    filled: true,
                    fillColor: GraphiteTheme.inputFill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
                    ),
                  ),
                ),
                const SizedBox(height: AppTheme.spacingL),

                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryCyan,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                  label: const Text('Save Correction', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  onPressed: () async {
                    final newAmt = double.tryParse(amountCtrl.text.trim()) ?? 0;
                    if (newAmt <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Please enter an amount greater than 0'), backgroundColor: AppTheme.errorRed),
                      );
                      return;
                    }

                    // v2.7.96: a loan edit can change its cash source;
                    // the pile guard applies to the new saved amount
                    // (the old amount is added back — it is already
                    // counted in the loaded pile when it was saved).
                    // This check runs BEFORE the pop (its confirm dialog
                    // needs the sheet), the save itself runs after it.
                    String? effectiveLoanMethod;
                    try {
                      if (loanMethodEditable) {
                        effectiveLoanMethod = loanMethod == 'Cash'
                            ? cashMethodForSource(cashSource)
                            : loanMethod;
                        if (isPreviousDayCashMethod(effectiveLoanMethod)) {
                          final entryDay = DateTime.tryParse(
                                (entry['timestamp']?.toString() ?? '')
                                    .replaceAll(' ', 'T'),
                              ) ??
                              DateTime.now();
                          final pile = await loadAvailableSavedCashPile(
                            firebaseService,
                            entryDay,
                          );
                          if (pile != null) {
                            final effectivePile = pile +
                                (isPreviousDayCashMethod(paymentMethod)
                                    ? currentAmt
                                    : 0);
                            if (!await confirmSavedCashPile(
                              context,
                              amount: newAmt,
                              pile: effectivePile,
                            )) {
                              return;
                            }
                          }
                        }
                      }
                    } catch (e) {
                      if (!ctx.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text('Failed to update: $e'),
                            backgroundColor: AppTheme.errorRed),
                      );
                      return;
                    }

                    // v2.7.141: the sheet snaps shut first, the update
                    // runs after it, and the result lands on the live
                    // screen. The update itself is idempotent (same
                    // amount/notes written twice is the same row), so
                    // a retry is safe.
                    await completeSheetSave<void>(
                      sheetContext: ctx,
                      screenContext: screenContext,
                      savingMessage: 'Saving correction…',
                      failedMessage: 'Failed to update',
                      save: () => firebaseService.updateKhataTransaction(
                        customerId: customerId,
                        entryKey: entryKey,
                        newAmount: newAmt,
                        notes: notesCtrl.text.trim().isNotEmpty
                            ? notesCtrl.text.trim()
                            : null,
                        paymentMethod:
                            isPayment ? paymentMethod : effectiveLoanMethod,
                      ),
                      onSaved: (_) async {
                        if (!screenContext.mounted) return;
                        ScaffoldMessenger.of(screenContext).showSnackBar(
                          SnackBar(
                            content: Text(
                                '✅ Khata entry updated to ${AppDateUtils.formatCurrency(newAmt)}!'),
                            backgroundColor: AppTheme.successGreen,
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

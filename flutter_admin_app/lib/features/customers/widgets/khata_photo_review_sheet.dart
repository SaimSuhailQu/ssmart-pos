import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Confirm card for a photographed paper khata page (v2.7.155,
/// multi-person in v2.7.161).
///
/// A page can carry several people, so the card is grouped by
/// person: each group shows the name as written on the page, the
/// customer it resolves to (or the picks when it does not), and that
/// person's entries underneath. Each group writes to its own
/// ledger. Nothing is written until Confirm: each writable line is
/// then written through the existing Money-mode
/// [FirebaseService.recordKhataTransaction], one call per line, with
/// one entry key per line minted once on the first Confirm and reused
/// by a retry. A LOAN line writes with the 'Khata (Udhaar)' method —
/// goods on credit, no drawer cash moves. A PAYMENT line writes with
/// the channel and the today/older pick from the card — both start
/// unpicked, and Confirm stays blocked until both are picked.
///
/// Name matching (deterministic, app-side — the vision only returns
/// names verbatim): alias memory first (seeded "mamu" -> Jamshad
/// Mamu, plus every pick the shopkeeper made before), then the fuzzy
/// scorer. An unknown name ("chachu" has no record) never guesses —
/// the card asks him to pick, and that pick is recorded as the alias
/// for next time. A group with no readable name belongs to the ledger
/// the photo was taken from (the detail sheet); from the list screen
/// it asks too.
class KhataPhotoReviewSheet extends StatefulWidget {
  /// The full customer list, for matching written names and for the
  /// person picker.
  final List<CustomerModel> allCustomers;

  /// The ledger the photo was taken from (the detail sheet). Null
  /// from the list screen, where no person is known. A nameless
  /// group belongs to this customer; a group that resolves to
  /// someone else says so plainly on the card.
  final CustomerModel? knownCustomer;

  /// Verified ledger balance at open time, for the known customer
  /// only; each written line chains the post-save balance the
  /// service returns.
  final double? knownBalance;

  /// The known customer's ledger maps, for the duplicate check.
  final List<Map<String, dynamic>>? knownLedgerEntries;

  final KhataPhotoRead read;
  final List<int> photoBytes;

  /// The caller's context: on Confirm the sheet pops at once and the
  /// save runs after the dismiss, with its result reported on the
  /// caller's screen (the .144 close discipline — never hold the
  /// sheet open for the save).
  final BuildContext screenContext;

  const KhataPhotoReviewSheet({
    super.key,
    required this.allCustomers,
    this.knownCustomer,
    this.knownBalance,
    this.knownLedgerEntries,
    required this.read,
    required this.photoBytes,
    required this.screenContext,
  });

  @override
  State<KhataPhotoReviewSheet> createState() => _KhataPhotoReviewSheetState();
}

class _KhataPhotoReviewSheetState extends State<KhataPhotoReviewSheet> {
  late final List<KhataPhotoGroupReview> _groups;

  /// True once names are matched and every needed ledger has loaded.
  /// Confirm waits for this — it never writes against a ledger it
  /// has not seen.
  bool _matched = false;

  /// A ledger load failure, if any — the card shows it with a Retry
  /// instead of blocking silently.
  String? _loadError;

  /// One entry key per writable line across all groups, minted once
  /// on the first Confirm and reused by a retry, so a retried
  /// Confirm can never double-write a line.
  List<String>? _entryKeys;

  String? _error;

  @override
  void initState() {
    super.initState();
    _groups = [
      for (final group in widget.read.groups)
        KhataPhotoGroupReview(group: group),
    ];
    _init();
  }

  /// Match every group's written name, then load each resolved
  /// person's ledger (once, bounded) and compute the duplicate
  /// warnings against it. The known customer's ledger arrives with
  /// the sheet and is never re-fetched.
  Future<void> _init() async {
    // Capture the service before the first await: context reads
    // after an await are unsafe once the widget may be gone.
    final svc = context.read<FirebaseService>();
    setState(() {
      _matched = false;
      _loadError = null;
    });
    final aliases = await BrainCorrections().aliases();
    if (!mounted) return;
    for (final group in _groups) {
      final written = group.group.personName.trim();
      if (written.isEmpty) {
        // No name on the page: the ledger it was taken from, or
        // unresolved from the list screen (the card asks).
        group.customer = widget.knownCustomer;
        group.candidates = const [];
      } else {
        final match = resolveKhataPhotoPerson(
          writtenName: written,
          aliases: aliases,
          customers: widget.allCustomers,
        );
        group.customer = match.customer;
        group.candidates = match.candidates;
      }
    }
    try {
      for (final group in _groups) {
        await _loadGroupLedger(svc, group);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = 'Could not load a ledger — $e');
      return;
    }
    if (!mounted) return;
    setState(() => _matched = true);
  }

  /// Load one group's ledger and duplicate warnings. The known
  /// customer's ledger arrives with the sheet; every other person is
  /// read once, bounded at 5s (the .160 discipline — a stream that
  /// never emits fails plainly instead of hanging the card).
  /// Groups with no writable lines need no ledger.
  Future<void> _loadGroupLedger(
    FirebaseService svc,
    KhataPhotoGroupReview group,
  ) async {
    if (group.writableReviews.isEmpty) {
      group.ledgerLoaded = true;
      return;
    }
    final customer = group.customer;
    if (customer == null) return; // Unresolved: no ledger to load yet.
    final known = widget.knownCustomer;
    if (known != null &&
        customer.dbKey == known.dbKey &&
        widget.knownLedgerEntries != null) {
      group.ledgerEntries = widget.knownLedgerEntries!;
      group.balance =
          widget.knownBalance ?? khataBalanceFromEntries(group.ledgerEntries);
    } else {
      final entries = await svc
          .getCustomerKhataStream(customer.dbKey)
          .first
          .timeout(const Duration(seconds: 5));
      group.ledgerEntries = entries;
      group.balance = khataBalanceFromEntries(entries);
    }
    group.ledgerLoaded = true;
    for (final review in group.lineReviews) {
      final line = review.line;
      if (!line.writable) continue;
      review.duplicate = findKhataDuplicate(
        entries: group.ledgerEntries,
        amount: line.amount!,
        date: line.bookDate,
        type: line.type!,
      );
    }
  }

  /// The person picker: search + the full customer list, the ledger
  /// the photo was taken from pinned first. Returns the picked
  /// customer, or null when the shopkeeper backs out.
  Future<CustomerModel?> _showPersonPicker(
    KhataPhotoGroupReview group,
  ) {
    return showModalBottomSheet<CustomerModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => ThemedSheetSurface(
        topRadius: 24,
        child: KhataPersonPicker(
          customers: widget.allCustomers,
          knownCustomer: widget.knownCustomer,
          current: group.customer,
        ),
      ),
    );
  }

  /// Set a group's person by hand (a candidate chip or the picker):
  /// the written name is remembered as an alias for that person on
  /// Confirm, and the group's ledger is reloaded before Confirm can
  /// proceed.
  Future<void> _setGroupPerson(
    KhataPhotoGroupReview group,
    CustomerModel picked,
  ) async {
    if (picked.dbKey == group.customer?.dbKey) return;
    final svc = context.read<FirebaseService>();
    setState(() {
      group.customer = picked;
      group.candidates = const [];
      group.personChangedByHand = true;
      group.ledgerLoaded = false;
      _matched = false;
      _loadError = null;
    });
    try {
      await _loadGroupLedger(svc, group);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = 'Could not load a ledger — $e');
      return;
    }
    if (!mounted) return;
    setState(() => _matched = true);
  }

  String? get _blocked {
    if (_loadError != null) return _loadError;
    return khataPhotoGroupsNeedReview(
      groups: _groups,
      ledgersReady: _matched,
    );
  }

  int get _writableCount => _groups.fold<int>(
      0, (sum, g) => sum + g.writableReviews.length);

  int get _groupsWithEntries => _groups
      .where((g) => g.writableReviews.isNotEmpty)
      .length;

  Future<void> _confirm() async {
    final blocked = _blocked;
    if (blocked != null) {
      setState(() => _error = blocked);
      return;
    }
    // Teach the aliases: every person the shopkeeper picked by hand
    // is remembered under the name as written, so next time that
    // name resolves automatically. An auto-match never records.
    final corrections = BrainCorrections();
    for (final group in _groups) {
      if (group.personChangedByHand &&
          group.customer != null &&
          group.group.personName.trim().isNotEmpty) {
        await corrections.recordAlias(
          wrongName: group.group.personName,
          entityId: group.customer!.dbKey,
          entityName: group.customer!.name,
        );
      }
    }
    final items = <({KhataPhotoGroupReview group, KhataPhotoLineReview review})>[
      for (final g in _groups)
        for (final r in g.lineReviews)
          if (r.line.writable) (group: g, review: r),
    ];
    _entryKeys ??= [
      for (var i = 0; i < items.length; i++) newKhataEntryKey(),
    ];
    final keys = _entryKeys!;
    // Capture the service before the pop: the save runs after the
    // sheet dismisses, on the caller's context.
    final svc = context.read<FirebaseService>();
    // One running balance per person, chained as lines land — two
    // groups for the same person share one chain, in page order.
    final balances = <String, double>{
      for (final g in _groups)
        if (g.customer != null) g.customer!.dbKey: g.balance,
    };
    final count = items.length;
    final people = _groupsWithEntries;
    // The .144 close discipline: pop at once, save after the
    // dismiss, report on the caller's screen. A retry re-runs this
    // closure with the same entry keys, and the service's retry
    // guard skips any line whose key already landed — a retried
    // Confirm can never double-write a line.
    await completeSheetSave<int>(
      sheetContext: context,
      screenContext: widget.screenContext,
      savingMessage: 'Saving khata entries…',
      savedMessage: people > 1
          ? 'Khata photo saved — $count ${count == 1 ? 'entry' : 'entries'} across $people people'
          : 'Khata photo saved — $count ${count == 1 ? 'entry' : 'entries'}',
      failedMessage: 'Khata photo save failed',
      save: () async {
        var saved = 0;
        PendingWrite? firstPending;
        for (var i = 0; i < items.length; i++) {
          final group = items[i].group;
          final review = items[i].review;
          final line = review.line;
          final customer = group.customer!;
          final isLoan = line.type == 'LOAN';
          // LOAN: goods on credit — the 'Khata (Udhaar)' method moves
          // no drawer cash. PAYMENT: the channel picked on the card.
          final method = isLoan
              ? 'Khata (Udhaar)'
              : (review.channel == 'cash' ? 'Cash' : review.onlineMethod!);
          try {
            balances[customer.dbKey] =
                await svc.recordKhataTransaction(
              customerId: customer.dbKey,
              customerName: customer.name,
              currentBalance: balances[customer.dbKey]!,
              amount: line.amount!,
              type: line.type!,
              paymentMethod: method,
              notes: line.note.isEmpty
                  ? 'Khata photo'
                  : 'Khata photo: ${line.note}',
              // Null = today (the page gave no readable date, stamped
              // now); a read date goes through as the book date.
              entryDate: line.date,
              wasoolFor: isLoan ? null : review.wasoolFor,
              entryKey: keys[i],
            );
            saved++;
          } on KhataWritePendingException catch (e) {
            // No connection for this line: it is queued durably in
            // the outbox — keep going with the remaining lines
            // instead of aborting the page (v2.7.178). The balance
            // chain for this person does not advance for a line that
            // did not land.
            firstPending ??= e.item;
          }
        }
        // Some lines saved, some pending: report pending, never the
        // plain success — the outbox sends the rest when back online.
        if (firstPending != null) {
          final pendingCount = items.length - saved;
          throw KhataWritePendingException(
            firstPending!,
            note:
                '$saved of ${items.length} saved; $pendingCount pending — will send when back online.',
          );
        }
        return items.length;
      },
    );
  }

  Widget _toggle({
    required String label,
    required bool selected,
    required Color selectedColor,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (!selected) onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? selectedColor : AppTheme.cardBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? selectedColor : GraphiteTheme.cardBorder,
          ),
        ),
        child: Row(
          children: [
            if (selected) ...[
              const Icon(CupertinoIcons.check_mark, size: 16),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.center,
                child: Text(label, maxLines: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _dateLabel(DateTime? date) {
    if (date == null) return 'Today';
    return AppDateUtils.formatDate(date);
  }

  Widget _lineCard(KhataPhotoLineReview review) {
    final line = review.line;
    final isLoan = line.type == 'LOAN';
    final writable = line.writable;
    final amountText = line.amount == null
        ? 'Rs. ?'
        : 'Rs. ${AppDateUtils.formatAmount(line.amount!)}';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: writable ? GraphiteTheme.cardBorder : GraphiteTheme.errorRed.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (isLoan
                          ? GraphiteTheme.errorRed
                          : AppTheme.successGreen)
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  line.type == null
                      ? 'Unknown'
                      : isLoan
                          ? 'Udhaar'
                          : 'Wasool',
                  style: TextStyle(
                    color: line.type == null
                        ? GraphiteTheme.slate
                        : isLoan
                            ? GraphiteTheme.errorRed
                            : AppTheme.successGreen,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  amountText,
                  style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
              if (line.uncertain && writable)
                GestureDetector(
                  onTap: () =>
                      setState(() => review.checked = !review.checked),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: review.checked
                          ? AppTheme.successGreen.withValues(alpha: 0.2)
                          : AppTheme.warningOrange.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: review.checked
                            ? AppTheme.successGreen
                            : AppTheme.warningOrange,
                      ),
                    ),
                    child: Text(
                      review.checked ? '✓ Checked' : '? Check',
                      style: TextStyle(
                        color: review.checked
                            ? AppTheme.successGreen
                            : AppTheme.warningOrange,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            line.date == null
                ? 'Date not read — books today'
                : _dateLabel(line.date),
            style: TextStyle(
              color: line.date == null
                  ? AppTheme.warningOrange
                  : GraphiteTheme.slate,
              fontSize: 13,
            ),
          ),
          if (line.note.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              line.note,
              style: const TextStyle(
                  color: GraphiteTheme.ink, fontSize: 13),
            ),
          ],
          if (isLoan && writable) ...[
            const SizedBox(height: 4),
            const Text(
              'Udhaar — goods on credit, no cash moves.',
              style: TextStyle(color: GraphiteTheme.slate, fontSize: 12),
            ),
          ],
          if (!writable) ...[
            const SizedBox(height: 4),
            Text(
              line.amount == null
                  ? 'Amount not read — not added. Add it by hand from the khata screen.'
                  : 'Direction (udhaar / wasool) not read — not added.',
              style: const TextStyle(
                  color: GraphiteTheme.errorRed, fontSize: 12),
            ),
          ],
          if (review.duplicate != null) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.warningOrange.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Looks like this one is already in the ledger — same Rs. ${AppDateUtils.formatAmount(review.duplicate!.amount)} ${isLoan ? 'udhaar' : 'wasool'} on ${_dateLabel(review.duplicate!.date)}. Confirm still adds it; cancel if it is the same page twice.',
                style: const TextStyle(
                    color: AppTheme.warningOrange, fontSize: 12),
              ),
            ),
          ],
          if (line.type == 'PAYMENT' && writable) ...[
            const SizedBox(height: 10),
            const Text(
              'Wasool received as',
              style: TextStyle(
                color: GraphiteTheme.slate,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _toggle(
                    label: 'Cash',
                    selected: review.channel == 'cash',
                    selectedColor: AppTheme.successGreen,
                    onTap: () => setState(() => review.channel = 'cash'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _toggle(
                    label: 'Online',
                    selected: review.channel == 'online',
                    selectedColor: AppTheme.successGreen,
                    onTap: () => setState(() => review.channel = 'online'),
                  ),
                ),
              ],
            ),
            if (review.channel == 'online') ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: review.onlineMethod,
                dropdownColor: AppTheme.surfaceDark,
                style: const TextStyle(color: GraphiteTheme.ink),
                decoration: InputDecoration(
                  labelText: 'Online method',
                  prefixIcon: const Icon(CupertinoIcons.creditcard),
                  filled: true,
                  fillColor: GraphiteTheme.inputFill,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: GraphiteTheme.cardBorder),
                  ),
                ),
                items: const [
                  DropdownMenuItem(
                      value: 'Bank Transfer',
                      child: Text('Bank Transfer')),
                  DropdownMenuItem(
                      value: 'JazzCash', child: Text('JazzCash')),
                  DropdownMenuItem(
                      value: 'EasyPaisa', child: Text('EasyPaisa')),
                  DropdownMenuItem(value: 'Card', child: Text('Card')),
                ],
                onChanged: (val) =>
                    setState(() => review.onlineMethod = val),
              ),
            ],
            const SizedBox(height: 10),
            const Text(
              'This wasool is for',
              style: TextStyle(
                color: GraphiteTheme.slate,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _toggle(
                    label: 'Today\'s credit',
                    selected: review.wasoolFor == 'today',
                    selectedColor: AppTheme.successGreen,
                    onTap: () => setState(() => review.wasoolFor = 'today'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _toggle(
                    label: 'Older credit',
                    selected: review.wasoolFor == 'older',
                    selectedColor: AppTheme.successGreen,
                    onTap: () => setState(() => review.wasoolFor = 'older'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// One person's group on the card: who the page says, who the
  /// entries go to (tap to change), the entries, and the new balance.
  Widget _groupCard(KhataPhotoGroupReview group) {
    final written = group.group.personName.trim();
    final customer = group.customer;
    final known = widget.knownCustomer;
    // Opened from one ledger but this group goes to another: say so
    // plainly (the old mismatch banner's job), without blocking.
    final goesElsewhere = known != null &&
        customer != null &&
        customer.dbKey != known.dbKey;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              final picked = await _showPersonPicker(group);
              if (picked != null && mounted) {
                await _setGroupPerson(group, picked);
              }
            },
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: customer == null
                      ? AppTheme.warningOrange.withValues(alpha: 0.15)
                      : GraphiteTheme.platinumFaint,
                  child: Icon(
                    CupertinoIcons.person_fill,
                    color: customer == null
                        ? AppTheme.warningOrange
                        : GraphiteTheme.platinum,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        customer == null
                            ? (written.isEmpty
                                ? 'Who is this?'
                                : 'Who is "$written"?')
                            : customer.name,
                        style: TextStyle(
                          color: customer == null
                              ? AppTheme.warningOrange
                              : GraphiteTheme.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (customer != null &&
                          written.isNotEmpty &&
                          written.toLowerCase() !=
                              customer.name.toLowerCase())
                        Text(
                          'Page says: "$written"',
                          style: const TextStyle(
                            color: GraphiteTheme.slate,
                            fontSize: 12,
                          ),
                        ),
                      if (customer == null && !_matched)
                        const Text(
                          'Matching the name…',
                          style: TextStyle(
                            color: GraphiteTheme.slate,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                const Icon(
                  CupertinoIcons.chevron_up_chevron_down,
                  color: GraphiteTheme.slate,
                  size: 16,
                ),
              ],
            ),
          ),
          if (goesElsewhere) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.warningOrange.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Opened from ${known.name}\u2019s ledger — this group goes to ${customer!.name} instead. Tap the name above to change it.',
                style: const TextStyle(
                    color: AppTheme.warningOrange, fontSize: 12),
              ),
            ),
          ],
          if (customer == null && group.candidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final candidate in group.candidates)
                  GestureDetector(
                    onTap: () => _setGroupPerson(group, candidate),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppTheme.successGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTheme.successGreen),
                      ),
                      child: Text(
                        candidate.name,
                        style: const TextStyle(
                          color: AppTheme.successGreen,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          ...group.lineReviews.map(_lineCard),
          if (group.writableReviews.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'Udhaar Rs. ${AppDateUtils.formatAmount(group.group.loanTotal)}  ·  Wasool Rs. ${AppDateUtils.formatAmount(group.group.paymentTotal)}',
              style: const TextStyle(
                  color: GraphiteTheme.ink,
                  fontWeight: FontWeight.bold,
                  fontSize: 13),
            ),
            if (customer != null) ...[
              const SizedBox(height: 2),
              Text(
                'New balance after adding: Rs. ${AppDateUtils.formatAmount(group.newBalance)} (now Rs. ${AppDateUtils.formatAmount(group.balance)})',
                style: const TextStyle(
                    color: GraphiteTheme.slate, fontSize: 12),
              ),
            ],
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final read = widget.read;
    final blocked = _blocked;
    final writableCount = _writableCount;
    final people = _groupsWithEntries;
    final known = widget.knownCustomer;
    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: const BoxDecoration(
        color: GraphiteTheme.graphiteDeep,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Khata photo',
                    style: TextStyle(
                      color: GraphiteTheme.ink,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(CupertinoIcons.xmark_circle_fill,
                      color: GraphiteTheme.slate, size: 28),
                  onPressed: () => Navigator.pop(context, false),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                known == null
                    ? 'A page can carry several people — each group goes to its own ledger. Check every line, then Confirm. Nothing is written until then.'
                    : 'Opened from ${known.name} — groups go to their own ledgers. Check every line, then Confirm. Nothing is written until then.',
                style: const TextStyle(
                    color: GraphiteTheme.slate, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      Uint8List.fromList(widget.photoBytes),
                      height: 140,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ..._groups.map(_groupCard),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: GraphiteTheme.cardSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: GraphiteTheme.cardBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Udhaar Rs. ${AppDateUtils.formatAmount(read.loanTotal)}  ·  Wasool Rs. ${AppDateUtils.formatAmount(read.paymentTotal)}',
                          style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          people > 1
                              ? '$writableCount ${writableCount == 1 ? 'entry' : 'entries'} across $people people'
                              : '$writableCount ${writableCount == 1 ? 'entry' : 'entries'} to add',
                          style: const TextStyle(
                              color: GraphiteTheme.slate, fontSize: 13),
                        ),
                        if (read.unreadLines.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '${read.unreadLines.length} ${read.unreadLines.length == 1 ? 'line' : 'lines'} could not be read and will not be added.',
                              style: const TextStyle(
                                  color: AppTheme.warningOrange,
                                  fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_loadError != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _loadError!,
                            style: const TextStyle(
                                color: GraphiteTheme.errorRed, fontSize: 13),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _init(),
                          child: const Text('Retry',
                              style: TextStyle(
                                  color: GraphiteTheme.platinum,
                                  fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: const TextStyle(
                          color: GraphiteTheme.errorRed, fontSize: 13),
                    ),
                  ],
                  if (blocked != null && _loadError == null) ...[
                    const SizedBox(height: 10),
                    Text(
                      blocked,
                      style: const TextStyle(
                          color: AppTheme.warningOrange, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: blocked == null
                            ? AppTheme.successGreen
                            : GraphiteTheme.slateDim,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () {
                        if (blocked == null) {
                          _confirm();
                        } else {
                          setState(() => _error = blocked);
                        }
                      },
                      child: Text(
                        people > 1
                            ? 'Add $writableCount ${writableCount == 1 ? 'entry' : 'entries'} across $people people'
                            : 'Add $writableCount ${writableCount == 1 ? 'entry' : 'entries'}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel — add nothing',
                          style: TextStyle(color: GraphiteTheme.slate)),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The person picker shared by the khata photo card and the batch
/// khata paste card: search + the full customer list (quick
/// ledgers ride along as synthetic rows), the ledger the flow was
/// opened from pinned first when there is one. A tap returns the
/// picked customer; backing out returns null.
class KhataPersonPicker extends StatefulWidget {
  final List<CustomerModel> customers;
  final CustomerModel? knownCustomer;
  final CustomerModel? current;

  const KhataPersonPicker({
    required this.customers,
    required this.knownCustomer,
    required this.current,
  });

  @override
  State<KhataPersonPicker> createState() =>
      _KhataPersonPickerState();
}

class _KhataPersonPickerState extends State<KhataPersonPicker> {
  String _query = '';

  List<CustomerModel> get _filtered {
    final q = _query.trim().toLowerCase();
    final known = widget.knownCustomer;
    final rest = widget.customers.where((c) {
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          c.phone.toLowerCase().contains(q);
    }).toList();
    rest.sort((a, b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    // The ledger the photo was taken from first — it is the most
    // likely pick when the name did not resolve.
    if (known != null) {
      rest.removeWhere((c) => c.dbKey == known.dbKey);
      final matchesQuery = q.isEmpty ||
          known.name.toLowerCase().contains(q) ||
          known.phone.toLowerCase().contains(q);
      if (matchesQuery) return [known, ...rest];
    }
    return rest;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: GraphiteTheme.graphiteDeep,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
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
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Who is this?',
                style: TextStyle(
                  color: GraphiteTheme.ink,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              autofocus: true,
              style: const TextStyle(color: GraphiteTheme.ink),
              decoration: InputDecoration(
                hintText: 'Search by name or phone',
                hintStyle: const TextStyle(color: GraphiteTheme.slate),
                prefixIcon:
                    const Icon(CupertinoIcons.search, color: GraphiteTheme.slate),
                filled: true,
                fillColor: GraphiteTheme.inputFill,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: GraphiteTheme.cardBorder),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: filtered.isEmpty
                ? const Center(
                    child: Text(
                      'No customer matches that name.',
                      style: TextStyle(color: GraphiteTheme.slate),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final c = filtered[index];
                      final isCurrent =
                          widget.current?.dbKey == c.dbKey;
                      final isKnown =
                          widget.knownCustomer?.dbKey == c.dbKey;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 18,
                          backgroundColor: GraphiteTheme.platinumFaint,
                          child: const Icon(
                            CupertinoIcons.person_fill,
                            color: GraphiteTheme.platinum,
                            size: 18,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.name,
                                style: const TextStyle(
                                    color: GraphiteTheme.ink,
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (isKnown)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: GraphiteTheme.platinum
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'This ledger',
                                  style: TextStyle(
                                      color: GraphiteTheme.platinum,
                                      fontSize: 11),
                                ),
                              ),
                            if (isCurrent)
                              const Padding(
                                padding: EdgeInsets.only(left: 8),
                                child: Icon(
                                  CupertinoIcons.check_mark,
                                  color: AppTheme.successGreen,
                                  size: 16,
                                ),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          c.phone.isEmpty
                              ? 'Rs. ${AppDateUtils.formatAmount(c.balance)}'
                              : '${c.phone} · Rs. ${AppDateUtils.formatAmount(c.balance)}',
                          style: const TextStyle(
                              color: GraphiteTheme.slate, fontSize: 12),
                        ),
                        onTap: () => Navigator.pop(context, c),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

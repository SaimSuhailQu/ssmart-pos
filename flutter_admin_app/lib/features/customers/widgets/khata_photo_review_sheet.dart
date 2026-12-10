import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Confirm card for a photographed paper khata page (v2.7.155).
///
/// The person is already known — this sheet opens from the customer
/// detail sheet — so there is no person matching, only a mismatch
/// warning when the name read from the page clearly differs from the
/// ledger's person. Nothing is written until Confirm: each writable
/// line is then written through the existing Money-mode
/// [FirebaseService.recordKhataTransaction], one call per line, with
/// one entry key per line minted once on the first Confirm and reused
/// by a retry. A LOAN line writes with the 'Khata (Udhaar)' method —
/// goods on credit, no drawer cash moves. A PAYMENT line writes with
/// the channel and the today/older pick from the card — both start
/// unpicked, and Confirm stays blocked until both are picked.
class KhataPhotoReviewSheet extends StatefulWidget {
  final CustomerModel customer;

  /// Verified ledger balance at open time; each written line chains
  /// the post-save balance the service returns.
  final double currentBalance;

  /// The customer's ledger maps, for the duplicate check.
  final List<Map<String, dynamic>> ledgerEntries;

  final KhataPhotoRead read;
  final List<int> photoBytes;

  /// The detail sheet's context: on Confirm the sheet pops at once
  /// and the save runs after the dismiss, with its result reported
  /// on the detail sheet (the .144 close discipline — never hold
  /// the sheet open for the save).
  final BuildContext screenContext;

  const KhataPhotoReviewSheet({
    super.key,
    required this.customer,
    required this.currentBalance,
    required this.ledgerEntries,
    required this.read,
    required this.photoBytes,
    required this.screenContext,
  });

  @override
  State<KhataPhotoReviewSheet> createState() => _KhataPhotoReviewSheetState();
}

class _KhataPhotoReviewSheetState extends State<KhataPhotoReviewSheet> {
  late final List<KhataPhotoLineReview> _reviews;

  /// True when there is no name mismatch to acknowledge (the read
  /// name is consistent with the ledger's person, or the page gave
  /// no readable name). False only on a real mismatch — Confirm
  /// stays blocked until the shopkeeper says the page is still this
  /// person's.
  late bool _nameMismatchAck;

  /// One entry key per writable line, minted once on the first
  /// Confirm and reused by a retry, so a retried Confirm can never
  /// double-write a line.
  List<String>? _entryKeys;

  String? _error;

  @override
  void initState() {
    super.initState();
    _reviews = [
      for (final line in widget.read.lines) KhataPhotoLineReview(line),
    ];
    _nameMismatchAck = khataPhotoPersonConsistent(
      widget.read.personName,
      widget.customer.name,
    );
    // Duplicate warnings, computed once when the card opens: each
    // writable line against the ledger on its own book date. A hit
    // is a warning, never a block — photographing the same page
    // twice warns on every line, and Confirm still writes.
    for (final review in _reviews) {
      final line = review.line;
      if (!line.writable) continue;
      review.duplicate = findKhataDuplicate(
        entries: widget.ledgerEntries,
        amount: line.amount!,
        date: line.bookDate,
        type: line.type!,
      );
    }
  }

  List<KhataPhotoLineReview> get _writableReviews =>
      _reviews.where((r) => r.line.writable).toList();

  String? get _blocked => khataPhotoNeedsReview(
        read: widget.read,
        reviews: _reviews,
        nameMismatchAcknowledged: _nameMismatchAck,
      );

  double get _newBalance =>
      widget.currentBalance +
      widget.read.loanTotal -
      widget.read.paymentTotal;

  Future<void> _confirm() async {
    final blocked = _blocked;
    if (blocked != null) {
      setState(() => _error = blocked);
      return;
    }
    final writable = _writableReviews;
    _entryKeys ??= [
      for (var i = 0; i < writable.length; i++) newKhataEntryKey(),
    ];
    final keys = _entryKeys!;
    // Capture the service before the pop: the save runs after the
    // sheet dismisses, on the detail sheet's context.
    final svc = context.read<FirebaseService>();
    final customer = widget.customer;
    final startBalance = widget.currentBalance;
    // The .144 close discipline: pop at once, save after the
    // dismiss, report on the detail sheet. A retry re-runs this
    // closure with the same entry keys, and the service's retry
    // guard skips any line whose key already landed — a retried
    // Confirm can never double-write a line.
    await completeSheetSave<int>(
      sheetContext: context,
      screenContext: widget.screenContext,
      savingMessage: 'Saving khata entries…',
      savedMessage:
          'Khata photo saved — ${writable.length} ${writable.length == 1 ? 'entry' : 'entries'}',
      failedMessage: 'Khata photo save failed',
      save: () async {
        var balance = startBalance;
        for (var i = 0; i < writable.length; i++) {
          final review = writable[i];
          final line = review.line;
          final isLoan = line.type == 'LOAN';
          // LOAN: goods on credit — the 'Khata (Udhaar)' method moves
          // no drawer cash. PAYMENT: the channel picked on the card.
          final method = isLoan
              ? 'Khata (Udhaar)'
              : (review.channel == 'cash' ? 'Cash' : review.onlineMethod!);
          balance = await svc.recordKhataTransaction(
            customerId: customer.dbKey,
            customerName: customer.name,
            currentBalance: balance,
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
        }
        return writable.length;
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
                  fillColor: AppTheme.cardBackground,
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

  @override
  Widget build(BuildContext context) {
    final read = widget.read;
    final blocked = _blocked;
    final writableCount = _writableReviews.length;
    final mismatch = !khataPhotoPersonConsistent(
      read.personName,
      widget.customer.name,
    );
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
                'Adding to ${widget.customer.name} — check every line, then Confirm. Nothing is written until then.',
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
                  const SizedBox(height: 10),
                  Text(
                    read.personName.isEmpty
                        ? 'Page name not read — adding to ${widget.customer.name}.'
                        : 'Page says: ${read.personName}',
                    style: TextStyle(
                      color: read.personName.isEmpty
                          ? GraphiteTheme.slate
                          : GraphiteTheme.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (mismatch) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: GraphiteTheme.errorRed.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: GraphiteTheme.errorRed
                                .withValues(alpha: 0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'The name on this page ("${read.personName}") does not match this ledger (${widget.customer.name}). Make sure it is the right page.',
                            style: const TextStyle(
                                color: GraphiteTheme.errorRed,
                                fontSize: 13),
                          ),
                          const SizedBox(height: 8),
                          GestureDetector(
                            onTap: () => setState(
                                () => _nameMismatchAck = true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: GraphiteTheme.errorRed,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'Yes, this page is for this person',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  ..._reviews.map(_lineCard),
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
                          'New balance after adding: Rs. ${AppDateUtils.formatAmount(_newBalance)} (now Rs. ${AppDateUtils.formatAmount(widget.currentBalance)})',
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
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: const TextStyle(
                          color: GraphiteTheme.errorRed, fontSize: 13),
                    ),
                  ],
                  if (blocked != null) ...[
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
                        'Add $writableCount ${writableCount == 1 ? 'entry' : 'entries'}',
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

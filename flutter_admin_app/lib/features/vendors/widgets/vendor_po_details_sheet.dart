import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/core/utils/cost_guard.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/utils/whatsapp_helper.dart';
import 'package:ssmart_pos_admin/core/utils/statement_pdf_helper.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_bulk_import_parser.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_delete_guard.dart';
import 'package:ssmart_pos_admin/features/settings/widgets/admin_password_dialogs.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

/// Full Vendor Purchase Order & Bill Details Sheet
class VendorPODetailsSheet extends StatelessWidget {
  final PurchaseOrderModel po;

  /// Opens the PO editor. [passwordGated] is true when the edit passed
  /// the admin-password gate (old PO), so the save appends an audit note.
  final void Function({bool passwordGated}) onEdit;

  const VendorPODetailsSheet({
    super.key,
    required this.po,
    required this.onEdit,
  });

  /// Helper to pick an image from Camera or Gallery and return base64 data URL
  static Future<String?> pickReceiptImage(BuildContext context) async {
    final ImageSource? source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Attach Receipt / Bill Image',
                style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(CupertinoIcons.camera_fill, color: AppTheme.primaryTeal),
                title: const Text('Take Photo with Camera', style: TextStyle(color: GraphiteTheme.ink)),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(CupertinoIcons.photo_fill, color: GraphiteTheme.redAccent),
                title: const Text('Choose from Photo Gallery', style: TextStyle(color: GraphiteTheme.ink)),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );

    if (source == null) return null;

    try {
      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 75,
      );

      if (file == null) return null;
      final bytes = await file.readAsBytes();
      return 'data:image/jpeg;base64,${base64Encode(bytes)}';
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to pick image: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
      return null;
    }
  }

  void _showRecordPaymentDialog(BuildContext context) {
    // v2.7.141: the vendors screen's context, via the Navigator — the
    // details sheet's own context is unmounted by the second pop below,
    // which made the old success/error feedback dead code.
    final screenContext = Navigator.of(context).context;
    final firebaseService = context.read<FirebaseService>();
    // Pending-inclusive due (v2.7.183): the prefilled amount, the
    // shown due and the overpayment warning all count pending bills
    // and payments — the figure the sheet itself shows.
    final recordDeltas = _pendingDeltas(firebaseService.pendingOutbox);
    final shownDue = ((po.totalCost + recordDeltas.billed) -
            (po.paidAmount + recordDeltas.paid))
        .clamp(0.0, double.infinity);
    final amountCtrl = TextEditingController(
      text: shownDue > 0 ? shownDue.toStringAsFixed(0) : '',
    );
    final noteCtrl = TextEditingController();
    String selectedMethod = 'Cash';
    String? attachedReceiptUrl;
    DateTime selectedDate = DateTime.now();
    // Days with a saved Daily Closing, for the post-closing payout
    // guardrail: never edit the closing — a payout on a closed day
    // defaults to the saved-cash source. Fail-open: a slow or failed
    // load leaves the dialog exactly as it was.
    final closingsFuture = context
        .read<FirebaseService>()
        .getDailyClosingsStream()
        .first
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => const <DailyClosingModel>[],
        );
    var defaultApplied = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => FutureBuilder<List<DailyClosingModel>>(
        future: closingsFuture,
        builder: (ctx, snap) {
          final closed =
              snap.hasData ? closedDays(snap.data!) : <DateTime>{};
          if (snap.hasData && !defaultApplied) {
            defaultApplied = true;
            final initialDay = DateTime(
              selectedDate.year,
              selectedDate.month,
              selectedDate.day,
            );
            if (closed.contains(initialDay)) {
              selectedMethod = 'Cash (Previous Day)';
            }
          }
          return StatefulBuilder(
            builder: (ctx, setSheetState) {
              // Recomputed on every sheet rebuild: picking another
              // date re-evaluates the guardrail at once.
              final dayKey = DateTime(
                selectedDate.year,
                selectedDate.month,
                selectedDate.day,
              );
              final dayClosed = closed.contains(dayKey);
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          'Record Payment to Vendor',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.headlineMedium.copyWith(color: AppTheme.primaryTeal),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Vendor: ${po.vendorName} (PO #${po.id})',
                    style: const TextStyle(color: GraphiteTheme.slate, fontSize: 13),
                  ),
                  Text(
                    'Current Balance Due: ${AppDateUtils.formatCurrency(shownDue)}',
                    style: TextStyle(
                      color: shownDue > 0 ? AppTheme.errorRed : AppTheme.successGreen,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: GraphiteTheme.ink, fontSize: 16, fontWeight: FontWeight.bold),
                    decoration: InputDecoration(
                      labelText: 'Payment Amount (PKR)',
                      prefixIcon: const Icon(CupertinoIcons.money_dollar),
                      filled: true,
                      fillColor: AppTheme.cardBackground,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onChanged: (_) => setSheetState(() {}),
                  ),
                  // Overpayment is a WARNING only: the payment is still
                  // recorded in full when Save is tapped. No cap, no block.
                  if ((double.tryParse(amountCtrl.text.trim()) ?? 0) > shownDue && shownDue > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Warning: this payment is more than the balance due (${AppDateUtils.formatCurrency(shownDue)}). The extra amount will be recorded as an overpayment.',
                      style: const TextStyle(color: AppTheme.errorRed, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text('Payment Method:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  const SizedBox(height: 6),
                  if (dayClosed)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text(
                        'A Daily Closing is already saved for this day. Cash (Saved / Prev. Day) is recommended — never edit the closing.',
                        style: TextStyle(color: AppTheme.warningOrange, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  // v2.7.96: the cash source is asked by the selector
                  // below (Today's / Yesterday's cash) whenever the
                  // method is cash — 'Cash (Previous Day)' is no longer
                  // a chip of its own. Non-cash methods hide it.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['Cash', 'Bank Transfer', 'JazzCash', 'EasyPaisa', 'Cheque'].map((method) {
                      final isSelected = selectedMethod == method ||
                          (method == 'Cash' &&
                              isPreviousDayCashMethod(selectedMethod));
                      return ChoiceChip(
                        label: Text(displayPaymentMethod(method)),
                        selected: isSelected,
                        selectedColor: AppTheme.primaryTeal.withValues(alpha: 0.3),
                        backgroundColor: AppTheme.cardBackground,
                        labelStyle: TextStyle(
                          color: isSelected ? AppTheme.primaryTeal : GraphiteTheme.slate,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                        onSelected: (val) {
                          if (val) setSheetState(() => selectedMethod = method);
                        },
                      );
                    }).toList(),
                  ),
                  if (cashSourceForMethod(selectedMethod) != null)
                    CashSourceSelector(
                      value: cashSourceForMethod(selectedMethod)!,
                      onChanged: (source) => setSheetState(
                        () => selectedMethod = cashMethodForSource(source),
                      ),
                    ),
                  if (selectedMethod == 'Cash (Previous Day)')
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        "Paid from previous days' cash or after today's closing — deducts from Cash Pool, not from today's drawer.",
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                      ),
                    ),
                  if (selectedMethod == 'Cash')
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        dayClosed
                            ? "Only use if paid before counting today's closing, or reduce today's closing cash by this amount."
                            : "Paid from today's sale cash: today's Daily Cash is reduced at once.",
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                      ),
                    ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      labelText: 'Payment Notes / Cheque # (Optional)',
                      prefixIcon: const Icon(CupertinoIcons.doc_text),
                      filled: true,
                      fillColor: AppTheme.cardBackground,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: selectedDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now(),
                        builder: (context, child) {
                          return Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: const ColorScheme.dark(
                                primary: AppTheme.primaryBlue,
                                surface: AppTheme.surfaceDark,
                                onSurface: AppTheme.textPrimary,
                              ),
                            ),
                            child: child!,
                          );
                        },
                      );
                      if (picked != null) {
                        setSheetState(() => selectedDate = picked);
                      }
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(CupertinoIcons.calendar,
                                  size: 18, color: AppTheme.primaryBlue),
                              const SizedBox(width: 10),
                              Text(
                                'Payment date: ${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const Text(
                            'Change',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.primaryBlue,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Payment Receipt / Slip Attachment
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: attachedReceiptUrl != null
                            ? AppTheme.primaryTeal.withValues(alpha: 0.5)
                            : Colors.white10,
                      ),
                    ),
                    child: Row(
                      children: [
                        if (attachedReceiptUrl != null) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              base64Decode(
                                attachedReceiptUrl!.contains(',')
                                    ? attachedReceiptUrl!.split(',')[1]
                                    : attachedReceiptUrl!,
                              ),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 48,
                                height: 48,
                                color: Colors.white10,
                                child: const Icon(CupertinoIcons.photo, color: Colors.white54),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Slip Attached',
                                  style: TextStyle(color: AppTheme.primaryTeal, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                Text(
                                  'Receipt saved with payment',
                                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(CupertinoIcons.trash, color: AppTheme.errorRed, size: 20),
                            onPressed: () => setSheetState(() => attachedReceiptUrl = null),
                          ),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryTeal.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(CupertinoIcons.camera, color: AppTheme.primaryTeal, size: 22),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Attach Payment Slip / Receipt',
                                  style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                Text(
                                  'Photo of cheque, bank deposit, or cash voucher',
                                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.primaryTeal,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            icon: const Icon(CupertinoIcons.plus, size: 16),
                            label: const Text('Add', style: TextStyle(fontWeight: FontWeight.bold)),
                            onPressed: () async {
                              final img = await pickReceiptImage(ctx);
                              if (img != null) {
                                setSheetState(() => attachedReceiptUrl = img);
                              }
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(CupertinoIcons.checkmark_seal_fill),
                      label: const Text('Save Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      onPressed: () async {
                        final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
                        if (amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter a valid payment amount')),
                          );
                          return;
                        }

                        // A picked past date stamps the payment with its
                        // book date; today keeps the exact now-stamp.
                        final now = DateTime.now();
                        final DateTime? entryDate =
                            selectedDate.year == now.year &&
                                    selectedDate.month == now.month &&
                                    selectedDate.day == now.day
                                ? null
                                : selectedDate;

                        // v2.7.96 pile guard: a yesterday's-cash payment
                        // larger than the saved-cash pile warns instead
                        // of silently driving the pile negative.
                        if (isPreviousDayCashMethod(selectedMethod)) {
                          final pile = await loadAvailableSavedCashPile(
                            context.read<FirebaseService>(),
                            selectedDate,
                          );
                          if (pile != null &&
                              !await confirmSavedCashPile(
                                context,
                                amount: amount,
                                pile: pile,
                              )) {
                            return;
                          }
                        }

                        // v2.7.141: both sheets snap shut first (the
                        // dialog, then the details sheet — keyboard
                        // dismissed, each dismiss awaited), the save runs
                        // after them, and the result lands on the live
                        // vendors screen. One payment id for the whole
                        // save, so a retry after a stalled write cannot
                        // double-record the payment.
                        final paymentId =
                            DateTime.now().millisecondsSinceEpoch;
                        await dismissSheetPromptly(ctx);
                        await dismissSheetPromptly(context);
                        await runSaveWithFeedback<void>(
                          screenContext: screenContext,
                          savingMessage: 'Recording payment…',
                          failedMessage: 'Payment failed',
                          save: () => firebaseService.recordVendorPayment(
                            poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                            vendorId: po.vendorId,
                            amount: amount,
                            paymentMethod: selectedMethod,
                            notes: noteCtrl.text.trim().isNotEmpty ? noteCtrl.text.trim() : null,
                            receiptUrl: attachedReceiptUrl,
                            entryDate: entryDate,
                            paymentId: paymentId,
                          ),
                          onSaved: (_) async {
                            if (!screenContext.mounted) return;
                            ScaffoldMessenger.of(screenContext).showSnackBar(
                              SnackBar(
                                content: Text('Payment of ${AppDateUtils.formatCurrency(amount)} recorded!'),
                                backgroundColor: AppTheme.successGreen,
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
          );
        },
      ),
    );
  }

  /// Edit a recorded vendor payment. Within the 30-minute grace window
  /// it works exactly as before. Past the window, [passwordGated] is
  /// true (the admin password was verified before opening): the save
  /// bypasses the time check inside the service transaction and appends
  /// a CORRECTED audit note to the payment, so the change is never
  /// silent. Paid totals are re-summed by the service, so the PO
  /// balance can never drift from its payments.
  void _showEditVendorPaymentDialog(
    BuildContext context, {
    required dynamic paymentId,
    required double currentAmount,
    required String currentMethod,
    required String currentNotes,
    required int remainingMins,
    bool passwordGated = false,
    DateTime? paymentDate,
  }) {
    // v2.7.141: the vendors screen's context, via the Navigator — the
    // details sheet's own context is unmounted by the second pop below,
    // which made the old success/error feedback dead code. (The edit
    // logic itself is untouched: the vendor-edit chapter stays closed.)
    final screenContext = Navigator.of(context).context;
    final firebaseService = context.read<FirebaseService>();
    final amountCtrl = TextEditingController(
      text: currentAmount > 0 ? currentAmount.toStringAsFixed(0) : '',
    );
    final noteCtrl = TextEditingController(text: currentNotes);
    // v2.7.96: 'Cash (Previous Day)' is no longer a chip of its own —
    // the selector below asks Today's / Yesterday's cash whenever the
    // method is cash.
    const methods = [
      'Cash',
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Cheque',
    ];
    // Old stored value 'Cash (Tomorrow)' opens as the renamed method, so
    // editing an old record upgrades its stored label on save — no
    // migration, and the method is never silently reset to Cash.
    final normalizedMethod =
        currentMethod.trim().toLowerCase() == 'cash (tomorrow)'
            ? 'Cash (Previous Day)'
            : currentMethod;
    String selectedMethod = methods.contains(normalizedMethod)
        ? normalizedMethod
        : isPreviousDayCashMethod(normalizedMethod)
            ? 'Cash (Previous Day)'
            : methods.first;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Edit Vendor Payment', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
                      IconButton(
                        icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  Text(
                    passwordGated
                        ? 'This payment was entered more than 30 minutes ago — the admin password was verified. The change will be marked CORRECTED on the record.'
                        : 'Payments can be edited without the admin password within 30 minutes of entry ($remainingMins min left).',
                    style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: GraphiteTheme.ink, fontSize: 16, fontWeight: FontWeight.bold),
                    decoration: const InputDecoration(
                      labelText: 'Payment Amount (PKR)',
                      prefixIcon: Icon(CupertinoIcons.money_dollar),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('Payment Method:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: methods.map((method) {
                      final isSelected = selectedMethod == method ||
                          (method == 'Cash' &&
                              isPreviousDayCashMethod(selectedMethod));
                      return ChoiceChip(
                        label: Text(displayPaymentMethod(method)),
                        selected: isSelected,
                        selectedColor: AppTheme.primaryTeal.withValues(alpha: 0.3),
                        backgroundColor: AppTheme.cardBackground,
                        labelStyle: TextStyle(
                          color: isSelected ? AppTheme.primaryTeal : GraphiteTheme.slate,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                        onSelected: (val) {
                          if (val) setSheetState(() => selectedMethod = method);
                        },
                      );
                    }).toList(),
                  ),
                  if (cashSourceForMethod(selectedMethod) != null)
                    CashSourceSelector(
                      value: cashSourceForMethod(selectedMethod)!,
                      onChanged: (source) => setSheetState(
                        () => selectedMethod = cashMethodForSource(source),
                      ),
                    ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: noteCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: const InputDecoration(
                      labelText: 'Notes (Optional)',
                      prefixIcon: Icon(CupertinoIcons.doc_text),
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(CupertinoIcons.checkmark_seal_fill),
                      label: const Text('Save Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      onPressed: () async {
                        final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
                        if (amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter a valid payment amount')),
                          );
                          return;
                        }
                        // v2.7.96 pile guard: the loaded pile already
                        // counts the old payment when it was saved cash,
                        // so add it back before comparing with the new
                        // amount.
                        if (isPreviousDayCashMethod(selectedMethod)) {
                          final pile = await loadAvailableSavedCashPile(
                            context.read<FirebaseService>(),
                            paymentDate ?? DateTime.now(),
                          );
                          if (pile != null) {
                            final effectivePile = pile +
                                (isPreviousDayCashMethod(currentMethod)
                                    ? currentAmount
                                    : 0);
                            if (!await confirmSavedCashPile(
                              context,
                              amount: amount,
                              pile: effectivePile,
                            )) {
                              return;
                            }
                          }
                        }
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            backgroundColor: AppTheme.surfaceDark,
                            title: const Text('Update Payment?'),
                            content: Text(
                              passwordGated
                                  ? 'Change this payment from ${AppDateUtils.formatCurrency(currentAmount)} to ${AppDateUtils.formatCurrency(amount)} via $selectedMethod? This will be marked CORRECTED on the record.'
                                  : 'Change this payment to ${AppDateUtils.formatCurrency(amount)} via $selectedMethod? ($remainingMins min left in grace window)',
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal),
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('Update'),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                        // v2.7.141: both sheets snap shut first, the
                        // update runs after them, and the result lands
                        // on the live vendors screen. The update is
                        // idempotent (same values by payment id), so a
                        // retry is safe.
                        await dismissSheetPromptly(ctx);
                        await dismissSheetPromptly(context);
                        await runSaveWithFeedback<void>(
                          screenContext: screenContext,
                          savingMessage: 'Updating payment…',
                          failedMessage: 'Payment update failed',
                          failureMessageForError: (e) =>
                              vendorRecordActionFailureMessage(
                            action: 'edit this payment',
                            error: e,
                          ),
                          save: () => firebaseService.updateVendorPayment(
                            poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                            paymentId: paymentId,
                            newAmount: amount,
                            newMethod: selectedMethod,
                            newNotes: noteCtrl.text.trim(),
                            bypassTimeCheck: passwordGated,
                            auditNote: passwordGated
                                ? correctionAuditSuffix(
                                    oldAmount: currentAmount,
                                    newAmount: amount,
                                  )
                                : null,
                          ),
                          onSaved: (_) async {
                            if (!screenContext.mounted) return;
                            ScaffoldMessenger.of(screenContext).showSnackBar(
                              SnackBar(
                                content: Text('Payment updated to ${AppDateUtils.formatCurrency(amount)}!'),
                                backgroundColor: AppTheme.successGreen,
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showAddBillDialog(BuildContext context) {
    // v2.7.141: the vendors screen's context, via the Navigator — the
    // details sheet's own context is unmounted by the second pop below,
    // which made the old success/error feedback dead code.
    final screenContext = Navigator.of(context).context;
    final firebaseService = context.read<FirebaseService>();
    // Pending-inclusive figures (v2.7.183): the shown billed total
    // and balance count pending bills/payments.
    final billDeltas = _pendingDeltas(firebaseService.pendingOutbox);
    final shownBilled = po.totalCost + billDeltas.billed;
    final shownDue = ((po.totalCost + billDeltas.billed) -
            (po.paidAmount + billDeltas.paid))
        .clamp(0.0, double.infinity);
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String? attachedBillUrl;
    DateTime selectedDate = DateTime.now();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Add Bill / Delivery to PO',
                        style: AppTheme.headlineMedium.copyWith(color: GraphiteTheme.redAccent),
                      ),
                      IconButton(
                        icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Vendor: ${po.vendorName} (PO #${po.id})',
                    style: const TextStyle(color: GraphiteTheme.slate, fontSize: 13),
                  ),
                  Text(
                    'Total Billed so far: ${AppDateUtils.formatCurrency(shownBilled)} | Current Balance: ${AppDateUtils.formatCurrency(shownDue)}',
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: GraphiteTheme.ink, fontSize: 16, fontWeight: FontWeight.bold),
                    decoration: InputDecoration(
                      labelText: 'Bill / Order Delivery Amount (PKR) *',
                      prefixIcon: const Icon(CupertinoIcons.money_dollar),
                      filled: true,
                      fillColor: AppTheme.cardBackground,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      labelText: 'Invoice / Delivery Notes (Optional)',
                      prefixIcon: const Icon(CupertinoIcons.doc_plaintext),
                      filled: true,
                      fillColor: AppTheme.cardBackground,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Bill / Invoice Photo Attachment
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: attachedBillUrl != null
                            ? GraphiteTheme.redAccent.withValues(alpha: 0.5)
                            : Colors.white10,
                      ),
                    ),
                    child: Row(
                      children: [
                        if (attachedBillUrl != null) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              base64Decode(
                                attachedBillUrl!.contains(',')
                                    ? attachedBillUrl!.split(',')[1]
                                    : attachedBillUrl!,
                              ),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 48,
                                height: 48,
                                color: Colors.white10,
                                child: const Icon(CupertinoIcons.photo, color: Colors.white54),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                   'Bill Photo Attached',
                                   style: TextStyle(color: GraphiteTheme.redAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                 ),
                                 Text(
                                   'Invoice saved with order entry',
                                   style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                 ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(CupertinoIcons.trash, color: AppTheme.errorRed, size: 20),
                            onPressed: () => setSheetState(() => attachedBillUrl = null),
                          ),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: GraphiteTheme.redAccent.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(CupertinoIcons.photo_on_rectangle, color: GraphiteTheme.redAccent, size: 22),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Attach Vendor Bill / Invoice',
                                  style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                Text(
                                  'Capture paper bill or upload from gallery',
                                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: GraphiteTheme.redAccent,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            icon: const Icon(CupertinoIcons.plus, size: 16),
                            label: const Text('Add', style: TextStyle(fontWeight: FontWeight.bold)),
                            onPressed: () async {
                              final img = await pickReceiptImage(ctx);
                              if (img != null) {
                                setSheetState(() => attachedBillUrl = img);
                              }
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: selectedDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now(),
                        builder: (context, child) {
                          return Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: const ColorScheme.dark(
                                primary: AppTheme.primaryBlue,
                                surface: AppTheme.surfaceDark,
                                onSurface: AppTheme.textPrimary,
                              ),
                            ),
                            child: child!,
                          );
                        },
                      );
                      if (picked != null) {
                        setSheetState(() => selectedDate = picked);
                      }
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(CupertinoIcons.calendar,
                                  size: 18, color: AppTheme.primaryBlue),
                              const SizedBox(width: 10),
                              Text(
                                'Bill date: ${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const Text(
                            'Change',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.primaryBlue,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GraphiteTheme.redAccent,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(CupertinoIcons.plus_circle_fill),
                      label: const Text('Add to Ledger', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      onPressed: () async {
                        final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
                        if (amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter a valid bill amount (> 0)')),
                          );
                          return;
                        }

                        // A picked past date stamps the bill with its
                        // book date; today keeps the exact now-stamp.
                        final now = DateTime.now();
                        final DateTime? entryDate =
                            selectedDate.year == now.year &&
                                    selectedDate.month == now.month &&
                                    selectedDate.day == now.day
                                ? null
                                : selectedDate;

                        // v2.7.141: both sheets snap shut first, the
                        // save runs after them, and the result lands on
                        // the live vendors screen. One entry id for the
                        // whole save, so a retry after a stalled write
                        // cannot double-add the bill.
                        final entryId =
                            DateTime.now().millisecondsSinceEpoch;
                        await dismissSheetPromptly(ctx);
                        await dismissSheetPromptly(context);
                        await runSaveWithFeedback<void>(
                          screenContext: screenContext,
                          savingMessage: 'Adding bill…',
                          failedMessage: 'Adding bill failed',
                          save: () => firebaseService.addVendorOrderEntry(
                            poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                            amount: amount,
                            notes: noteCtrl.text.trim().isNotEmpty ? noteCtrl.text.trim() : null,
                            billUrl: attachedBillUrl,
                            entryDate: entryDate,
                            entryId: entryId,
                          ),
                          onSaved: (_) async {
                            if (!screenContext.mounted) return;
                            ScaffoldMessenger.of(screenContext).showSnackBar(
                              SnackBar(
                                content: Text('Bill of ${AppDateUtils.formatCurrency(amount)} added to ${po.vendorName}!'),
                                backgroundColor: AppTheme.successGreen,
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Bulk import: paste CSV rows (bills + payments) into the OPEN PO
  /// only. The vendor is fixed by the PO — pasted rows never match a
  /// vendor by name. Preview is mandatory: rows are parsed, validated,
  /// duplicate-flagged, and totalled, and nothing writes until the user
  /// taps Import. Writes go sequentially through the exact
  /// FirebaseService methods the Add Bill / Pay dialogs use, so the
  /// transaction protection, PO-total recomputation, and backdate
  /// stamping are identical to manual entry. If a row fails, the loop
  /// stops at once and reports exactly which rows wrote and which did
  /// not. Create-only: it never edits or deletes existing rows.
  void _showBulkImportDialog(BuildContext context) {
    final pasteCtrl = TextEditingController();
    BulkImportParseResult? preview;
    List<bool> included = const [];
    List<bool> duplicates = const [];
    bool previewStale = false;
    bool importing = false;
    bool importDone = false;
    List<int> writtenLines = const [];
    int totalWrittenCount = 0;
    int? failedLine;
    String? failureMessage;

    String formatBulkDate(DateTime date) {
      final month = date.month.toString().padLeft(2, '0');
      final day = date.day.toString().padLeft(2, '0');
      return '${date.year}-$month-$day';
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          int includedCount() {
            if (preview == null) return 0;
            var count = 0;
            for (var i = 0; i < preview!.rows.length; i++) {
              if (included[i] && preview!.rows[i].isValid) count++;
            }
            return count;
          }

          bool importBlocked() {
            if (preview == null || previewStale || importing) return true;
            if (includedCount() == 0) return true;
            for (var i = 0; i < preview!.rows.length; i++) {
              if (included[i] && !preview!.rows[i].isValid) return true;
            }
            return false;
          }

          Future<void> runImport() async {
            final rows = preview!.rows;
            final toWrite = <BulkImportRow>[];
            for (var i = 0; i < rows.length; i++) {
              if (included[i] && rows[i].isValid) toWrite.add(rows[i]);
            }
            final written = <int>[];
            setSheetState(() {
              importing = true;
              writtenLines = written;
              failedLine = null;
              failureMessage = null;
              importDone = false;
            });
            final service = context.read<FirebaseService>();
            final poId = po.key.isNotEmpty ? po.key : po.id.toString();
            for (var index = 0; index < toWrite.length; index++) {
              final row = toWrite[index];
              try {
                final now = DateTime.now();
                final rowDate = row.date!;
                final entryDate = rowDate.year == now.year &&
                        rowDate.month == now.month &&
                        rowDate.day == now.day
                    ? null
                    : rowDate;
                if (row.isBill) {
                  await service.addVendorOrderEntry(
                    poId: poId,
                    amount: row.amount!,
                    notes: row.note.isNotEmpty ? row.note : null,
                    entryDate: entryDate,
                  );
                } else {
                  await service.recordVendorPayment(
                    poId: poId,
                    vendorId: po.vendorId,
                    amount: row.amount!,
                    paymentMethod: row.method!,
                    notes: row.note.isNotEmpty ? row.note : null,
                    entryDate: entryDate,
                  );
                }
                written.add(row.lineNumber);
                totalWrittenCount++;
                setSheetState(() {});
              } catch (e) {
                setSheetState(() {
                  importing = false;
                  importDone = true;
                  failedLine = row.lineNumber;
                  failureMessage = e.toString();
                  // Rows that already wrote must never write again on a
                  // retry: exclude them so a second Import tap only
                  // retries the failed row and the rows after it.
                  for (var i = 0; i < rows.length; i++) {
                    if (written.contains(rows[i].lineNumber)) {
                      included[i] = false;
                    }
                  }
                });
                return;
              }
            }
            final total = totalWrittenCount;
            setSheetState(() {
              importing = false;
              importDone = true;
            });
            Navigator.pop(ctx);
            Navigator.pop(context);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Imported $total row${total == 1 ? '' : 's'} into PO #${po.id}!',
                ),
                backgroundColor: AppTheme.successGreen,
              ),
            );
          }

          final projection = preview == null
              ? null
              : bulkImportProjection(
                  totalCost: po.totalCost,
                  paidAmount: po.paidAmount,
                  includedRows: [
                    for (var i = 0; i < preview!.rows.length; i++)
                      if (included[i]) preview!.rows[i],
                  ],
                );

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Bulk import bills & payments',
                        style: TextStyle(
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          CupertinoIcons.xmark_circle,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed: importing
                            ? null
                            : () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  Text(
                    'Vendor: ${po.vendorName} (PO #${po.id}) — imports into this PO only.',
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'One row per line: date, kind, amount, method, note. '
                    'Dates as YYYY-MM-DD or DD-MM-YYYY, never in the future. '
                    'Kind is bill or payment. Method is required for payments '
                    '(Cash, Cash (Previous Day), Bank Transfer, JazzCash, '
                    'EasyPaisa, Cheque) and ignored for bills. '
                    'Notes cannot contain commas.',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'This only adds new rows — it never edits or deletes '
                    'existing ones. Nothing is written until you tap Import.',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: pasteCtrl,
                    keyboardType: TextInputType.multiline,
                    minLines: 6,
                    maxLines: 10,
                    onChanged: (_) {
                      if (preview != null && !previewStale) {
                        setSheetState(() => previewStale = true);
                      }
                    },
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      labelText: 'Paste rows (CSV)',
                      hintText: '2026-10-28, bill, 5800, , Book delivery\n'
                          '2026-10-26, payment, 2000, Cash, October payment',
                      prefixIcon: const Icon(CupertinoIcons.doc_text),
                      filled: true,
                      fillColor: AppTheme.cardBackground,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryTeal,
                        side: BorderSide(
                          color: AppTheme.primaryTeal.withValues(alpha: 0.5),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(CupertinoIcons.eye, size: 16),
                      label: const Text(
                        'Preview',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      onPressed: importing
                          ? null
                          : () {
                              final parsed = parseBulkImportText(
                                pasteCtrl.text,
                              );
                              setSheetState(() {
                                preview = parsed;
                                previewStale = false;
                                importDone = false;
                                totalWrittenCount = 0;
                                failedLine = null;
                                failureMessage = null;
                                included = parsed.rows
                                    .map((row) => row.isValid)
                                    .toList();
                                duplicates = parsed.rows
                                    .map(
                                      (row) => bulkRowMatchesExisting(
                                        row: row,
                                        existingEntries: po.orderEntries,
                                        existingPayments: po.payments,
                                      ),
                                    )
                                    .toList();
                              });
                            },
                    ),
                  ),
                  if (previewStale) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Text changed — tap Preview again before importing.',
                      style: TextStyle(
                        color: AppTheme.warningOrange,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (preview != null) ...[
                    const SizedBox(height: 16),
                    if (preview!.rows.isEmpty)
                      const Text(
                        'No rows found — paste at least one row.',
                        style: TextStyle(
                          color: AppTheme.errorRed,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    else ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.cardBackground,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Current due: ${AppDateUtils.formatCurrency(po.balanceDue)}'
                              '  →  Due after import: ${AppDateUtils.formatCurrency(projection!.dueAfter)}',
                              style: const TextStyle(
                                color: GraphiteTheme.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Bills: ${AppDateUtils.formatCurrency(projection.billsTotal)}'
                              '  •  Payments: ${AppDateUtils.formatCurrency(projection.paymentsTotal)}'
                              '  •  ${includedCount()} of ${preview!.rows.length} rows included',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      ...preview!.rows.asMap().entries.map((entryItem) {
                        final index = entryItem.key;
                        final row = entryItem.value;
                        final isIncluded = included[index];
                        final isDuplicate = duplicates[index];
                        return Opacity(
                          opacity: isIncluded ? 1.0 : 0.55,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.cardBackground,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: row.isValid
                                    ? Colors.white10
                                    : AppTheme.errorRed.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Checkbox(
                                  value: isIncluded,
                                  activeColor: AppTheme.primaryTeal,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: row.isValid && !importing
                                      ? (value) {
                                          setSheetState(() {
                                            included[index] =
                                                value ?? false;
                                          });
                                        }
                                      : null,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              'Line ${row.lineNumber}: '
                                              '${row.date == null ? '—' : formatBulkDate(row.date!)}',
                                              style: const TextStyle(
                                                color: GraphiteTheme.ink,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: (row.isBill
                                                      ? GraphiteTheme
                                                          .redAccent
                                                      : AppTheme
                                                          .successGreen)
                                                  .withValues(alpha: 0.15),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              row.kind == null
                                                  ? 'ROW'
                                                  : row.isBill
                                                      ? 'BILL'
                                                      : 'PAYMENT',
                                              style: TextStyle(
                                                color: row.isBill
                                                    ? GraphiteTheme.redAccent
                                                    : AppTheme.successGreen,
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            row.amount == null
                                                ? '—'
                                                : AppDateUtils.formatCurrency(
                                                    row.amount!,
                                                  ),
                                            style: const TextStyle(
                                              color: GraphiteTheme.ink,
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (row.isPayment &&
                                          row.method != null)
                                        Text(
                                          'Method: ${row.method}',
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                            fontSize: 11,
                                          ),
                                        ),
                                      if (row.note.isNotEmpty)
                                        Text(
                                          row.note,
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                            fontSize: 11,
                                          ),
                                        ),
                                      if (!row.isValid)
                                        Text(
                                          row.error!,
                                          style: const TextStyle(
                                            color: AppTheme.errorRed,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      if (row.isValid && isDuplicate)
                                        const Row(
                                          children: [
                                            Icon(
                                              CupertinoIcons
                                                  .exclamationmark_triangle_fill,
                                              size: 11,
                                              color: AppTheme.warningOrange,
                                            ),
                                            SizedBox(width: 4),
                                            Text(
                                              'Possible duplicate of an existing entry',
                                              style: TextStyle(
                                                color: AppTheme.warningOrange,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                      const SizedBox(height: 8),
                      if (importing) ...[
                        const LinearProgressIndicator(
                          color: AppTheme.primaryTeal,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Writing row ${writtenLines.length + 1}…',
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (importDone && failedLine != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.errorRed.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.errorRed.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Import stopped at line $failedLine: '
                                '${writtenLines.length} row(s) written.',
                                style: const TextStyle(
                                  color: AppTheme.errorRed,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (failureMessage != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  failureMessage!,
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 4),
                              Text(
                                writtenLines.isEmpty
                                    ? 'No rows were written.'
                                    : 'Wrote lines: ${writtenLines.join(', ')}.',
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                              const Text(
                                'The remaining rows were NOT written. '
                                'Fix the failed row and import the rest again.',
                                style: TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryTeal,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: const Icon(
                            CupertinoIcons.checkmark_seal_fill,
                          ),
                          label: Text(
                            'Import ${includedCount()} rows',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          onPressed:
                              importBlocked() ? null : () => runImport(),
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showImagePreviewDialog(BuildContext context, String imageUrl, String title) {
    Widget imageWidget;
    if (imageUrl.startsWith('data:image')) {
      try {
        final commaIdx = imageUrl.indexOf(',');
        final base64Str = commaIdx != -1 ? imageUrl.substring(commaIdx + 1) : imageUrl;
        final bytes = base64Decode(base64Str);
        imageWidget = Image.memory(
          bytes,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Center(
            child: Text('Failed to load image', style: TextStyle(color: GraphiteTheme.slate)),
          ),
        );
      } catch (e) {
        imageWidget = Center(
          child: Text('Corrupt image data: $e', style: const TextStyle(color: AppTheme.errorRed)),
        );
      }
    } else {
      imageWidget = Image.network(
        imageUrl,
        fit: BoxFit.contain,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          return const Center(child: CircularProgressIndicator());
        },
        errorBuilder: (_, __, ___) => const Center(
          child: Text('Failed to load image from network', style: TextStyle(color: GraphiteTheme.slate)),
        ),
      );
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black.withValues(alpha: 0.92),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle_fill, color: Colors.white70, size: 24),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Flexible(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: imageWidget,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Pinch to zoom / pan',
                    style: TextStyle(color: GraphiteTheme.slateDim, fontSize: 11),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    ),
                    icon: const Icon(CupertinoIcons.check_mark, size: 16),
                    label: const Text('Close', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Pending billed/paid deltas for this PO (v2.7.183; shared
  /// matcher v2.7.205): the payload poId is po.key, falling back
  /// to the numeric id. A pending bill or payment counts in the
  /// shown totals at once, marked Pending.
  ({double billed, double paid}) _pendingDeltas(
    List<PendingWrite> outbox,
  ) =>
      pendingVendorDeltaForPo(outbox,
          poKey: po.key, poId: po.id.toString());

  @override
  Widget build(BuildContext context) {
    // Pending-inclusive display PO (v2.7.183): the sheet shows this
    // PO with pending bills/payments already counted, marked Pending.
    // The formal records — the PDF statement and the WhatsApp PO —
    // stay server-only (serverPo below), because a pending bill is
    // not yet on the server.
    return ValueListenableBuilder<int>(
      valueListenable: context.read<FirebaseService>().outboxVersion,
      builder: (context, _, __) {
        final svc = context.read<FirebaseService>();
        // `this.po` — the local `po` declared just below shadows the
        // field for the whole builder body, so a bare `po` here would
        // be "referenced before it is declared".
        final serverPo = this.po;
        final deltas = _pendingDeltas(svc.pendingOutbox);
        // Local `po` shadows the field for the whole sheet body, so
        // every shown figure is the pending-inclusive one; serverPo
        // is used only for the PDF and WhatsApp records.
        final po = (deltas.billed == 0 && deltas.paid == 0)
            ? serverPo
            : serverPo.copyWith(
                totalCost: serverPo.totalCost + deltas.billed,
                paidAmount: serverPo.paidAmount + deltas.paid,
              );
        final hasPendingVendor =
            deltas.billed != 0 || deltas.paid != 0;
        // Pending bills/payments for this PO (v2.7.205): EVERY item
        // the shared matcher counts in the totals renders a
        // tappable pending row — no skip for an empty entry/payment
        // id, a missing display row, or an entry id the server
        // already holds. Those skips left items counted in the
        // totals and banner with no row to tap, so Send anyway /
        // Discard were unreachable ("nothing works", 2026-12-17).
        // A landed copy clears itself on the next flush
        // (pendingItemAlreadyOnServer); until then its row is the
        // user's decision point, next to the server row.
        final pendingBills = <Map<String, dynamic>>[];
        final pendingPayments = <Map<String, dynamic>>[];
        final pendingItemsByKey = <String, PendingWrite>{};
        for (final item in pendingVendorItemsForPo(svc.pendingOutbox,
            poKey: serverPo.key, poId: serverPo.id.toString())) {
          pendingItemsByKey[item.key] = item;
          if (item.kind == PendingWriteKind.vendorPayment) {
            pendingPayments.add(item.displayRowOrFallback());
            continue;
          }
          pendingBills.add(item.displayRowOrFallback());
          // A whole-PO save can carry payments too: show them with
          // the pending bill, each tappable to the same dialog.
          if (item.kind == PendingWriteKind.vendorPo) {
            final payloadPayments = item.payload['payments'];
            if (payloadPayments is List) {
              var payIndex = 0;
              for (final pay in payloadPayments) {
                if (pay is! Map) continue;
                final payMap = Map<String, dynamic>.from(pay);
                payMap['pending'] = true;
                payMap['key'] = item.key;
                if (item.duplicateSuspected) {
                  payMap['duplicateSuspected'] = true;
                }
                payMap['id'] ??= '${item.key}_pay_${payIndex++}';
                pendingPayments.add(payMap);
              }
            }
          }
        }
        final shownEntries = [...serverPo.orderEntries, ...pendingBills];
        final shownPayments = [...serverPo.payments, ...pendingPayments];
        final isCleared = po.balanceDue <= 0;

    DateTime parsedTime;
    try {
      parsedTime = DateTime.parse(po.timestamp);
    } catch (_) {
      parsedTime = DateTime.now();
    }

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: AppTheme.surfaceDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      // Whole sheet scrolls (expenses-sheet parity): header, totals,
      // actions and entries all live in one scroll view, so nothing can
      // overflow on short screens and the keyboard never traps content
      // at the bottom. The bottom padding grows with the
      // keyboard (viewInsets) so focused content stays reachable.
      // Dragging the list dismisses the keyboard (v2.7.30): on iOS a
      // drag that leaves the keyboard up reads as "the sheet will not
      // scroll", so the drag itself must put the keyboard away.
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        children: [
          // Drag Indicator
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: AppTheme.textPrimary.withValues(alpha: 0.2),
                  child: const Icon(CupertinoIcons.cube_box_fill, color: AppTheme.textPrimary, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        po.vendorName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (po.contactPerson.isNotEmpty && po.contactPerson != po.vendorName) ...[
                            const Icon(CupertinoIcons.person, size: 13, color: AppTheme.textSecondary),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                po.contactPerson,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          if (po.phone.isNotEmpty) ...[
                            const Icon(CupertinoIcons.phone, size: 13, color: AppTheme.textSecondary),
                            const SizedBox(width: 4),
                            Text(po.phone, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(CupertinoIcons.xmark_circle_fill, color: Colors.white60, size: 28),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // Payment & Status Overview Card
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isCleared
                      ? [AppTheme.successGreen.withValues(alpha: 0.4), AppTheme.successGreen.withValues(alpha: 0.2)]
                      : [AppTheme.errorRed.withValues(alpha: 0.4), AppTheme.errorRed.withValues(alpha: 0.2)],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isCleared ? AppTheme.successGreen.withValues(alpha: 0.4) : AppTheme.errorRed.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Expanded so a large balance or the pending
                      // note wraps instead of pushing the icon
                      // buttons off the card (v2.7.203).
                      Expanded(
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isCleared ? 'ACCOUNT STATUS: CLEARED' : 'PENDING BALANCE DUE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.1,
                              color: isCleared ? AppTheme.successGreen : AppTheme.errorRed,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${AppDateUtils.formatCurrency(po.balanceDue)}',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                              color: isCleared ? AppTheme.successGreen : AppTheme.errorRed,
                            ),
                          ),
                          // Pending-inclusive balance (v2.7.183): the
                          // figure above already counts pending bills
                          // and payments — this marker says so until
                          // they land.
                          if (hasPendingVendor)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Includes pending bills/payments — not yet on the server',
                                style: const TextStyle(
                                    color: AppTheme.warningOrange,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                        ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Row(
                        children: [
                          if (po.phone.isNotEmpty)
                            IconButton.filled(
                              style: IconButton.styleFrom(backgroundColor: const Color(0xFF25D366)),
                              icon: const Icon(CupertinoIcons.chat_bubble_2_fill, color: Colors.white, size: 20),
                              tooltip: 'Send PO via WhatsApp',
                              onPressed: () => WhatsAppHelper.sendVendorPO(po: serverPo),
                            ),
                          const SizedBox(width: 4),
                          Builder(
                            builder: (btnContext) => IconButton.filled(
                              // textPrimary is near-white in Noir
                              // Graphite; a white icon on it rendered
                              // as a blank circle (v2.7.203). Black
                              // icon, matching Record Payment beside it.
                              style: IconButton.styleFrom(backgroundColor: AppTheme.textPrimary),
                              icon: const Icon(CupertinoIcons.arrow_up_doc_fill, color: Colors.black, size: 20),
                              tooltip: 'Export Account PDF & Share (WhatsApp, Email…)',
                              onPressed: () async {
                                try {
                                final paymentRows = <Map<String, String>>[];
                                for (final p in serverPo.payments) {
                                  try {
                                    final m = Map<String, dynamic>.from(p as Map);
                                    final double amt = (m['amount'] is num)
                                        ? (m['amount'] as num).toDouble()
                                        : (double.tryParse(m['amount']?.toString() ?? '') ?? 0.0);
                                    paymentRows.add({
                                      'date': m['timestamp']?.toString() ?? '',
                                      'method': displayPaymentMethod(m['payment_method']?.toString() ?? 'Cash'),
                                      'notes': (m['notes']?.toString() ?? '').isEmpty ? '-' : m['notes'].toString(),
                                      'amount': amt.toStringAsFixed(2),
                                    });
                                  } catch (_) {}
                                }
                                final itemRows = serverPo.items.map((i) {
                                  final m = Map<String, dynamic>.from(i as Map);
                                  final int qty = (m['qty'] is num) ? (m['qty'] as num).toInt() : (int.tryParse(m['qty']?.toString() ?? '') ?? 1);
                                  final double cost = (m['cost_price'] is num) ? (m['cost_price'] as num).toDouble() : (double.tryParse(m['cost_price']?.toString() ?? '') ?? 0.0);
                                  return <String, String>{
                                    'name': (m['product_name']?.toString() ?? m['name']?.toString() ?? 'Item'),
                                    'qty': '$qty',
                                    'unitCost': '${AppDateUtils.formatCurrency(cost)}',
                                    'total': '${AppDateUtils.formatCurrency((qty * cost))}',
                                  };
                                }).toList();
                                // Bills live in order_entries (each Add Bill
                                // appends one with an amount + notes), not
                                // in items — a PO built from bills alone
                                // printed an empty items table. Include
                                // each bill as one line; the totals above
                                // the table still come from the PO itself,
                                // so this never changes the billed figure.
                                for (final entry in serverPo.orderEntries) {
                                  try {
                                    final m = Map<String, dynamic>.from(entry as Map);
                                    final double amt = (m['amount'] is num)
                                        ? (m['amount'] as num).toDouble()
                                        : (double.tryParse(m['amount']?.toString() ?? '') ?? 0.0);
                                    final notes = m['notes']?.toString().trim() ?? '';
                                    itemRows.add(<String, String>{
                                      'name': notes.isNotEmpty ? notes : 'Bill / delivery',
                                      'qty': '1',
                                      'unitCost': '${AppDateUtils.formatCurrency(amt)}',
                                      'total': '${AppDateUtils.formatCurrency(amt)}',
                                    });
                                  } catch (_) {}
                                }

                                await StatementPdfHelper.shareVendorStatement(
                                  vendorName: serverPo.vendorName,
                                  phone: serverPo.phone,
                                  poNumber: serverPo.id,
                                  poStatus: serverPo.status,
                                  totalBilled: serverPo.totalCost,
                                  totalPaid: serverPo.paidAmount,
                                  balanceDue: serverPo.balanceDue,
                                  items: itemRows,
                                  payments: paymentRows,
                                  sharePositionOrigin:
                                      StatementPdfHelper.shareOriginFromContext(btnContext),
                                );
                              } catch (err) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Could not generate PDF: $err'),
                                      backgroundColor: AppTheme.errorRed,
                                    ),
                                  );
                                }
                              }
                            },
                          ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            style: IconButton.styleFrom(backgroundColor: AppTheme.primaryTeal),
                            icon: const Icon(CupertinoIcons.money_dollar, color: Colors.black, size: 20),
                            tooltip: 'Record Payment',
                            onPressed: () => _showRecordPaymentDialog(context),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: Colors.white12),
                  const SizedBox(height: 12),
                  // Each stat Expanded so large amounts (e.g.
                  // Rs. 172,470) ellipsize instead of overflowing
                  // the card on narrow screens (v2.7.203). The third
                  // stat is delivery, not payment — labelled so.
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: _StatItem(label: 'Total Billed', value: '${AppDateUtils.formatCurrency(po.totalCost)}', color: GraphiteTheme.ink),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 4,
                        child: _StatItem(label: 'Total Paid', value: '${AppDateUtils.formatCurrency(po.paidAmount)}', color: AppTheme.successGreen),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: _StatItem(label: 'Delivery', value: po.status, color: po.isReceived ? AppTheme.successGreen : AppTheme.warningOrange),
                      ),
                    ],
                  ),
                  // Pending-inclusive stats (v2.7.183): Billed & Paid
                  // above already count pending entries.
                  if (hasPendingVendor)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Billed & paid above include pending entries — not yet on the server',
                          style: const TextStyle(
                              color: AppTheme.warningOrange,
                              fontSize: 11,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Quick Action Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.errorRed,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(CupertinoIcons.plus_circle_fill, size: 16),
                    label: const Text('+ Add Bill', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    onPressed: () => _showAddBillDialog(context),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: po.isReceived ? AppTheme.warningOrange : AppTheme.successGreen,
                      side: BorderSide(
                        color: po.isReceived ? AppTheme.warningOrange.withValues(alpha: 0.5) : AppTheme.successGreen.withValues(alpha: 0.5),
                      ),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: Icon(po.isReceived ? CupertinoIcons.arrow_counterclockwise : CupertinoIcons.check_mark, size: 16),
                    label: Text(
                      po.isReceived ? 'Pending' : 'Received',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () async {
                      final newStatus = po.isReceived ? 'Pending' : 'Received';
                      await context.read<FirebaseService>().updatePurchaseOrderStatus(po.key.isNotEmpty ? po.key : po.id.toString(), newStatus);
                      if (!context.mounted) return;
                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(context);
                      messenger.showSnackBar(
                        SnackBar(content: Text('PO #${po.id} marked as $newStatus')),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: AppTheme.cardBackground,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: Colors.white24)),
                  ),
                  icon: const Icon(CupertinoIcons.pencil, size: 16, color: GraphiteTheme.slate),
                  tooltip: 'Edit PO Profile',
                  onPressed: () async {
                    // Old POs need the admin password before editing.
                    if (isVendorRecordPastGraceWindow(<String, dynamic>{
                      'id': po.id,
                      'created_at': po.createdAt,
                      'timestamp': po.timestamp,
                    })) {
                      final allowed =
                          await AdminPasswordGate.requireAdminPassword(
                        context,
                        isOldRecord: true,
                        actionLabel: 'Edit purchase order #${po.id}.',
                      );
                      if (!context.mounted) return;
                      if (!allowed) {
                        // A refused gate must report instead of
                        // returning silently — as a dialog, because
                        // a snackbar renders under this sheet.
                        await AdminPasswordGate.showAdminGateMessageDialog(
                          context,
                          title: 'Admin password required',
                          message:
                              'Admin password is required to edit an entry entered more than 30 minutes ago.',
                        );
                        return;
                      }
                      Navigator.pop(context);
                      onEdit(passwordGated: true);
                      return;
                    }
                    Navigator.pop(context);
                    onEdit();
                  },
                ),
              ],
            ),
          ),

          // Bulk import: paste-CSV bills & payments into this PO only.
          // Create-only; it never edits or deletes existing rows.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryTeal,
                  side: BorderSide(
                    color: AppTheme.primaryTeal.withValues(alpha: 0.5),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(CupertinoIcons.doc_text, size: 16),
                label: const Text(
                  'Bulk import bills & payments',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: () => _showBulkImportDialog(context),
              ),
            ),
          ),

          // Details List (Items / Order History / Payments / Notes)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Order Info Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.cardBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Purchase Order Details',
                        style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      _DetailRow(label: 'PO ID', value: '#${po.id}'),
                      _DetailRow(label: 'Date & Time', value: AppDateUtils.formatDateTime(parsedTime)),
                      _DetailRow(label: 'Delivery Status', value: po.status),
                      _DetailRow(label: 'Payment Status', value: po.paymentStatus),
                      if (po.email.isNotEmpty) _DetailRow(label: 'Email', value: po.email),
                      if (po.notes.isNotEmpty) _DetailRow(label: 'Notes', value: po.notes),
                      if (po.billUrl != null && po.billUrl!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Bill / Receipt', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                              InkWell(
                                onTap: () => _showImagePreviewDialog(context, po.billUrl!, 'PO #${po.id} Bill Receipt'),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: GraphiteTheme.redAccent.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: GraphiteTheme.redAccent.withValues(alpha: 0.5)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(CupertinoIcons.photo, size: 12, color: GraphiteTheme.redAccent),
                                      SizedBox(width: 4),
                                      Text('View Attached Bill', style: TextStyle(color: GraphiteTheme.redAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Order Items (if any)
                if (po.items.isNotEmpty) ...[
                  const Text(
                    'Purchased Items',
                    style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  ...po.items.map((item) {
                    final String name = item['product_name']?.toString() ?? item['name']?.toString() ?? 'Item';
                    final int qty = (item['qty'] is num) ? (item['qty'] as num).toInt() : (int.tryParse(item['qty']?.toString() ?? '') ?? 1);
                    final double cost = (item['cost_price'] is num) ? (item['cost_price'] as num).toDouble() : (double.tryParse(item['cost_price']?.toString() ?? '') ?? 0.0);
                    final double total = qty * cost;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Expanded so a long product name
                          // ellipsizes instead of pushing the total
                          // off the card (v2.7.203).
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: GraphiteTheme.ink, fontSize: 13, fontWeight: FontWeight.w600)),
                                Text('$qty units @ ${AppDateUtils.formatCurrency(cost)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('${AppDateUtils.formatCurrency(total)}', style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                ],

                // Phase 5 cost guard: weighted-average cost offers +
                // margin-erosion highlights for the PO's items. Renders
                // nothing when the PO has no items or no catalog match.
                _PoCostGuardSection(po: po),

                // Order Entries / Invoices breakdown
                // Bills: server entries first, then pending bills
                // (v2.7.183) — a pending bill already counts in the
                // totals above, marked Pending. No Undo on a pending
                // row: it is not on the server yet.
                if (shownEntries.isNotEmpty) ...[
                  const Text(
                    'Order Invoices / Billing History',
                    style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  ...shownEntries.asMap().entries.map((entryItem) {
                    final int idx = entryItem.key;
                    final entry = entryItem.value;
                    final double amount = (entry['amount'] is num) ? (entry['amount'] as num).toDouble() : (double.tryParse(entry['amount']?.toString() ?? '') ?? 0.0);
                    final String notes = entry['notes']?.toString() ?? 'Purchase order entry';
                    final String time = entry['timestamp']?.toString() ?? '';
                    final String? billUrl = entry['bill_url']?.toString();
                    final dynamic entryId = entry['id'] ?? idx;
                    final isPendingRow =
                        entry is Map && entry['pending'] == true;

                    // Minutes left in the 30-minute grace window,
                    // shown on young rows; old rows are gated by the
                    // admin password instead of being locked.
                    final remainingMins =
                        vendorRecordGraceRemainingMinutes(entry);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white10),
                      ),
                      // Title full width first, amount + Undo on
                      // their own row below — the pattern the payment
                      // rows already use. Sharing one Row let a long
                      // title ("Purchase order delivery / bill") wrap
                      // into and crowd the amount (v2.7.203).
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(notes, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: GraphiteTheme.ink, fontSize: 12, fontWeight: FontWeight.w600)),
                              ),
                                    if (billUrl != null && billUrl.isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      InkWell(
                                        onTap: () => _showImagePreviewDialog(context, billUrl, 'Bill / Invoice #$entryId'),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: GraphiteTheme.platinum.withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: GraphiteTheme.platinum.withValues(alpha: 0.4)),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(CupertinoIcons.photo, size: 10, color: AppTheme.primaryCyan),
                                              SizedBox(width: 3),
                                              Text('Bill Receipt', style: TextStyle(color: AppTheme.primaryCyan, fontSize: 10, fontWeight: FontWeight.bold)),
                                            ],
                                          ),
                                        ),
                                      ),
                              ],
                            ],
                          ),
                          if (time.isNotEmpty)
                            Text(time.length > 16 ? time.substring(0, 16) : time, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('${AppDateUtils.formatCurrency(amount)}', style: const TextStyle(color: AppTheme.primaryCyan, fontWeight: FontWeight.bold)),
                              // Pending row (v2.7.183): no Undo — the
                              // bill is not on the server yet. Tap the
                              // chip to retry or discard it.
                              if (isPendingRow)
                                InkWell(
                                  onTap: () {
                                    final item = pendingItemsByKey[
                                        entry['key']?.toString() ?? ''];
                                    if (item != null) {
                                      showPendingWriteDialog(context, item);
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTheme.warningOrange.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: AppTheme.warningOrange.withValues(alpha: 0.4)),
                                    ),
                                    child: const Text(
                                      'Pending',
                                      style: TextStyle(color: AppTheme.warningOrange, fontSize: 10, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                )
                              else
                                InkWell(
                                onTap: () async {
                                  // Old entries need the admin password
                                  // first; young entries undo as before.
                                  final isOld =
                                      isVendorRecordPastGraceWindow(entry);
                                  if (isOld) {
                                    final allowed = await AdminPasswordGate
                                        .requireAdminPassword(
                                      context,
                                      isOldRecord: true,
                                      actionLabel:
                                          'Delete this order delivery of ${AppDateUtils.formatCurrency(amount)}.',
                                    );
                                    if (!context.mounted) return;
                                    if (!allowed) {
                                      // A refused gate must report instead
                                      // of returning silently — as a
                                      // dialog, because a snackbar
                                      // renders under this sheet.
                                      await AdminPasswordGate
                                          .showAdminGateMessageDialog(
                                        context,
                                        title: 'Admin password required',
                                        message:
                                            'Admin password is required to undo an entry entered more than 30 minutes ago.',
                                      );
                                      return;
                                    }
                                  }
                                  final fb = context.read<FirebaseService>();
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (c) => AlertDialog(
                                      backgroundColor: AppTheme.surfaceDark,
                                      title: const Text('Undo Order Delivery?'),
                                      content: Text('Remove this order delivery of ${AppDateUtils.formatCurrency(amount)}?${isOld ? '' : ' ($remainingMins min left in grace window)'}'),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
                                          onPressed: () => Navigator.pop(c, true),
                                          child: const Text('Remove'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    try {
                                      // Bounded wait: a stalled delete must
                                      // report instead of hanging silently.
                                      await awaitVendorDelete(
                                        fb.deleteVendorOrderEntry(
                                          poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                                          entryId: entryId,
                                          bypassTimeCheck: isOld,
                                        ),
                                      );
                                      if (context.mounted) {
                                        final messenger =
                                            ScaffoldMessenger.of(context);
                                        Navigator.pop(context); // close sheet
                                        messenger.showSnackBar(
                                          const SnackBar(content: Text('Order delivery removed!'), backgroundColor: AppTheme.errorRed),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        await AdminPasswordGate
                                            .showAdminGateMessageDialog(
                                          context,
                                          title: 'Bill not deleted',
                                          message:
                                              vendorRecordActionFailureMessage(action: 'delete this bill', error: e),
                                        );
                                      }
                                    }
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AppTheme.errorRed.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.3)),
                                  ),
                                  child: Text(
                                    isVendorRecordPastGraceWindow(entry)
                                        ? 'Undo'
                                        : 'Undo (${remainingMins}m)',
                                    style: const TextStyle(color: AppTheme.errorRed, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                ],

                // Payment History breakdown: server payments first,
                // then pending payments (v2.7.183) — a pending payment
                // already counts in Total Paid above, marked Pending.
                // No Edit/Delete on a pending row: it is not on the
                // server yet.
                if (shownPayments.isNotEmpty) ...[
                  const Text(
                    'Payments Made to Vendor',
                    style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  ...shownPayments.asMap().entries.map((payItem) {
                    final int idx = payItem.key;
                    final p = payItem.value;
                    final double amount = (p['amount'] is num) ? (p['amount'] as num).toDouble() : (double.tryParse(p['amount']?.toString() ?? '') ?? 0.0);
                    final String method = displayPaymentMethod(p['payment_method']?.toString() ?? 'Cash');
                    final String time = p['timestamp']?.toString() ?? '';
                    final String notes = p['notes']?.toString() ?? '';
                    final String? receiptUrl = p['receipt_url']?.toString();
                    final dynamic paymentId = p['id'] ?? idx;
                    final isPendingRow =
                        p is Map && p['pending'] == true;

                    // Minutes left in the 30-minute grace window,
                    // shown on young rows; old rows are gated by the
                    // admin password instead of being locked.
                    final remainingMins =
                        vendorRecordGraceRemainingMinutes(p);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.successGreen.withValues(alpha: 0.2)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Method line first, full width: it used to share
                          // one Row with the amount and both buttons, and
                          // a long method ("Cash (Saved / Prev. Day)") plus
                          // the receipt chip squeezed it to one character
                          // per line. It now gets the whole row.
                          Row(
                            children: [
                              const Icon(CupertinoIcons.checkmark_circle_fill, color: AppTheme.successGreen, size: 16),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text('Paid via $method', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: GraphiteTheme.ink, fontSize: 12, fontWeight: FontWeight.w600)),
                              ),
                              if (receiptUrl != null && receiptUrl.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                InkWell(
                                  onTap: () => _showImagePreviewDialog(context, receiptUrl, 'Payment Receipt #$paymentId'),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.successGreen.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: AppTheme.successGreen.withValues(alpha: 0.4)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(CupertinoIcons.doc_plaintext, size: 10, color: AppTheme.successGreen),
                                        SizedBox(width: 3),
                                        Text('Slip Receipt', style: TextStyle(color: AppTheme.successGreen, fontSize: 10, fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (notes.isNotEmpty)
                            Text(notes, style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11)),
                          if (time.isNotEmpty)
                            Text(time.length > 16 ? time.substring(0, 16) : time, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10)),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('-${AppDateUtils.formatCurrency(amount)}', style: const TextStyle(color: AppTheme.successGreen, fontWeight: FontWeight.bold)),
                              // Pending row (v2.7.183): no Edit/Delete —
                              // the payment is not on the server yet.
                              // Tap the chip to retry or discard it.
                              if (isPendingRow)
                                InkWell(
                                  onTap: () {
                                    final item = pendingItemsByKey[
                                        p['key']?.toString() ?? ''];
                                    if (item != null) {
                                      showPendingWriteDialog(context, item);
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTheme.warningOrange.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: AppTheme.warningOrange.withValues(alpha: 0.4)),
                                    ),
                                    child: const Text(
                                      'Pending',
                                      style: TextStyle(color: AppTheme.warningOrange, fontSize: 10, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                )
                              else
                                Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  InkWell(
                                onTap: () async {
                                  // Old payments need the admin password
                                  // first; young payments edit as before.
                                  final isOld =
                                      isVendorRecordPastGraceWindow(p);
                                  if (isOld) {
                                    final allowed = await AdminPasswordGate
                                        .requireAdminPassword(
                                      context,
                                      isOldRecord: true,
                                      actionLabel:
                                          'Edit this payment of ${AppDateUtils.formatCurrency(amount)}.',
                                    );
                                    if (!context.mounted) return;
                                    if (!allowed) {
                                      // A refused gate must report instead
                                      // of returning silently — as a
                                      // dialog, because a snackbar
                                      // renders under this sheet.
                                      await AdminPasswordGate
                                          .showAdminGateMessageDialog(
                                        context,
                                        title: 'Admin password required',
                                        message:
                                            'Admin password is required to edit an entry entered more than 30 minutes ago.',
                                      );
                                      return;
                                    }
                                  }
                                  _showEditVendorPaymentDialog(
                                    context,
                                    paymentId: paymentId,
                                    currentAmount: amount,
                                    currentMethod: method,
                                    currentNotes: notes,
                                    remainingMins: remainingMins,
                                    passwordGated: isOld,
                                    paymentDate: DateTime.tryParse(
                                      time.replaceAll(' ', 'T'),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryTeal.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: AppTheme.primaryTeal.withValues(alpha: 0.3)),
                                  ),
                                  child: Text(
                                    isVendorRecordPastGraceWindow(p)
                                        ? 'Edit'
                                        : 'Edit (${remainingMins}m)',
                                    style: const TextStyle(color: AppTheme.primaryTeal, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: () async {
                                  // Old payments need the admin password
                                  // first; young payments undo as before.
                                  final isOld =
                                      isVendorRecordPastGraceWindow(p);
                                  if (isOld) {
                                    final allowed = await AdminPasswordGate
                                        .requireAdminPassword(
                                      context,
                                      isOldRecord: true,
                                      actionLabel:
                                          'Delete this payment of ${AppDateUtils.formatCurrency(amount)} via $method.',
                                    );
                                    if (!context.mounted) return;
                                    if (!allowed) {
                                      // A refused gate must report instead
                                      // of returning silently — as a
                                      // dialog, because a snackbar
                                      // renders under this sheet.
                                      await AdminPasswordGate
                                          .showAdminGateMessageDialog(
                                        context,
                                        title: 'Admin password required',
                                        message:
                                            'Admin password is required to undo an entry entered more than 30 minutes ago.',
                                      );
                                      return;
                                    }
                                  }
                                  final fb = context.read<FirebaseService>();
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (c) => AlertDialog(
                                      backgroundColor: AppTheme.surfaceDark,
                                      title: const Text('Undo Payment?'),
                                      content: Text('Remove this payment installment of ${AppDateUtils.formatCurrency(amount)}?${isOld ? '' : ' ($remainingMins min left in grace window)'}'),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
                                          onPressed: () => Navigator.pop(c, true),
                                          child: const Text('Remove'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    try {
                                      // Bounded wait: a stalled delete must
                                      // report instead of hanging silently.
                                      await awaitVendorDelete(
                                        fb.deleteVendorPayment(
                                          poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                                          paymentId: paymentId,
                                          bypassTimeCheck: isOld,
                                        ),
                                      );
                                      if (context.mounted) {
                                        final messenger =
                                            ScaffoldMessenger.of(context);
                                        Navigator.pop(context); // close sheet
                                        messenger.showSnackBar(
                                          const SnackBar(content: Text('Payment installment removed! Balance restored.'), backgroundColor: AppTheme.errorRed),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        await AdminPasswordGate
                                            .showAdminGateMessageDialog(
                                          context,
                                          title: 'Payment not deleted',
                                          message:
                                              vendorRecordActionFailureMessage(action: 'delete this payment', error: e),
                                        );
                                      }
                                    }
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AppTheme.errorRed.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.3)),
                                  ),
                                  child: Text(
                                    isVendorRecordPastGraceWindow(p)
                                        ? 'Undo'
                                        : 'Undo (${remainingMins}m)',
                                    style: const TextStyle(color: AppTheme.errorRed, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ],
      ),
    );
      },
    );
  }
}

class _StatItem extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatItem({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
        const SizedBox(height: 2),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.bold)),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(color: GraphiteTheme.ink, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Phase 5 cost guard, shown under Purchased Items on the PO sheet.
///
/// For each PO item matched to a catalog product, compares the PO unit
/// cost with the catalog cost:
/// - Changed cost -> a one-tap weighted-average cost update offer.
///   Tapping it asks for an explicit confirm and updates ONLY
///   cost_price; the selling price is never changed, and nothing is
///   applied when the PO is marked Received (receiving only flips the
///   status, as before).
/// - Selling price at/below the unit cost -> the SKU is highlighted
///   in red, whether or not its cost changed.
///
/// Renders nothing when the PO has no items, no catalog product
/// matches, or the products stream has not loaded yet (fail-open:
/// a slow catalog read never blocks the sheet).
class _PoCostGuardSection extends StatefulWidget {
  final PurchaseOrderModel po;

  const _PoCostGuardSection({required this.po});

  @override
  State<_PoCostGuardSection> createState() => _PoCostGuardSectionState();
}

class _PoCostGuardSectionState extends State<_PoCostGuardSection> {
  /// Created once: creating it in build() would resubscribe — and
  /// replay the whole catalog — on every rebuild.
  late final Stream<List<Product>> _productsStream;

  /// Catalog keys whose cost was updated from this sheet already:
  /// hidden at once instead of waiting for the stream to refresh.
  final Set<String> _applied = {};

  @override
  void initState() {
    super.initState();
    _productsStream =
        context.read<FirebaseService>().getProductsStream();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.po.items.isEmpty) return const SizedBox.shrink();
    return StreamBuilder<List<Product>>(
      stream: _productsStream,
      initialData: context.read<FirebaseService>().cachedProducts,
      builder: (context, snapshot) {
        final products = snapshot.data ?? const <Product>[];
        if (products.isEmpty) return const SizedBox.shrink();

        final offers = costGuardOffers(
          items: widget.po.items,
          products: products,
        ).where((o) => !_applied.contains(o.product.syncKey)).toList();

        // Margin-eroded SKUs whose cost did NOT change: no offer
        // (there is nothing to update), but the red highlight still
        // applies. Offer rows already carry their own red warning.
        final offeredKeys = {
          for (final o in offers) o.product.syncKey,
        };
        final erodedOnly = <Product>[];
        final erodedCosts = <String, double>{};
        final erodedSeen = <String>{};
        for (final raw in widget.po.items) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final product = findCatalogProductForPoItem(
            products: products,
            item: item,
          );
          if (product == null) continue;
          if (offeredKeys.contains(product.syncKey)) continue;
          if (_applied.contains(product.syncKey)) continue;
          // One row per SKU even if the PO lists it twice.
          if (!erodedSeen.add(product.syncKey)) continue;
          final unitCost = poItemUnitCost(item);
          if (isMarginEroded(
            sellingPrice: product.price,
            unitCost: unitCost,
          )) {
            erodedOnly.add(product);
            erodedCosts[product.syncKey] = unitCost;
          }
        }

        if (offers.isEmpty && erodedOnly.isEmpty) {
          return const SizedBox.shrink();
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Cost & Margin Check',
              style: TextStyle(
                color: GraphiteTheme.ink,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 8),
            for (final offer in offers) ...[
              _offerRow(offer),
              const SizedBox(height: 6),
            ],
            for (final product in erodedOnly) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.cardBackground,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppTheme.errorRed.withValues(alpha: 0.5),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: const TextStyle(
                        color: AppTheme.errorRed,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Selling ${AppDateUtils.formatCurrency(product.price)} is at or below the PO unit cost ${AppDateUtils.formatCurrency(erodedCosts[product.syncKey] ?? product.costPrice)} — no margin left. The cost already matches, so no update is offered.',
                      style: const TextStyle(
                        color: AppTheme.errorRed,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
            const SizedBox(height: 6),
          ],
        );
      },
    );
  }

  Widget _offerRow(CostGuardOffer offer) {
    final product = offer.product;
    final oldCost = product.costPrice;
    final qtyText = offer.receivedQty.truncateToDouble() == offer.receivedQty
        ? offer.receivedQty.toStringAsFixed(0)
        : offer.receivedQty.toString();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: offer.eroded
              ? AppTheme.errorRed.withValues(alpha: 0.5)
              : AppTheme.primaryTeal.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            product.name,
            style: TextStyle(
              color: offer.eroded ? AppTheme.errorRed : GraphiteTheme.ink,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Cost ${AppDateUtils.formatCurrency(oldCost)} → weighted average ${AppDateUtils.formatCurrency(offer.weightedCost)} '
            '(${product.stock} in stock @ ${AppDateUtils.formatCurrency(oldCost)} + $qtyText received @ ${AppDateUtils.formatCurrency(offer.newUnitCost)})',
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 11,
            ),
          ),
          if (offer.eroded) ...[
            const SizedBox(height: 2),
            Text(
              'Selling ${AppDateUtils.formatCurrency(product.price)} is at or below the new cost — margin eroded. The selling price will not change.',
              style: const TextStyle(
                color: AppTheme.errorRed,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.primaryTeal,
                side: BorderSide(
                  color: AppTheme.primaryTeal.withValues(alpha: 0.5),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(CupertinoIcons.arrow_2_circlepath, size: 14),
              label: Text(
                'Update cost to ${AppDateUtils.formatCurrency(offer.weightedCost)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: () => _confirmCostUpdate(offer),
            ),
          ),
        ],
      ),
    );
  }

  /// Explicit confirm, then a cost-only write. Never auto-applies:
  /// declining leaves the catalog cost exactly as it was.
  Future<void> _confirmCostUpdate(CostGuardOffer offer) async {
    final product = offer.product;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Update cost price?'),
        content: Text(
          'Change ${product.name} cost from '
          '${AppDateUtils.formatCurrency(product.costPrice)} to '
          '${AppDateUtils.formatCurrency(offer.weightedCost)} '
          '(weighted average)?\n\n'
          'Selling price ${AppDateUtils.formatCurrency(product.price)} stays unchanged. '
          'Only the catalog cost is updated.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Update cost'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await context.read<FirebaseService>().updateProductCostPrice(
            productKey: product.syncKey,
            costPrice: offer.weightedCost,
          );
      if (!mounted) return;
      setState(() => _applied.add(product.syncKey));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${product.name} cost updated to ${AppDateUtils.formatCurrency(offer.weightedCost)}.',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cost update failed: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }
}

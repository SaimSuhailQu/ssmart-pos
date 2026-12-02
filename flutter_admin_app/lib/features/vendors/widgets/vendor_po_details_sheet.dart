import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/whatsapp_helper.dart';
import 'package:ssmart_pos_admin/core/utils/statement_pdf_helper.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_bulk_import_parser.dart';
import 'package:ssmart_pos_admin/features/settings/widgets/admin_password_dialogs.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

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
    final amountCtrl = TextEditingController(
      text: po.balanceDue > 0 ? po.balanceDue.toStringAsFixed(0) : '',
    );
    final noteCtrl = TextEditingController();
    String selectedMethod = 'Cash';
    String? attachedReceiptUrl;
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
                    'Current Balance Due: ${AppDateUtils.formatCurrency(po.balanceDue)}',
                    style: TextStyle(
                      color: po.balanceDue > 0 ? AppTheme.errorRed : AppTheme.successGreen,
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
                  if ((double.tryParse(amountCtrl.text.trim()) ?? 0) > po.balanceDue && po.balanceDue > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Warning: this payment is more than the balance due (${AppDateUtils.formatCurrency(po.balanceDue)}). The extra amount will be recorded as an overpayment.',
                      style: const TextStyle(color: AppTheme.errorRed, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text('Payment Method:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['Cash', 'Cash (Tomorrow)', 'Bank Transfer', 'JazzCash', 'EasyPaisa', 'Cheque'].map((method) {
                      final isSelected = selectedMethod == method;
                      return ChoiceChip(
                        label: Text(method),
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
                  if (selectedMethod == 'Cash (Tomorrow)')
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        "Paid from tomorrow's sale cash: today's drawer is untouched; tomorrow's Daily Cash is reduced.",
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                      ),
                    ),
                  if (selectedMethod == 'Cash')
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        "Paid from today's sale cash: today's Daily Cash is reduced at once.",
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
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

                        Navigator.pop(ctx);
                        Navigator.pop(context); // Close details sheet

                        try {
                          await context.read<FirebaseService>().recordVendorPayment(
                            poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                            vendorId: po.vendorId,
                            amount: amount,
                            paymentMethod: selectedMethod,
                            notes: noteCtrl.text.trim().isNotEmpty ? noteCtrl.text.trim() : null,
                            receiptUrl: attachedReceiptUrl,
                            entryDate: entryDate,
                          );

                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Payment of ${AppDateUtils.formatCurrency(amount)} recorded!'),
                              backgroundColor: AppTheme.successGreen,
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Payment failed: $e'), backgroundColor: AppTheme.errorRed),
                          );
                        }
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
  }) {
    final amountCtrl = TextEditingController(
      text: currentAmount > 0 ? currentAmount.toStringAsFixed(0) : '',
    );
    final noteCtrl = TextEditingController(text: currentNotes);
    const methods = [
      'Cash',
      'Cash (Tomorrow)',
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Cheque',
    ];
    String selectedMethod = methods.contains(currentMethod) ? currentMethod : methods.first;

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
                        ? 'This payment is older than 30 minutes — the admin password was verified. The change will be marked CORRECTED on the record.'
                        : 'Payments can only be edited within 30 minutes ($remainingMins min left).',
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
                      final isSelected = selectedMethod == method;
                      return ChoiceChip(
                        label: Text(method),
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
                        Navigator.pop(ctx);
                        Navigator.pop(context); // Close details sheet
                        try {
                          await context.read<FirebaseService>().updateVendorPayment(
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
                              );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Payment updated to ${AppDateUtils.formatCurrency(amount)}!'),
                              backgroundColor: AppTheme.successGreen,
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Payment update failed: $e'), backgroundColor: AppTheme.errorRed),
                          );
                        }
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
                    'Total Billed so far: ${AppDateUtils.formatCurrency(po.totalCost)} | Current Balance: ${AppDateUtils.formatCurrency(po.balanceDue)}',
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

                        Navigator.pop(ctx); // Close dialog
                        Navigator.pop(context); // Close details sheet

                        try {
                          await context.read<FirebaseService>().addVendorOrderEntry(
                            poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                            amount: amount,
                            notes: noteCtrl.text.trim().isNotEmpty ? noteCtrl.text.trim() : null,
                            billUrl: attachedBillUrl,
                            entryDate: entryDate,
                          );

                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Bill of ${AppDateUtils.formatCurrency(amount)} added to ${po.vendorName}!'),
                              backgroundColor: AppTheme.successGreen,
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Adding bill failed: $e'), backgroundColor: AppTheme.errorRed),
                          );
                        }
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
                    '(Cash, Cash (Tomorrow), Bank Transfer, JazzCash, '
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
                        color: Colors.orangeAccent,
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
                                              color: Colors.orangeAccent,
                                            ),
                                            SizedBox(width: 4),
                                            Text(
                                              'Possible duplicate of an existing entry',
                                              style: TextStyle(
                                                color: Colors.orangeAccent,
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

  @override
  Widget build(BuildContext context) {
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
      // overflow on short screens and the keyboard never traps the
      // command row at the bottom. The bottom padding grows with the
      // keyboard (viewInsets) so focused content stays reachable.
      child: ListView(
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
                            Text(po.contactPerson, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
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
                      Column(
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
                        ],
                      ),
                      Row(
                        children: [
                          if (po.phone.isNotEmpty)
                            IconButton.filled(
                              style: IconButton.styleFrom(backgroundColor: const Color(0xFF25D366)),
                              icon: const Icon(CupertinoIcons.chat_bubble_2_fill, color: Colors.white, size: 20),
                              tooltip: 'Send PO via WhatsApp',
                              onPressed: () => WhatsAppHelper.sendVendorPO(po: po),
                            ),
                          const SizedBox(width: 4),
                          Builder(
                            builder: (btnContext) => IconButton.filled(
                              style: IconButton.styleFrom(backgroundColor: AppTheme.textPrimary),
                              icon: const Icon(CupertinoIcons.arrow_up_doc_fill, color: Colors.white, size: 20),
                              tooltip: 'Export Account PDF & Share (WhatsApp, Email…)',
                              onPressed: () async {
                                try {
                                final paymentRows = <Map<String, String>>[];
                                for (final p in po.payments) {
                                  try {
                                    final m = Map<String, dynamic>.from(p as Map);
                                    final double amt = (m['amount'] is num)
                                        ? (m['amount'] as num).toDouble()
                                        : (double.tryParse(m['amount']?.toString() ?? '') ?? 0.0);
                                    paymentRows.add({
                                      'date': m['timestamp']?.toString() ?? '',
                                      'method': m['payment_method']?.toString() ?? 'Cash',
                                      'notes': (m['notes']?.toString() ?? '').isEmpty ? '-' : m['notes'].toString(),
                                      'amount': amt.toStringAsFixed(2),
                                    });
                                  } catch (_) {}
                                }
                                final itemRows = po.items.map((i) {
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
                                for (final entry in po.orderEntries) {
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
                                  vendorName: po.vendorName,
                                  phone: po.phone,
                                  poNumber: po.id,
                                  poStatus: po.status,
                                  totalBilled: po.totalCost,
                                  totalPaid: po.paidAmount,
                                  balanceDue: po.balanceDue,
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _StatItem(label: 'Total Billed', value: '${AppDateUtils.formatCurrency(po.totalCost)}', color: GraphiteTheme.ink),
                      _StatItem(label: 'Total Paid', value: '${AppDateUtils.formatCurrency(po.paidAmount)}', color: AppTheme.successGreen),
                      _StatItem(label: 'Status', value: po.status, color: po.isReceived ? AppTheme.successGreen : Colors.orangeAccent),
                    ],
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
                      foregroundColor: po.isReceived ? Colors.orangeAccent : AppTheme.successGreen,
                      side: BorderSide(
                        color: po.isReceived ? Colors.orangeAccent.withValues(alpha: 0.5) : AppTheme.successGreen.withValues(alpha: 0.5),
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
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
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
                    if (isPastVendorGraceWindow(po.timestamp)) {
                      final allowed =
                          await AdminPasswordGate.requireAdminPassword(
                        context,
                        isOldRecord: true,
                        actionLabel: 'Edit purchase order #${po.id}.',
                      );
                      if (!allowed || !context.mounted) return;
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

          // Type a command for THIS PO: "pay 3000 cash", "bill 8520".
          // The vendor is fixed by the PO, so no name is needed.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: _VendorCommandRow(po: po),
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
                      _DetailRow(label: 'Order Status', value: po.status),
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
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: const TextStyle(color: GraphiteTheme.ink, fontSize: 13, fontWeight: FontWeight.w600)),
                              Text('$qty units @ ${AppDateUtils.formatCurrency(cost)}', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                            ],
                          ),
                          Text('${AppDateUtils.formatCurrency(total)}', style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                ],

                // Order Entries / Invoices breakdown
                if (po.orderEntries.isNotEmpty) ...[
                  const Text(
                    'Order Invoices / Billing History',
                    style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  ...po.orderEntries.asMap().entries.map((entryItem) {
                    final int idx = entryItem.key;
                    final entry = entryItem.value;
                    final double amount = (entry['amount'] is num) ? (entry['amount'] as num).toDouble() : (double.tryParse(entry['amount']?.toString() ?? '') ?? 0.0);
                    final String notes = entry['notes']?.toString() ?? 'Purchase order entry';
                    final String time = entry['timestamp']?.toString() ?? '';
                    final String? billUrl = entry['bill_url']?.toString();
                    final dynamic entryId = entry['id'] ?? idx;

                    // Minutes left in the 30-minute grace window,
                    // shown on young rows; old rows are gated by the
                    // admin password instead of being locked.
                    int remainingMins = 0;
                    if (time.isNotEmpty) {
                      try {
                        final parsed = DateTime.parse(time.replaceAll(' ', 'T'));
                        final diffMins = DateTime.now().difference(parsed).inMinutes;
                        remainingMins = (30 - diffMins).clamp(0, 30);
                      } catch (_) {}
                    }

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
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(notes, style: const TextStyle(color: GraphiteTheme.ink, fontSize: 12, fontWeight: FontWeight.w600)),
                                    ),
                                    if (billUrl != null && billUrl.isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      InkWell(
                                        onTap: () => _showImagePreviewDialog(context, billUrl, 'Bill / Invoice #$entryId'),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.cyan.withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: Colors.cyan.withValues(alpha: 0.4)),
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
                              ],
                            ),
                          ),
                          Row(
                            children: [
                              Text('${AppDateUtils.formatCurrency(amount)}', style: const TextStyle(color: AppTheme.primaryCyan, fontWeight: FontWeight.bold)),
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: () async {
                                  // Old entries need the admin password
                                  // first; young entries undo as before.
                                  final isOld =
                                      isPastVendorGraceWindow(time);
                                  if (isOld) {
                                    final allowed = await AdminPasswordGate
                                        .requireAdminPassword(
                                      context,
                                      isOldRecord: true,
                                      actionLabel:
                                          'Delete this order delivery of ${AppDateUtils.formatCurrency(amount)}.',
                                    );
                                    if (!allowed || !context.mounted) return;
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
                                      await fb.deleteVendorOrderEntry(
                                        poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                                        entryId: entryId,
                                        bypassTimeCheck: isOld,
                                      );
                                      if (context.mounted) {
                                        Navigator.pop(context); // close sheet
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('Order delivery removed!'), backgroundColor: AppTheme.errorRed),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text('Failed: $e'), backgroundColor: AppTheme.errorRed),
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
                                    isPastVendorGraceWindow(time)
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

                // Payment History breakdown
                if (po.payments.isNotEmpty) ...[
                  const Text(
                    'Payments Made to Vendor',
                    style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  ...po.payments.asMap().entries.map((payItem) {
                    final int idx = payItem.key;
                    final p = payItem.value;
                    final double amount = (p['amount'] is num) ? (p['amount'] as num).toDouble() : (double.tryParse(p['amount']?.toString() ?? '') ?? 0.0);
                    final String method = p['payment_method']?.toString() ?? 'Cash';
                    final String time = p['timestamp']?.toString() ?? '';
                    final String notes = p['notes']?.toString() ?? '';
                    final String? receiptUrl = p['receipt_url']?.toString();
                    final dynamic paymentId = p['id'] ?? idx;

                    // Minutes left in the 30-minute grace window,
                    // shown on young rows; old rows are gated by the
                    // admin password instead of being locked.
                    int remainingMins = 0;
                    if (time.isNotEmpty) {
                      try {
                        final parsed = DateTime.parse(time.replaceAll(' ', 'T'));
                        final diffMins = DateTime.now().difference(parsed).inMinutes;
                        remainingMins = (30 - diffMins).clamp(0, 30);
                      } catch (_) {}
                    }

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.successGreen.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                const Icon(CupertinoIcons.checkmark_circle_fill, color: AppTheme.successGreen, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text('Paid via $method', style: const TextStyle(color: GraphiteTheme.ink, fontSize: 12, fontWeight: FontWeight.w600)),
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
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Row(
                            children: [
                              Text('-${AppDateUtils.formatCurrency(amount)}', style: const TextStyle(color: AppTheme.successGreen, fontWeight: FontWeight.bold)),
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: () async {
                                  // Old payments need the admin password
                                  // first; young payments edit as before.
                                  final isOld =
                                      isPastVendorGraceWindow(time);
                                  if (isOld) {
                                    final allowed = await AdminPasswordGate
                                        .requireAdminPassword(
                                      context,
                                      isOldRecord: true,
                                      actionLabel:
                                          'Edit this payment of ${AppDateUtils.formatCurrency(amount)}.',
                                    );
                                    if (!allowed || !context.mounted) return;
                                  }
                                  _showEditVendorPaymentDialog(
                                    context,
                                    paymentId: paymentId,
                                    currentAmount: amount,
                                    currentMethod: method,
                                    currentNotes: notes,
                                    remainingMins: remainingMins,
                                    passwordGated: isOld,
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
                                    isPastVendorGraceWindow(time)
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
                                      isPastVendorGraceWindow(time);
                                  if (isOld) {
                                    final allowed = await AdminPasswordGate
                                        .requireAdminPassword(
                                      context,
                                      isOldRecord: true,
                                      actionLabel:
                                          'Delete this payment of ${AppDateUtils.formatCurrency(amount)} via $method.',
                                    );
                                    if (!allowed || !context.mounted) return;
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
                                      await fb.deleteVendorPayment(
                                        poId: po.key.isNotEmpty ? po.key : po.id.toString(),
                                        paymentId: paymentId,
                                        bypassTimeCheck: isOld,
                                      );
                                      if (context.mounted) {
                                        Navigator.pop(context); // close sheet
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('Payment installment removed! Balance restored.'), backgroundColor: AppTheme.errorRed),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text('Failed: $e'), backgroundColor: AppTheme.errorRed),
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
                                    isPastVendorGraceWindow(time)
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
                ],
              ],
            ),
          ),
        ],
      ),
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
        Text(label, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.bold)),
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
          Text(label, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(color: GraphiteTheme.ink, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Type a command…" row inside the PO details sheet. The vendor is fixed
/// by the PO, so commands need no name: "pay 3000 cash", "bill 8520",
/// "pay 3000 yesterday". Reuses the same rule parser, duplicate warning
/// and service writes as Quick Entry; nothing writes without Confirm.
/// The duplicate check reads only the PO already in memory — no reads.
class _VendorCommandRow extends StatefulWidget {
  final PurchaseOrderModel po;

  const _VendorCommandRow({required this.po});

  @override
  State<_VendorCommandRow> createState() => _VendorCommandRowState();
}

class _VendorCommandRowState extends State<_VendorCommandRow> {
  final _ctrl = TextEditingController();
  final _parser = CommandParser();
  ParsedCommand? _parsed;
  String _method = 'Cash';
  DateTime _date = _today();
  bool _ack = false;
  bool _executing = false;

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  static String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    final text = _ctrl.text;
    if (text.trim().isEmpty) {
      setState(() {
        _parsed = null;
        _ack = false;
      });
      return;
    }
    final parsed = _parser.parse(
      text,
      fixedVendor: NameEntry(
        widget.po.key.isNotEmpty ? widget.po.key : widget.po.id.toString(),
        widget.po.vendorName,
      ),
    );
    setState(() {
      _parsed = parsed;
      _ack = false;
      if (parsed.method != null) _method = parsed.method!;
      _date = parsed.entryDate ?? _today();
    });
  }

  bool get _isVendorAction {
    final a = _parsed?.action;
    return a == CommandAction.vendorPayment || a == CommandAction.vendorBill;
  }

  DuplicateHit? get _duplicate {
    final p = _parsed;
    if (p == null || !p.confident || p.amount == null || !_isVendorAction) {
      return null;
    }
    if (p.action == CommandAction.vendorPayment) {
      return findVendorPaymentDuplicate(
        payments: widget.po.payments,
        amount: p.amount!,
        date: _date,
        method: _method,
        poLabel: 'PO #${widget.po.id}',
      );
    }
    return findVendorBillDuplicate(
      entries: widget.po.orderEntries,
      amount: p.amount!,
      date: _date,
      poLabel: 'PO #${widget.po.id}',
    );
  }

  /// Preview rebuilt from the live method/date state, so the confirm
  /// line never shows a different method/date than the one that will
  /// be written after the user edits either control.
  String get _livePreview {
    final p = _parsed!;
    final amt = p.amount!.toStringAsFixed(
        p.amount!.truncateToDouble() == p.amount ? 0 : 2);
    final dateSuffix =
        _date == _today() ? '' : ' (dated ${_fmtDate(_date)})';
    if (p.action == CommandAction.vendorPayment) {
      return 'Pay Rs $amt to ${p.entityName} ($_method)$dateSuffix';
    }
    return 'Add Rs $amt bill to ${p.entityName}\u2019s account$dateSuffix';
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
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
    if (picked == null || !mounted) return;
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
      _ack = false;
    });
  }

  Future<void> _confirm() async {
    final p = _parsed;
    if (p == null || !p.confident || !_isVendorAction || _executing) return;
    if (_duplicate != null && !_ack) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Possible duplicate — tick "Add anyway" if this is a separate entry.')),
      );
      return;
    }
    setState(() => _executing = true);
    // Capture the messenger before popping the sheet: the sheet's own
    // context is unmounted by the pop, but the messenger state above
    // the route survives and can still show the confirmation.
    final messenger = ScaffoldMessenger.of(context);
    try {
      final svc = context.read<FirebaseService>();
      final poId =
          widget.po.key.isNotEmpty ? widget.po.key : widget.po.id.toString();
      // Today stays null (now-stamp, as the dialogs do); a past date
      // goes through and stamps at noon local inside the service.
      final entryDate = _date == _today() ? null : _date;
      final note = 'Quick command: ${_ctrl.text.trim()}';
      if (p.action == CommandAction.vendorPayment) {
        await svc.recordVendorPayment(
          poId: poId,
          vendorId: widget.po.vendorId,
          amount: p.amount!,
          paymentMethod: _method,
          notes: note,
          entryDate: entryDate,
        );
      } else {
        await svc.addVendorOrderEntry(
          poId: poId,
          amount: p.amount!,
          notes: note,
          entryDate: entryDate,
        );
      }
      if (!mounted) return;
      Navigator.pop(context); // close the sheet; the list refreshes live
      messenger.showSnackBar(
        SnackBar(
          content: Text(
              '${p.action == CommandAction.vendorPayment ? 'Payment' : 'Bill'} of ${AppDateUtils.formatCurrency(p.amount!)} recorded on PO #${widget.po.id}!'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _executing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed: $e'),
            backgroundColor: AppTheme.errorRed),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _parsed;
    final showPreview = p != null && _ctrl.text.trim().isNotEmpty;
    final dup = _duplicate;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctrl,
            onChanged: (_) => _onChanged(),
            style: const TextStyle(color: GraphiteTheme.ink, fontSize: 14),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _confirm(),
            decoration: InputDecoration(
              hintText: 'Type a command… e.g. pay 3000 cash · bill 8520',
              hintStyle:
                  const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
              prefixIcon: const Icon(CupertinoIcons.bolt_fill,
                  color: Color(0xFFD4AF37), size: 18),
              suffixIcon: _ctrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(CupertinoIcons.clear_circled,
                          color: Colors.white54, size: 18),
                      onPressed: () {
                        _ctrl.clear();
                        _onChanged();
                      },
                    )
                  : null,
              filled: true,
              fillColor: AppTheme.surfaceDark,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ),
          if (showPreview) ...[
            const SizedBox(height: 8),
            if (p!.confident && _isVendorAction)
              Text(
                '→ $_livePreview',
                style: const TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600),
              )
            else if (p.confident)
              const Text(
                'This box only adds payments and bills to this PO. Use Quick Entry (⚡) for khata, orders and expenses.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
              )
            else
              Text(
                p.preview,
                style: const TextStyle(
                    color: Color(0xFFFBBF24), fontSize: 12),
              ),
            if (p.confident && _isVendorAction) ...[
              if (p.action == CommandAction.vendorPayment) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Method: ',
                        style: TextStyle(
                            color: AppTheme.textSecondary, fontSize: 12)),
                    DropdownButton<String>(
                      value: _method,
                      dropdownColor: AppTheme.cardBackground,
                      style: const TextStyle(
                          color: GraphiteTheme.ink, fontSize: 12),
                      underline: const SizedBox.shrink(),
                      items: vendorPaymentMethods
                          .map((m) =>
                              DropdownMenuItem(value: m, child: Text(m)))
                          .toList(),
                      onChanged: (val) {
                        if (val == null) return;
                        setState(() {
                          _method = val;
                          _ack = false;
                        });
                      },
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 4),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.calendar,
                        size: 14, color: AppTheme.primaryBlue),
                    const SizedBox(width: 6),
                    Text(
                      'Date: ${_fmtDate(_date)}',
                      style: const TextStyle(
                          color: GraphiteTheme.ink, fontSize: 12),
                    ),
                    const SizedBox(width: 6),
                    const Text('Change',
                        style: TextStyle(
                            color: AppTheme.primaryBlue,
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],
            if (dup != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFBBF24).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: const Color(0xFFFBBF24).withValues(alpha: 0.5)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 16, color: Color(0xFFFBBF24)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Possible duplicate: ${dup.describe()}',
                        style: const TextStyle(
                            color: GraphiteTheme.ink, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: () => setState(() => _ack = !_ack),
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  children: [
                    Checkbox(
                      value: _ack,
                      activeColor: AppTheme.primaryTeal,
                      visualDensity: VisualDensity.compact,
                      onChanged: (v) =>
                          setState(() => _ack = v ?? false),
                    ),
                    const Expanded(
                      child: Text('Add anyway — this is a separate entry',
                          style: TextStyle(
                              color: AppTheme.textSecondary, fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ],
            if (p.confident && _isVendorAction) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 42,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal.withValues(
                        alpha: dup != null && !_ack ? 0.45 : 1.0),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _confirm,
                  child: _executing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.black, strokeWidth: 2))
                      : Text(
                          dup != null && _ack
                              ? 'Add anyway'
                              : 'Confirm & Save',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/closing_anomalies.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

class ManualClosingDialog extends StatefulWidget {
  final String? closingId;
  final DateTime? initialDate;
  final double? initialTotal;
  final double? initialCash;
  final double? initialOnline;
  final String? initialNotes;

  /// Pre-loaded anomaly inputs (tests, or a caller that already holds
  /// the lists). When provided, warnings compute from these lists for
  /// whatever date is picked. When absent, the dialog loads the lists
  /// from FirebaseService itself. Either way the warnings are
  /// read-only: they never block saving and never change a figure.
  final ClosingAnomalyInputs? anomalyInputs;

  const ManualClosingDialog({
    super.key,
    this.closingId,
    this.initialDate,
    this.initialTotal,
    this.initialCash,
    this.initialOnline,
    this.initialNotes,
    this.anomalyInputs,
  });

  static Future<void> show(
    BuildContext context, {
    String? closingId,
    DateTime? initialDate,
    double? initialTotal,
    double? initialCash,
    double? initialOnline,
    String? initialNotes,
    ClosingAnomalyInputs? anomalyInputs,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ManualClosingDialog(
        closingId: closingId,
        initialDate: initialDate,
        initialTotal: initialTotal,
        initialCash: initialCash,
        initialOnline: initialOnline,
        initialNotes: initialNotes,
        anomalyInputs: anomalyInputs,
      ),
    );
  }

  @override
  State<ManualClosingDialog> createState() => _ManualClosingDialogState();
}

class _ManualClosingDialogState extends State<ManualClosingDialog> {
  final _formKey = GlobalKey<FormState>();
  late DateTime _selectedDate;
  late final TextEditingController _totalController;
  late final TextEditingController _cashController;
  late final TextEditingController _onlineController;
  late final TextEditingController _notesController;
  bool _isLoading = false;

  /// v2.7.154: the closing id for a NEW closing, minted once on the
  /// first save tap and reused by every later tap in this dialog. An
  /// edit reuses widget.closingId. Without this, each save attempt
  /// minted a fresh time-based id, so a retry after a stalled write
  /// would record the closing twice under two ids.
  String? _closingIdForSave;

  /// Warnings for the picked date, loaded from the live streams when
  /// the caller passed no [ClosingAnomalyInputs]. Empty until the
  /// load lands (or fails — warnings are advisory and fail open).
  List<ClosingAnomaly> _loadedAnomalies = const [];

  /// The live lists the preview reads, loaded alongside the warnings
  /// (same Future.wait). Null until the load lands — the preview
  /// simply stays hidden, and saving never waits on it.
  List<Sale>? _previewSales;
  List<ExpenseModel>? _previewExpenses;
  List<PurchaseOrderModel>? _previewOrders;
  List<KhataCashEntry>? _previewKhata;
  // v2.7.97: the pool transfers and drawer corrections behind the
  // deposit cap, so the preview's Total Sale matches the dashboard's.
  List<CashMovement>? _previewMovements;
  List<DailyCashAdjustment>? _previewAdjustments;

  /// Phase 2 late-closing prompt: yesterday (PKT) when the dialog was
  /// opened between 00:00 and 03:00 PKT and yesterday has no usable
  /// closing record yet. Non-null only while the prompt is live; the
  /// date is pre-selected to yesterday, with today one tap away.
  DateTime? _lateClosingDay;
  bool _latePromptDismissed = false;
  bool _dateManuallyPicked = false;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.initialDate ?? DateTime.now();
    _totalController = TextEditingController(
      text: widget.initialTotal != null && widget.initialTotal! > 0
          ? widget.initialTotal!.toStringAsFixed(0)
          : '',
    );
    _cashController = TextEditingController(
      text: widget.initialCash != null && widget.initialCash! > 0
          ? widget.initialCash!.toStringAsFixed(0)
          : '',
    );
    _onlineController = TextEditingController(
      text: widget.initialOnline != null && widget.initialOnline! > 0
          ? widget.initialOnline!.toStringAsFixed(0)
          : '',
    );
    _notesController = TextEditingController(text: widget.initialNotes ?? '');
    if (widget.anomalyInputs == null) _loadAnomalies();
    // Fresh "+ Add" only: an edit (closingId) or a caller-chosen date
    // (initialDate) already knows its day — the prompt must never
    // steer those. Fail-open: no Firebase, no prompt, dialog as was.
    if (widget.closingId == null && widget.initialDate == null) {
      _loadLateClosingPrompt();
    }
  }

  /// Late-closing prompt (Phase 2): between 00:00 and 03:00 PKT,
  /// yesterday's closing is usually the one being saved after
  /// midnight. Reads the existing closing records to decide; when
  /// yesterday already has one, there is no prompt and nothing is
  /// pre-selected. Never blocks saving and never waits on the load.
  Future<void> _loadLateClosingPrompt() async {
    try {
      final service = context.read<FirebaseService>();
      final closings = await service
          .getDailyClosingsStream()
          .first
          .timeout(const Duration(seconds: 5));
      if (!mounted || _dateManuallyPicked) return;
      final yesterday = lateClosingPromptDay(
        nowUtc: DateTime.now().toUtc(),
        closings: closings,
      );
      if (yesterday == null) return;
      setState(() {
        _lateClosingDay = yesterday;
        _selectedDate = yesterday;
      });
      if (widget.anomalyInputs == null) _loadAnomalies();
    } catch (_) {
      // Fail open: the dialog keeps today's date and no prompt.
    }
  }

  /// One-shot load of the lists the warnings read, for the currently
  /// picked date. Fail-open: any error or a 5-second timeout leaves
  /// the warnings empty and the dialog exactly as it was — saving
  /// never waits on this.
  Future<void> _loadAnomalies() async {
    final forDate = _selectedDate;
    try {
      final service = context.read<FirebaseService>();
      final results = await Future.wait([
        service.getSalesStream().first,
        service.getProductsStream().first,
        service.getAllKhataEntriesStream().first,
        service.getCustomersStream().first,
        service.getExpensesStream().first,
        service.getPurchaseOrdersStream().first,
        service.getCashMovementsStream().first,
        service.getDailyCashAdjustmentsStream().first,
      ]).timeout(const Duration(seconds: 5));
      if (!mounted || _selectedDate != forDate) return;
      final sales = results[0] as List<Sale>;
      final products = results[1] as List<Product>;
      final khata = results[2] as List<KhataCashEntry>;
      final customers = results[3] as List<CustomerModel>;
      final expenses = results[4] as List<ExpenseModel>;
      final orders = results[5] as List<PurchaseOrderModel>;
      final movements = results[6] as List<CashMovement>;
      final adjustments = results[7] as List<DailyCashAdjustment>;
      final knownIds = <String>{};
      for (final c in customers) {
        knownIds.add(c.id.toString());
        knownIds.add(c.dbKey);
      }
      setState(() {
        _loadedAnomalies = closingAnomalies(
          day: forDate,
          sales: sales,
          costPrices: {for (final p in products) p.id: p.costPrice},
          khataEntries: khata,
          knownCustomerIds: knownIds,
        );
        _previewSales = sales;
        _previewExpenses = expenses;
        _previewOrders = orders;
        _previewKhata = khata;
        _previewMovements = movements;
        _previewAdjustments = adjustments;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadedAnomalies = const []);
    }
  }

  @override
  void dispose() {
    _totalController.dispose();
    _cashController.dispose();
    _onlineController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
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
      setState(() {
        _selectedDate = picked;
        _dateManuallyPicked = true;
        _latePromptDismissed = true;
      });
      if (widget.anomalyInputs == null) _loadAnomalies();
    }
  }

  String _formatDay(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  /// The late-closing banner: "Save closing for yesterday?" with
  /// yesterday pre-selected and today one tap away. Choosing a date
  /// here only changes the dialog's picked date — saving still
  /// writes one record for the picked date, and the prompt only ever
  /// pre-selects a yesterday with no closing record.
  Widget _lateClosingBanner() {
    final yesterday = _lateClosingDay;
    if (yesterday == null || _latePromptDismissed) {
      return const SizedBox.shrink();
    }
    final today = pktBusinessDay(DateTime.now().toUtc());
    final isYesterday = _selectedDate.year == yesterday.year &&
        _selectedDate.month == yesterday.month &&
        _selectedDate.day == yesterday.day;
    final isToday = _selectedDate.year == today.year &&
        _selectedDate.month == today.month &&
        _selectedDate.day == today.day;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.primaryBlue.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.radiusM),
        border: Border.all(
          color: AppTheme.primaryBlue.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Save closing for yesterday (${_formatDay(yesterday)})?',
            style: const TextStyle(
              color: AppTheme.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'It is after midnight and yesterday has no closing yet. Yesterday is selected — tap Today to close today instead.',
            style: TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 10),
          // Wrap, not Expanded halves (v2.7.203): "Yesterday ·
          // 2026-09-30" clipped inside its half-width chip, hiding
          // the very date being chosen. Intrinsic width + wrap
          // keeps both dates fully visible.
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text('Yesterday · ${_formatDay(yesterday)}'),
                selected: isYesterday,
                selectedColor:
                    AppTheme.primaryBlue.withValues(alpha: 0.3),
                onSelected: (_) {
                  setState(() => _selectedDate = yesterday);
                  if (widget.anomalyInputs == null) _loadAnomalies();
                },
              ),
              ChoiceChip(
                label: Text('Today · ${_formatDay(today)}'),
                selected: isToday,
                selectedColor:
                    AppTheme.primaryBlue.withValues(alpha: 0.3),
                onSelected: (_) {
                  setState(() => _selectedDate = today);
                  if (widget.anomalyInputs == null) _loadAnomalies();
                },
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => setState(() {
                _latePromptDismissed = true;
                _selectedDate = today;
              }),
              child: const Text('Not now — use today'),
            ),
          ),
        ],
      ),
    );
  }

  /// Live preview of what the typed takes mean for the picked day:
  /// the unbilled sales the count recovers and the day's Total Sale,
  /// from the same single-source-of-truth model the dashboard reads.
  /// Null until the preview lists have loaded or until a take is
  /// typed — the preview never blocks saving. The synthetic closing
  /// carries exactly the typed takes; openings do not affect the
  /// extras or the total, so they stay zero here.
  DayAccounting? _previewAccounting() {
    final sales = _previewSales;
    final expenses = _previewExpenses;
    final orders = _previewOrders;
    final khata = _previewKhata;
    if (sales == null ||
        expenses == null ||
        orders == null ||
        khata == null) {
      return null;
    }
    final cash = double.tryParse(_cashController.text.trim()) ?? 0.0;
    final online = double.tryParse(_onlineController.text.trim()) ?? 0.0;
    if (cash + online <= 0) return null;
    final closing = DailyClosingModel(
      id: '',
      date: _selectedDate.toIso8601String().substring(0, 10),
      total: cash + online,
      cashAmount: cash,
      onlineAmount: online,
      timestamp: DateTime.now().toIso8601String(),
    );
    return computeDayAccounting(
      day: _selectedDate,
      sales: sales,
      expenses: expenses,
      orders: orders,
      khata: khata,
      closing: closing,
      movements: _previewMovements ?? const [],
      adjustments: _previewAdjustments ?? const [],
    );
  }

  Widget _previewRow(String label, double value, {bool bold = false}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: AppTheme.textPrimary,
              fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
        ),
        Text(
          AppDateUtils.formatCurrency(value),
          style: TextStyle(
            color: AppTheme.textPrimary,
            fontSize: 13,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final total = double.tryParse(_totalController.text.trim()) ?? 0.0;
    if (total <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid total sale amount greater than 0'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    final cash = double.tryParse(_cashController.text.trim()) ?? 0.0;
    final online = double.tryParse(_onlineController.text.trim()) ?? 0.0;
    final notes = _notesController.text.trim();

    // Split validation: neither part can be negative, and the parts
    // cannot add up to more than the day's total — the split is a
    // breakdown of the total, not extra money.
    if (cash < 0 || online < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cash and online amounts cannot be negative.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }
    if (cash + online > total) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Cash (${AppDateUtils.formatCurrency(cash)}) + online (${AppDateUtils.formatCurrency(online)}) is more than the total (${AppDateUtils.formatCurrency(total)}).',
          ),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    // One attempt closure so the snackbar Retry re-runs the same
    // save with the same closing id — a retry can never record the
    // closing twice.
    Future<void> attempt() async {
      final firebaseService = context.read<FirebaseService>();
      _closingIdForSave ??= widget.closingId ??
          DateTime.now().millisecondsSinceEpoch.toString();
      await firebaseService.saveDailyClosing(
        id: _closingIdForSave,
        date: _selectedDate,
        total: total,
        cashAmount: cash,
        onlineAmount: online,
        notes: notes.isNotEmpty ? notes : null,
      );
    }

    try {
      await attempt();
      // Phase 4: saveDailyClosing announces the save to the backup
      // scheduler itself, which fires one silent Drive backup
      // (one-hour debounce, fire-and-forget). Nothing is awaited
      // here: the save must never wait on a backup.

      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.closingId != null
                ? '✅ Daily closing of ${AppDateUtils.formatCurrency(total)} updated successfully!'
                : '✅ Daily closing of ${AppDateUtils.formatCurrency(total)} added successfully!',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on ClosingWritePendingException catch (e) {
      // Pending, not failure (v2.7.183): the closing is durably
      // queued and sends itself when back online. Amber, never red.
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.warningOrange,
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            label: 'Retry',
            textColor: Colors.white,
            onPressed: () {
              unawaited(attempt());
            },
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save closing sale: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  Future<void> _deleteClosing() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Daily Closing?'),
        content: const Text(
          'Are you sure you want to permanently delete this daily closing record? This action cannot be undone.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isLoading = true);
    try {
      final firebaseService = context.read<FirebaseService>();
      await firebaseService.deleteDailyClosing(widget.closingId!);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🗑️ Daily closing entry deleted successfully.'),
          backgroundColor: AppTheme.warningOrange,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete closing: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final formattedDate =
        '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

    // Read-only warnings for the picked date, recomputed whenever the
    // date changes. They never block saving and never change a
    // figure — they only ask the shopkeeper to look before saving.
    final inputs = widget.anomalyInputs;
    final anomalies = inputs != null
        ? closingAnomalies(
            day: _selectedDate,
            sales: inputs.sales,
            costPrices: inputs.costPrices,
            khataEntries: inputs.khataEntries,
            knownCustomerIds: inputs.knownCustomerIds,
          )
        : _loadedAnomalies;

    return Container(
      padding: EdgeInsets.only(
        left: AppTheme.spacingM,
        right: AppTheme.spacingM,
        top: AppTheme.spacingM,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppTheme.spacingM,
      ),
      decoration: const BoxDecoration(
        color: AppTheme.surfaceDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.radiusL)),
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: AppTheme.spacingM),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlue.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          CupertinoIcons.calendar_badge_plus,
                          color: AppTheme.primaryBlue,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Add Daily Closing Sale',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Record the day\'s consolidated register sales directly into the ledger.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              if (_lateClosingDay != null && !_latePromptDismissed) ...[
                const SizedBox(height: AppTheme.spacingM),
                _lateClosingBanner(),
              ],
              const SizedBox(height: AppTheme.spacingM),

              // Date Picker Field
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(AppTheme.radiusM),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.cardBackground,
                    borderRadius: BorderRadius.circular(AppTheme.radiusM),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(CupertinoIcons.calendar, size: 18, color: AppTheme.primaryBlue),
                          const SizedBox(width: 10),
                          Text(
                            'Closing Date: $formattedDate',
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
              const SizedBox(height: AppTheme.spacingM),

              // Total Amount
              TextFormField(
                controller: _totalController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                autofocus: true,
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
                decoration: InputDecoration(
                  labelText: 'Net Daily Closing Total (Rs.) *',
                  hintText: 'e.g. 85000',
                  prefixIcon: const Icon(CupertinoIcons.money_dollar_circle, color: AppTheme.successGreen),
                  filled: true,
                  fillColor: GraphiteTheme.inputFill,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusM),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Please enter total closing amount';
                  }
                  final parsed = double.tryParse(value.trim());
                  if (parsed == null || parsed <= 0) {
                    return 'Enter a valid amount';
                  }
                  return null;
                },
              ),
              const SizedBox(height: AppTheme.spacingM),

              // Breakdown: Cash & Online
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _cashController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                      onChanged: (_) => setState(() {}),
                      validator: (value) {
                        if (value != null && value.trim().isNotEmpty) {
                          final parsed = double.tryParse(value.trim());
                          if (parsed == null || parsed < 0) {
                            return 'Cannot be negative';
                          }
                        }
                        return null;
                      },
                      decoration: InputDecoration(
                        labelText: 'Cash in Drawer (Today)',
                        hintText: 'Optional',
                        prefixIcon: const Icon(CupertinoIcons.money_dollar, color: AppTheme.warningOrange, size: 18),
                        filled: true,
                        fillColor: GraphiteTheme.inputFill,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppTheme.radiusM),
                          borderSide: const BorderSide(color: Colors.white12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppTheme.spacingS),
                  Expanded(
                    child: TextFormField(
                      controller: _onlineController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                      onChanged: (_) => setState(() {}),
                      validator: (value) {
                        if (value != null && value.trim().isNotEmpty) {
                          final parsed = double.tryParse(value.trim());
                          if (parsed == null || parsed < 0) {
                            return 'Cannot be negative';
                          }
                        }
                        return null;
                      },
                      decoration: InputDecoration(
                        labelText: 'Online Received (Today)',
                        hintText: 'Optional',
                        prefixIcon: const Icon(CupertinoIcons.creditcard, color: AppTheme.primaryBlue, size: 18),
                        filled: true,
                        fillColor: GraphiteTheme.inputFill,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppTheme.radiusM),
                          borderSide: const BorderSide(color: Colors.white12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Cash: cash remaining in today\'s till after today\'s cash payouts (excluding previous days\' opening cash).',
                style: TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'Online: total Bank / JazzCash / EasyPaisa / Card money received today.',
                style: TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 11,
                ),
              ),
              // Live preview: what the typed takes mean for the day.
              if (_previewAccounting() case final preview?) ...[
                const SizedBox(height: AppTheme.spacingM),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.cardBackground,
                    borderRadius:
                        BorderRadius.circular(AppTheme.radiusM),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'PREVIEW',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _previewRow(
                        'Unbilled Cash Sale',
                        preview.extraCashSales,
                      ),
                      const SizedBox(height: 4),
                      _previewRow(
                        'Unbilled Online Sale',
                        preview.extraOnlineSales,
                      ),
                      const SizedBox(height: 8),
                      _previewRow(
                        'Total Day Sale',
                        preview.totalSale,
                        bold: true,
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppTheme.spacingM),

              // Notes
              TextFormField(
                controller: _notesController,
                maxLines: 2,
                style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'Remarks / Notes',
                  hintText: 'e.g. End of day register reconciliation',
                  prefixIcon: const Icon(CupertinoIcons.pencil_ellipsis_rectangle, color: AppTheme.textSecondary, size: 18),
                  filled: true,
                  fillColor: GraphiteTheme.inputFill,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusM),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                ),
              ),
              const SizedBox(height: AppTheme.spacingL),

              // Warnings for the picked date — read-only, never blocking.
              if (anomalies.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.warningOrange.withValues(alpha: 0.12),
                    borderRadius:
                        BorderRadius.circular(AppTheme.radiusM),
                    border: Border.all(
                      color:
                          AppTheme.warningOrange.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            CupertinoIcons.exclamationmark_triangle_fill,
                            color: AppTheme.warningOrange,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              anomalies.length == 1
                                  ? 'Check before saving — 1 thing looks unusual'
                                  : 'Check before saving — ${anomalies.length} things look unusual',
                              style: const TextStyle(
                                color: AppTheme.textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final anomaly in anomalies) ...[
                        Text(
                          anomaly.title,
                          style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          anomaly.detail,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      const Text(
                        'Warnings only — nothing is blocked and no figure is changed.',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 11,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppTheme.spacingL),
              ],

              // Save Button
              ElevatedButton.icon(
                onPressed: _isLoading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.successGreen,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusM),
                  ),
                ),
                icon: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                      )
                    : const Icon(CupertinoIcons.check_mark_circled_solid, size: 20),
                label: Text(
                  _isLoading
                      ? 'Saving Closing...'
                      : (widget.closingId != null ? 'Update Daily Closing Sale' : 'Save Daily Closing Sale'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),

              if (widget.closingId != null) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _isLoading ? null : _deleteClosing,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.errorRed,
                    side: const BorderSide(color: AppTheme.errorRed),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusM),
                    ),
                  ),
                  icon: const Icon(CupertinoIcons.trash, size: 16, color: AppTheme.errorRed),
                  label: const Text(
                    'Delete This Daily Closing',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.errorRed),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

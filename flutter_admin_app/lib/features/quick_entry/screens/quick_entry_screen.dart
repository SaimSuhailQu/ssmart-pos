import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/commands/command_parser.dart';
import '../../../core/commands/ai_interpreter.dart';
import '../../../core/commands/duplicate_check.dart';
import '../../../models/daily_cash.dart';
import '../../../core/theme/graphite_theme.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/success_overlay.dart';
import '../../../core/widgets/haptics.dart';
import '../../../models/vendor.dart';
import '../../../services/firebase_service.dart';
import '../../../widgets/cash_source_selector.dart';
import 'quick_entry_settings_screen.dart';

/// Quick Entry — type a shop-floor command, see the live interpretation,
/// confirm to execute. Opened from the dashboard or via widget deep link
/// (ssmartpos://quick-entry?action=loan).
///
/// SAFETY: nothing is written until the user taps Confirm on the preview.
/// The parser only describes intent; execution uses the same Firebase write
/// paths as the manual screens.
class QuickEntryScreen extends StatefulWidget {
  /// Pre-selected action from a widget button ('loan'|'wasool'|'order'|'expense').
  final String? initialAction;

  const QuickEntryScreen({super.key, this.initialAction});

  static CommandAction? actionFromString(String? s) {
    switch (s) {
      case 'loan':
        return CommandAction.khataLoan;
      case 'wasool':
        return CommandAction.khataWasool;
      case 'order':
        return CommandAction.vendorOrder;
      case 'pay':
      case 'payment':
        return CommandAction.vendorPayment;
      case 'bill':
        return CommandAction.vendorBill;
      case 'expense':
        return CommandAction.expense;
      default:
        return null;
    }
  }

  @override
  State<QuickEntryScreen> createState() => _QuickEntryScreenState();
}

class _QuickEntryScreenState extends State<QuickEntryScreen> {
  final _ctrl = TextEditingController();
  final _parser = CommandParser();
  final _focus = FocusNode();
  Timer? _debounce;

  ParsedCommand? _parsed;
  List<NameEntry> _customers = [];
  List<NameEntry> _vendors = [];
  /// Payment method for khata loan/wasool commands (default Cash, as
  /// before). Non-cash methods flow through khataEntryMovesCash in
  /// Daily Cash, so a bank/wallet Wasool adds no drawer cash.
  String _paymentMethod = 'Cash';

  /// Vendor payment method (one of the six Pay-dialog values) and book
  /// date for vendorPayment/vendorBill commands. Both come from the
  /// parsed command and stay editable on the confirm screen.
  String _vendorMethod = 'Cash';
  DateTime _entryDate = _today();

  /// v2.7.96: the cash source shared by the preview's money-out
  /// actions (khata loan, vendor payment, expense) — today's cash or
  /// yesterday's (saved) cash. Wasool never asks. Reset after save.
  CashSource _cashSource = CashSource.today;

  /// Expense payment method for quick-entry expenses (default Cash, as
  /// the expenses dialog). The preview used to save expenses with no
  /// method at all.
  String _expenseMethod = 'Cash';

  /// Duplicate warning for the current parse, if the typed entry looks
  /// like one already recorded. Null = no warning (or check pending /
  /// failed, which fails open — never blocks on a read error).
  DuplicateHit? _duplicateWarning;
  bool _duplicateAck = false;
  int _dupGen = 0;

  /// Phase 5 rolling 2-minute fingerprints of entries THIS screen
  /// successfully wrote (khata + expense only — never checkout: see
  /// duplicate_check.dart for the layering). A repeat of the same
  /// fingerprint prompts "Add anyway?" instead of writing twice.
  final _fingerprints = RecentEntryFingerprints();

  /// POs of the currently parsed vendor, cached per vendor id so the
  /// duplicate check and the write target share one one-shot read.
  List<PurchaseOrderModel> _vendorPOs = [];
  String? _vendorPOsKey;

  bool _loadingNames = true;
  bool _executing = false;
  bool _aiThinking = false;
  bool _aiUsed = false;
  String? _aiError;
  String? _chosenCandidate; // disambiguation override

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  static String _fmtAmount(double v) =>
      v.toStringAsFixed(v.truncateToDouble() == v ? 0 : 2);

  static String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTextChanged);
    _loadNames();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  Future<void> _loadNames() async {
    try {
      final svc = context.read<FirebaseService>();
      final customers = await svc.getCustomersStream().first;
      final vendors = await svc.getVendorsStream().first;
      if (!mounted) return;
      setState(() {
        _customers = customers
            .map((c) => NameEntry(c.key.isNotEmpty ? c.key : c.id, c.name))
            .toList();
        _vendors = vendors
            .map((v) => NameEntry(v.key.isNotEmpty ? v.key : v.id.toString(), v.name))
            .toList();
        _loadingNames = false;
      });
      _reparse();
    } catch (_) {
      if (mounted) setState(() => _loadingNames = false);
    }
  }

  void _onTextChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _reparse);
  }

  void _reparse() {
    final hint = QuickEntryScreen.actionFromString(widget.initialAction);
    var parsed = _parser.parse(
      _ctrl.text,
      customers: _customers,
      vendors: _vendors,
      actionHint: hint,
    );
    // candidate override from disambiguation tap
    if (_chosenCandidate != null && parsed.candidates.contains(_chosenCandidate)) {
      final pool = parsed.action == CommandAction.vendorOrder ||
              parsed.action == CommandAction.vendorPayment ||
              parsed.action == CommandAction.vendorBill
          ? _vendors
          : _customers;
      final alt = pool.firstWhere((e) => e.name == _chosenCandidate,
          orElse: () => NameEntry('', ''));
      if (alt.id.isNotEmpty) {
        parsed = ParsedCommand(
          action: parsed.action,
          entityName: alt.name,
          entityId: alt.id,
          amount: parsed.amount,
          preview: parsed.preview.replaceFirst(
              parsed.entityName ?? '', alt.name),
          confident: true,
          method: parsed.method,
          entryDate: parsed.entryDate,
        );
      }
    } else if (_chosenCandidate != null) {
      _chosenCandidate = null; // text changed, reset
    }
    if (mounted) {
      setState(() {
        _parsed = parsed;
        // any new keystroke invalidates a previous AI result
        if (_aiUsed) {
          _aiUsed = false;
          _aiError = null;
        }
        // a new command resets the duplicate warning + acknowledgement
        _duplicateWarning = null;
        _duplicateAck = false;
        // v2.7.96: the parser's saved-cash method becomes the Cash
        // method + the Yesterday's source on the selector.
        if (parsed.method != null) {
          if (isPreviousDayCashMethod(parsed.method)) {
            _vendorMethod = 'Cash';
            _cashSource = CashSource.saved;
          } else {
            _vendorMethod = parsed.method!;
          }
        }
        _entryDate = parsed.entryDate ?? _today();
      });
      if (parsed.confident) _scheduleDuplicateCheck();
    }
  }

  void _scheduleDuplicateCheck() {
    final gen = ++_dupGen;
    Future.delayed(const Duration(milliseconds: 400), () {
      if (gen == _dupGen && mounted) _checkDuplicate(gen);
    });
  }

  /// Warns when the typed entry looks like one already recorded. Reads
  /// are one-shot (.first) and cached per vendor; any failure fails open
  /// (no warning) so a read error can never block a genuine entry.
  Future<void> _checkDuplicate(int gen) async {
    final p = _parsed;
    if (p == null || !p.confident || p.amount == null) return;
    DuplicateHit? hit;
    try {
      final svc = context.read<FirebaseService>();
      switch (p.action) {
        case CommandAction.vendorPayment:
        case CommandAction.vendorBill:
          final pos = await _vendorPOsFor(p.entityId!, p.entityName!);
          if (gen != _dupGen || !mounted) return;
          for (final po in pos) {
            hit = p.action == CommandAction.vendorPayment
                ? findVendorPaymentDuplicate(
                    payments: po.payments,
                    amount: p.amount!,
                    date: _entryDate,
                    method: _vendorMethod,
                    poLabel: 'PO #${po.id}',
                  )
                : findVendorBillDuplicate(
                    entries: po.orderEntries,
                    amount: p.amount!,
                    date: _entryDate,
                    poLabel: 'PO #${po.id}',
                  );
            if (hit != null) break;
          }
          break;
        case CommandAction.khataLoan:
        case CommandAction.khataWasool:
          final entries = await svc.getCustomerKhataStream(p.entityId!).first;
          if (gen != _dupGen || !mounted) return;
          hit = findKhataDuplicate(
            entries: entries,
            amount: p.amount!,
            // Khata writes always stamp now — the check compares today,
            // not a date word the write cannot honour.
            date: _today(),
            type: p.action == CommandAction.khataLoan ? 'LOAN' : 'PAYMENT',
          );
          break;
        case CommandAction.expense:
          final expenses = await svc.getExpensesStream().first;
          if (gen != _dupGen || !mounted) return;
          hit = findExpenseDuplicate(
            expenses: expenses
                .map((e) => <String, dynamic>{
                      'amount': e.amount,
                      'description': e.description,
                      'timestamp': e.timestamp,
                    })
                .toList(),
            amount: p.amount!,
            // Expenses always stamp now, same as khata above.
            date: _today(),
            label: p.entityName ?? '',
          );
          break;
        case CommandAction.vendorOrder:
        case CommandAction.unknown:
          break;
      }
    } catch (_) {
      hit = null; // fail open
    }
    if (gen == _dupGen && mounted) {
      setState(() => _duplicateWarning = hit);
    }
  }

  /// One-shot read of this vendor's POs, cached per vendor id.
  Future<List<PurchaseOrderModel>> _vendorPOsFor(
      String entityId, String entityName) async {
    if (_vendorPOsKey == entityId) return _vendorPOs;
    final svc = context.read<FirebaseService>();
    final all = await svc.getPurchaseOrdersStream().first;
    final name = entityName.trim().toLowerCase();
    final pos = all
        .where((po) =>
            po.vendorId.toString() == entityId ||
            po.vendorName.trim().toLowerCase() == name)
        .toList();
    _vendorPOs = pos;
    _vendorPOsKey = entityId;
    return pos;
  }

  /// The PO a typed vendor payment/bill attaches to: the most recent PO
  /// with a balance due, else the most recent PO. Null when the vendor
  /// has no PO at all — the caller must refuse to write then.
  PurchaseOrderModel? _selectTargetPo(List<PurchaseOrderModel> pos) {
    if (pos.isEmpty) return null;
    DateTime stampOf(PurchaseOrderModel po) {
      try {
        return DateTime.parse(po.timestamp.replaceAll(' ', 'T'));
      } catch (_) {
        return DateTime.fromMillisecondsSinceEpoch(0);
      }
    }

    final sorted = List<PurchaseOrderModel>.from(pos)
      ..sort((a, b) {
        final c = stampOf(b).compareTo(stampOf(a));
        return c != 0 ? c : b.id.compareTo(a.id);
      });
    for (final po in sorted) {
      if (po.balanceDue > 0) return po;
    }
    return sorted.first;
  }

  /// Book date for the service call: today stays null (now-stamp, as the
  /// dialogs do); a picked past date goes through (noon-local stamp in
  /// the service).
  DateTime? get _bookDate {
    final today = _today();
    return _entryDate == today ? null : _entryDate;
  }

  /// AI fallback: only when rules aren't confident. Manual tap to avoid
  /// spamming the API on every keystroke.
  Future<void> _tryAi() async {
    if (_aiThinking) return;
    setState(() { _aiThinking = true; _aiError = null; });
    try {
      final hint = QuickEntryScreen.actionFromString(widget.initialAction);
      final ai = await AiCommandInterpreter.interpret(
        _ctrl.text,
        customers: _customers,
        vendors: _vendors,
      );
      if (!mounted) return;
      if (ai == null) {
        setState(() => _aiError = 'AI could not understand that. Try rephrasing.');
        return;
      }
      // Run the AI's raw name through the SAME fuzzy matcher + safety rules.
      // The synthesised string carries the AI's action keyword, method and
      // date so the rule parser resolves them exactly as typed text.
      final keyword = switch (ai.action) {
        CommandAction.khataLoan => 'loan',
        CommandAction.khataWasool => 'wasool',
        CommandAction.vendorOrder => 'order',
        CommandAction.vendorPayment => 'pay',
        CommandAction.vendorBill => 'bill',
        CommandAction.expense => 'kharcha',
        CommandAction.unknown => '',
      };
      var synth = '${ai.rawName} $keyword';
      if (ai.method != null && ai.method!.isNotEmpty) {
        synth += ' ${ai.method!.toLowerCase().replaceAll(RegExp(r'[()]'), '')}';
      }
      if (ai.entryDate != null) {
        final d = ai.entryDate!;
        synth +=
            ' ${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
      }
      synth += ' ${ai.amount}';
      var parsed = _parser.parse(
        synth,
        customers: _customers,
        vendors: _vendors,
        actionHint: hint ?? ai.action,
      );
      // The AI's own method/date win over anything the re-parse found
      // (they are identical when the synthesis worked; this only covers
      // the parse dropping one of them). The preview is rebuilt so the
      // confirm screen never shows a different method/date than the
      // one that will be written.
      if (parsed.confident &&
          (ai.method != null || ai.entryDate != null)) {
        final effMethod = ai.method ?? parsed.method;
        final effDate = ai.entryDate ?? parsed.entryDate;
        var preview = parsed.preview;
        if (parsed.action == CommandAction.vendorPayment &&
            effMethod != null) {
          preview =
              'Pay Rs ${_fmtAmount(parsed.amount!)} to ${parsed.entityName} ($effMethod)'
              '${effDate == null ? '' : ' (dated ${_fmtDate(effDate)})'}';
        } else if (parsed.action == CommandAction.vendorBill &&
            effDate != null) {
          preview =
              'Add Rs ${_fmtAmount(parsed.amount!)} bill to ${parsed.entityName}\u2019s account (dated ${_fmtDate(effDate)})';
        }
        parsed = ParsedCommand(
          action: parsed.action,
          entityName: parsed.entityName,
          entityId: parsed.entityId,
          candidates: parsed.candidates,
          amount: parsed.amount,
          preview: preview,
          confident: true,
          method: effMethod,
          entryDate: effDate,
        );
      }
      if (!parsed.confident && ai.action == CommandAction.expense) {
        parsed = ParsedCommand(
          action: CommandAction.expense,
          entityName: ai.rawName.isEmpty ? 'expense' : ai.rawName,
          amount: ai.amount,
          preview: 'Record Rs ${ai.amount} expense (${ai.rawName})',
          confident: true,
        );
      }
      setState(() {
        _parsed = parsed;
        _aiUsed = parsed.confident;
        if (!parsed.confident) _aiError = 'AI understood it, but I can\'t match the name. ${parsed.preview}';
        // Keep the editable method/date in step with the AI result, and
        // re-check duplicates for the new parse.
        _duplicateWarning = null;
        _duplicateAck = false;
        // v2.7.96: the parser's saved-cash method becomes the Cash
        // method + the Yesterday's source on the selector.
        if (parsed.method != null) {
          if (isPreviousDayCashMethod(parsed.method)) {
            _vendorMethod = 'Cash';
            _cashSource = CashSource.saved;
          } else {
            _vendorMethod = parsed.method!;
          }
        }
        _entryDate = parsed.entryDate ?? _today();
      });
      if (parsed.confident) _scheduleDuplicateCheck();
    } on AiAuthException {
      if (mounted) setState(() => _aiError = 'Gemini key rejected — check it in Settings.');
    } on GeminiFailure catch (e) {
      if (mounted) setState(() => _aiError = e.message);
    } catch (_) {
      if (mounted) setState(() => _aiError = 'AI request failed (offline?).');
    } finally {
      if (mounted) setState(() => _aiThinking = false);
    }
  }

  /// Book-date picker for vendor payments/bills (same cap as the
  /// dialogs: today or earlier). Picking a date re-runs the duplicate
  /// check, since the date is part of the match.
  Future<void> _pickEntryDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _entryDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFFD4AF37),
              surface: GraphiteTheme.graphiteCard,
              onSurface: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _entryDate = DateTime(picked.year, picked.month, picked.day);
      _duplicateWarning = null;
      _duplicateAck = false;
    });
    _scheduleDuplicateCheck();
  }

  Future<void> _execute() async {
    final p = _parsed;
    if (p == null || !p.confident || _executing) return;
    // A possible duplicate needs the explicit "add anyway" tick first.
    // This guard lives here as well as in the button so no path can
    // write past an unacknowledged warning.
    if (_duplicateWarning != null && !_duplicateAck) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Possible duplicate — tick "Add anyway" if this is a separate entry.')),
      );
      return;
    }
    setState(() => _executing = true);
    try {
      final svc = context.read<FirebaseService>();

      // Phase 5 fingerprint check (layer 2 — see duplicate_check.dart):
      // the v2.7.20 same-day warning above guards against STORED
      // duplicates; this guards against a double-tap / flaky retry of
      // a write that JUST landed, before the stored-record read
      // refreshes. Khata + expense only: vendor writes keep their own
      // guards, and sale checkout is idempotent via clientTxId and is
      // never re-gated here. A hit PROMPTS — it never silently drops.
      EntryFingerprint? fingerprint;
      if (p.action == CommandAction.khataLoan ||
          p.action == CommandAction.khataWasool ||
          p.action == CommandAction.expense) {
        fingerprint = EntryFingerprint(
          party: p.entityName ?? _ctrl.text.trim(),
          type: p.action == CommandAction.expense
              ? 'expense'
              : 'khata:${p.action == CommandAction.khataLoan ? 'LOAN' : 'PAYMENT'}',
          amount: p.amount!,
        );
        if (_fingerprints.seenRecently(fingerprint)) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              backgroundColor: GraphiteTheme.graphiteCard,
              title: const Text('Already added just now?'),
              content: Text(
                'This exact entry was already saved in the last 2 minutes:\n\n${p.preview}\n\nAdd it again as a separate entry?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD4AF37),
                  ),
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('Add anyway'),
                ),
              ],
            ),
          );
          if (proceed != true || !mounted) return;
        }
      }

      // v2.7.96: the effective method for a cash money-out entry
      // carries the source the preview asked (today's cash, or
      // 'Cash (Previous Day)' for yesterday's). Wasool never asks.
      String effectiveMethod(String method) =>
          method == 'Cash' ? cashMethodForSource(_cashSource) : method;
      // v2.7.96 pile guard: a yesterday's-cash payment larger than
      // the saved-cash pile warns instead of silently driving the
      // pile negative.
      final guardMethod = switch (p.action) {
        CommandAction.khataLoan => effectiveMethod(_paymentMethod),
        CommandAction.vendorPayment => effectiveMethod(_vendorMethod),
        CommandAction.expense => effectiveMethod(_expenseMethod),
        _ => null,
      };
      if (guardMethod != null && isPreviousDayCashMethod(guardMethod)) {
        final pileDay = p.action == CommandAction.vendorPayment
            ? _entryDate
            : DateTime.now();
        final pile = await loadAvailableSavedCashPile(svc, pileDay);
        if (pile != null &&
            !await confirmSavedCashPile(
              context,
              amount: p.amount!,
              pile: pile,
            )) {
          return;
        }
      }

      switch (p.action) {
        case CommandAction.khataLoan:
        case CommandAction.khataWasool:
          // look up current balance for the authoritative write
          final customers = await svc.getCustomersStream().first;
          final cust = customers.firstWhere(
            (c) => (c.key.isNotEmpty ? c.key : c.id) == p.entityId,
            orElse: () => customers.firstWhere((c) => c.name == p.entityName),
          );
          await svc.recordKhataTransaction(
            customerId: cust.key.isNotEmpty ? cust.key : cust.id,
            customerName: cust.name,
            currentBalance: cust.balance,
            amount: p.amount!,
            type: p.action == CommandAction.khataLoan ? 'LOAN' : 'PAYMENT',
            paymentMethod: p.action == CommandAction.khataLoan
                ? effectiveMethod(_paymentMethod)
                : _paymentMethod,
            notes: 'Quick entry: ${_ctrl.text.trim()}',
          );
          break;
        case CommandAction.vendorOrder:
          await svc.saveVendorPurchaseOrder(
            vendorName: p.entityName!,
            totalAmount: p.amount!,
            paidAmount: 0,
            paymentStatus: 'unpaid',
            status: 'pending',
            notes: 'Quick entry: ${_ctrl.text.trim()}',
          );
          break;
        case CommandAction.vendorPayment:
        case CommandAction.vendorBill:
          // Same service methods the vendor Pay / Add Bill dialogs use,
          // so transaction protection, recomputed totals and backdate
          // rules are identical. The entry attaches to the vendor's
          // most recent PO with a balance due (else their latest PO);
          // with no PO at all there is nowhere to attach it.
          final pos = await _vendorPOsFor(p.entityId!, p.entityName!);
          final po = _selectTargetPo(pos);
          if (po == null) {
            throw Exception(
                'No purchase order found for ${p.entityName} — create an order first.');
          }
          final poId = po.key.isNotEmpty ? po.key : po.id.toString();
          if (p.action == CommandAction.vendorPayment) {
            await svc.recordVendorPayment(
              poId: poId,
              vendorId: po.vendorId,
              amount: p.amount!,
              paymentMethod: effectiveMethod(_vendorMethod),
              notes: 'Quick entry: ${_ctrl.text.trim()}',
              entryDate: _bookDate,
            );
          } else {
            await svc.addVendorOrderEntry(
              poId: poId,
              amount: p.amount!,
              notes: 'Quick entry: ${_ctrl.text.trim()}',
              entryDate: _bookDate,
            );
          }
          break;
        case CommandAction.expense:
          await svc.addExpense(
            amount: p.amount!,
            description: p.entityName ?? _ctrl.text.trim(),
            category: 'Quick entry',
            paymentMethod: effectiveMethod(_expenseMethod),
          );
          break;
        case CommandAction.unknown:
          return;
      }
      // The write landed: record the fingerprint so a retry of the
      // same entry within 2 minutes prompts instead of duplicating.
      // Failed writes throw above and are never recorded.
      if (fingerprint != null) _fingerprints.record(fingerprint);
      if (!mounted) return;
      Haptics.success();
      await showSuccessOverlay(context, message: p.preview);
      _ctrl.clear();
      setState(() {
        _parsed = null;
        _chosenCandidate = null;
        _paymentMethod = 'Cash';
        _vendorMethod = 'Cash';
        _cashSource = CashSource.today;
        _expenseMethod = 'Cash';
        _entryDate = _today();
        _duplicateWarning = null;
        _duplicateAck = false;
        _vendorPOs = [];
        _vendorPOsKey = null;
      });
    } catch (e) {
      if (!mounted) return;
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _executing = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _parsed;
    return Scaffold(
      backgroundColor: GraphiteTheme.graphiteDeep,
      appBar: AppBar(
        backgroundColor: GraphiteTheme.graphiteDeep,
        title: const Text('Quick Entry'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings, color: Colors.white54),
            tooltip: 'Quick Entry settings',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const QuickEntrySettingsScreen()),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _ctrl,
              focusNode: _focus,
              style: const TextStyle(color: Colors.white, fontSize: 17),
              decoration: InputDecoration(
                hintText: 'e.g. jamshad mamu loan 700 · pay falak naz 3000 cash',
                hintStyle: TextStyle(color: Colors.white.withOpacity(0.35)),
                filled: true,
                fillColor: GraphiteTheme.graphiteCard,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                prefixIcon:
                    const Icon(Icons.bolt, color: Color(0xFFD4AF37)),
                suffixIcon: _ctrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: Colors.white54),
                        onPressed: () {
                          _ctrl.clear();
                          setState(() {
                            _parsed = null;
                            _chosenCandidate = null;
                          });
                        },
                      )
                    : null,
              ),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _execute(),
            ),
            const SizedBox(height: 12),
            if (_loadingNames)
              const Center(
                  child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(),
              ))
            else if (p != null && _ctrl.text.trim().isNotEmpty)
              _buildPreview(p),
            const Spacer(),
            if (p != null && p.confident)
              Pressable(
                onTap: _execute,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    color: _duplicateWarning != null && !_duplicateAck
                        ? const Color(0xFFD4AF37).withOpacity(0.45)
                        : const Color(0xFFD4AF37),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: _executing
                      ? const Center(
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  color: Colors.black, strokeWidth: 2)))
                      : const Text(
                          'Confirm & Save',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: Colors.black,
                              fontSize: 16,
                              fontWeight: FontWeight.bold),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview(ParsedCommand p) {
    final ok = p.confident;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GraphiteTheme.graphiteCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: ok
              ? const Color(0xFF34D399).withOpacity(0.4)
              : const Color(0xFFFBBF24).withOpacity(0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ok ? Icons.check_circle : Icons.help_outline,
                size: 18,
                color: ok ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
              ),
              const SizedBox(width: 8),
              const Text('Live preview',
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            ok ? '→ ${p.preview}' : p.preview,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
          if (p.action == CommandAction.khataLoan ||
              p.action == CommandAction.khataWasool) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Payment method: ',
                    style: TextStyle(color: Colors.white54, fontSize: 13)),
                const SizedBox(width: 6),
                DropdownButton<String>(
                  value: _paymentMethod,
                  dropdownColor: GraphiteTheme.graphiteCard,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    DropdownMenuItem(
                        value: 'Bank Transfer',
                        child: Text('Bank Transfer / Online')),
                    DropdownMenuItem(
                        value: 'JazzCash / EasyPaisa',
                        child: Text('JazzCash / EasyPaisa')),
                    DropdownMenuItem(value: 'Card', child: Text('Card')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _paymentMethod = val);
                  },
                ),
              ],
            ),
            // v2.7.96: a cash loan asks its source — today's cash or
            // yesterday's (saved) cash. Wasool never asks.
            if (p.action == CommandAction.khataLoan &&
                _paymentMethod == 'Cash')
              CashSourceSelector(
                value: _cashSource,
                onChanged: (source) => setState(() => _cashSource = source),
              ),
          ],
          if (p.action == CommandAction.vendorPayment) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Method: ',
                    style: TextStyle(color: Colors.white54, fontSize: 13)),
                const SizedBox(width: 6),
                DropdownButton<String>(
                  value: _vendorMethod,
                  dropdownColor: GraphiteTheme.graphiteCard,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  underline: const SizedBox.shrink(),
                  // v2.7.96: the saved-cash method is no longer an item
                  // of its own — the selector below asks the source.
                  items: vendorPaymentMethods
                      .where((m) => !isPreviousDayCashMethod(m))
                      .map((m) => DropdownMenuItem(
                          value: m,
                          child: Text(displayPaymentMethod(m))))
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() {
                      _vendorMethod = val;
                      _duplicateWarning = null;
                      _duplicateAck = false;
                    });
                    _scheduleDuplicateCheck();
                  },
                ),
              ],
            ),
            // v2.7.96: a cash vendor payment asks its source.
            if (_vendorMethod == 'Cash')
              CashSourceSelector(
                value: _cashSource,
                onChanged: (source) => setState(() => _cashSource = source),
              ),
          ],
          if (p.action == CommandAction.expense) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Paid via: ',
                    style: TextStyle(color: Colors.white54, fontSize: 13)),
                const SizedBox(width: 6),
                DropdownButton<String>(
                  value: _expenseMethod,
                  dropdownColor: GraphiteTheme.graphiteCard,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    DropdownMenuItem(
                        value: 'Bank Transfer',
                        child: Text('Bank Transfer')),
                    DropdownMenuItem(value: 'JazzCash', child: Text('JazzCash')),
                    DropdownMenuItem(value: 'EasyPaisa', child: Text('EasyPaisa')),
                    DropdownMenuItem(value: 'Card', child: Text('Card')),
                    DropdownMenuItem(value: 'Cheque', child: Text('Cheque')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _expenseMethod = val);
                  },
                ),
              ],
            ),
            // v2.7.96: a cash expense asks its source.
            if (_expenseMethod == 'Cash')
              CashSourceSelector(
                value: _cashSource,
                onChanged: (source) => setState(() => _cashSource = source),
              ),
          ],
          if (p.action == CommandAction.vendorPayment ||
              p.action == CommandAction.vendorBill) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: _pickEntryDate,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today,
                      size: 14, color: Colors.white54),
                  const SizedBox(width: 6),
                  Text(
                    'Date: ${_fmtDate(_entryDate)}',
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                  const SizedBox(width: 6),
                  const Text('Change',
                      style: TextStyle(
                          color: Color(0xFFD4AF37),
                          fontSize: 13,
                          fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ],
          if (_duplicateWarning != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFBBF24).withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: const Color(0xFFFBBF24).withOpacity(0.5)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: Color(0xFFFBBF24)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Possible duplicate: ${_duplicateWarning!.describe()}',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
            InkWell(
              onTap: () => setState(() => _duplicateAck = !_duplicateAck),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Checkbox(
                      value: _duplicateAck,
                      activeColor: const Color(0xFFD4AF37),
                      onChanged: (v) =>
                          setState(() => _duplicateAck = v ?? false),
                    ),
                    const Expanded(
                      child: Text('Add anyway — this is a separate entry',
                          style: TextStyle(
                              color: Colors.white70, fontSize: 13)),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_aiUsed)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('✨ understood with AI — review before confirming',
                  style: TextStyle(color: Color(0xFFD4AF37), fontSize: 12)),
            ),
          if (!ok && !_aiThinking) ...[
            const SizedBox(height: 10),
            FutureBuilder<bool>(
              future: AiCommandInterpreter.isEnabled,
              builder: (context, snap) {
                if (snap.data != true) {
                  return Pressable(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) =>
                              const QuickEntrySettingsScreen()),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: Colors.white.withOpacity(0.2)),
                      ),
                      child: const Text(
                          '✨ Add Gemini API key to enable AI help',
                          style: TextStyle(
                              color: Colors.white70, fontSize: 13)),
                    ),
                  );
                }
                return Pressable(
                  onTap: _tryAi,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: const Color(0xFFD4AF37).withOpacity(0.5)),
                    ),
                    child: const Text('✨ Try AI interpretation',
                        style: TextStyle(
                            color: Color(0xFFD4AF37),
                            fontWeight: FontWeight.w600)),
                  ),
                );
              },
            ),
          ],
          if (_aiThinking)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(width: 8),
                  Text('Asking AI…',
                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                ],
              ),
            ),
          if (_aiError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_aiError!,
                  style:
                      const TextStyle(color: Color(0xFFFBBF24), fontSize: 12)),
            ),
          if (p.candidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Did you mean?',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: p.candidates
                  .map((c) => ChoiceChip(
                        label: Text(c),
                        selected: _chosenCandidate == c,
                        onSelected: (_) {
                          setState(() => _chosenCandidate = c);
                          _reparse();
                        },
                      ))
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }
}

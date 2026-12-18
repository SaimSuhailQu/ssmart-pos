import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/brain/brain_corrections.dart';
import '../../../core/brain/brain_duplicate_guard.dart';
import '../../../core/brain/brain_entry_parse.dart';
import '../../../core/commands/command_parser.dart';
import '../../../core/commands/command_execution.dart';
import '../../../core/commands/ai_interpreter.dart';
import '../../../core/commands/duplicate_check.dart';
import '../../../core/utils/checkout_tx.dart';
import '../../../core/utils/khata_utils.dart';
import '../../../core/utils/plain_errors.dart';
import '../../../models/daily_cash.dart';
import '../../../core/theme/graphite_theme.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/success_overlay.dart';
import '../../../core/widgets/haptics.dart';
import '../../../models/vendor.dart';
import '../../../services/firebase_service.dart';
import '../../../widgets/cash_source_selector.dart';
import 'quick_entry_settings_screen.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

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

  /// Corrections memory override for tests — production uses the
  /// shared secure-storage store (brain_corrections_v1), the same
  /// store the Ask bar reads and writes.
  final BrainCorrections? corrections;

  const QuickEntryScreen({super.key, this.initialAction, this.corrections});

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

  /// The corrections memory (v2.7.121, step 3 of the deep-AI
  /// program): the same shared store the Ask bar reads and writes,
  /// so a correction taught on either path applies on the other.
  BrainCorrections? _brainCorrectionsMemo;
  BrainCorrections _brainCorrections() =>
      widget.corrections ?? (_brainCorrectionsMemo ??= BrainCorrections());

  /// Corrections generation: every keystroke starts a new parse;
  /// only the latest one may apply its result, so a slow storage
  /// read can never overwrite a newer parse.
  int _reparseGen = 0;

  ParsedCommand? _parsed;
  List<NameEntry> _customers = [];
  List<NameEntry> _vendors = [];
  /// Catalog for word-based sales (v2.7.122, step 4): the item pool
  /// the parser matches "sold 2 atta" against. Loaded with the
  /// names; empty until the load lands, so a sale typed before the
  /// catalog arrives is refused, never guessed.
  List<ProductEntry> _products = [];
  /// Payment method for khata loan/wasool commands (default Cash, as
  /// before). Non-cash methods flow through khataEntryMovesCash in
  /// Daily Cash, so a bank/wallet Wasool adds no drawer cash.
  String _paymentMethod = 'Cash';
  /// v2.7.115: whether the current Wasool arrived as Cash (offline)
  /// or Online — asked on the preview, never assumed. Null until the
  /// user picks; Confirm is blocked until it is set. Reset on every
  /// new parse and after save, so a pick never leaks into the next
  /// entry. Khata loans do not use it (the method dropdown above is
  /// their picker).
  String? _wasoolChannel;

  /// v2.7.122: the same ask for a word-based sale — whether it was
  /// paid Cash or Online, and the method to write. [_saleMethod]
  /// is null until the words name a channel or a chip is tapped;
  /// Confirm is blocked until it is set. A khata sale never uses
  /// it — its method is 'Khata (Udhaar)'. Reset on every new parse
  /// and after save, like the wasool channel.
  String? _saleChannel;
  String? _saleMethod;
  String _saleOnlineMethod = 'Bank Transfer';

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
      // Bounded (v2.7.160): a stream that never emits (offline, no
      // cache) left Quick Entry with no names and no error; the
      // catch below still clears the loading state on failure.
      final customers = await svc
          .getCustomersStream()
          .first
          .timeout(const Duration(seconds: 5));
      final vendors = await svc
          .getVendorsStream()
          .first
          .timeout(const Duration(seconds: 5));
      final products = await svc
          .getProductsStream()
          .first
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _customers = customers
            .map((c) => NameEntry(c.key.isNotEmpty ? c.key : c.id, c.name))
            .toList();
        _vendors = vendors
            .map((v) => NameEntry(v.key.isNotEmpty ? v.key : v.id.toString(), v.name))
            .toList();
        // v2.7.122: the catalog pool for word-based sales.
        _products = products
            .map((p) => ProductEntry(p.id, p.name, p.price, p.stock))
            .toList();
        _loadingNames = false;
      });
      unawaited(_reparse());
    } catch (_) {
      if (mounted) setState(() => _loadingNames = false);
    }
  }

  void _onTextChanged() {
    _debounce?.cancel();
    _debounce = Timer(
        const Duration(milliseconds: 300), () => unawaited(_reparse()));
  }

  /// Parse the typed text with the brain's corrections memory
  /// applied (v2.7.121): the shared Ask-path lookup — stored name
  /// aliases rewrite the text first, then the rule parser, and a
  /// stored phrase correction overrides when the parse is not
  /// confident. Async on the storage reads; only the latest
  /// keystroke's parse may apply (generation guard), so a slow
  /// read can never overwrite a newer parse. Nothing is written
  /// here — the correction is recorded on Confirm in [_execute].
  Future<void> _reparse() async {
    final gen = ++_reparseGen;
    final text = _ctrl.text;
    final hint = QuickEntryScreen.actionFromString(widget.initialAction);
    final parsed = await parseEntryWithCorrections(
      parser: _parser,
      text: text,
      customers: _customers,
      vendors: _vendors,
      products: _products,
      corrections: _brainCorrections(),
      actionHint: hint,
    );
    if (!mounted || gen != _reparseGen || _ctrl.text != text) return;
    var effective = parsed;
    // candidate override from disambiguation tap
    if (_chosenCandidate != null &&
        effective.candidates.contains(_chosenCandidate)) {
      if (effective.action == CommandAction.sale &&
          effective.saleItems.isNotEmpty) {
        // v2.7.122: a picked product re-prices the sale — a spoken
        // total stays spoken, a catalog-priced sale takes the picked
        // product's price. The plain person-override below would
        // drop the sale items and the write would refuse.
        final item = effective.saleItems.first;
        ProductEntry? alt;
        for (final e in _products) {
          if (e.name == _chosenCandidate) {
            alt = e;
            break;
          }
        }
        if (alt != null) {
          final unitPrice =
              item.priceFromWords ? item.unitPrice : alt.price;
          final total = double.parse(
              (unitPrice * item.quantity).toStringAsFixed(2));
          final methodSuffix = effective.method == null
              ? ''
              : isKhataPaymentMethod(effective.method!)
                  ? ' on udhaar to ${effective.saleCustomerName ?? 'the customer'}'
                  : ' (${effective.method})';
          effective = effective.copyWith(
            amount: total,
            entityName: alt.name,
            entityId: alt.id.toString(),
            preview:
                'Sell ${item.quantity} × ${alt.name} for Rs ${_fmtAmount(total)}$methodSuffix',
            saleItems: [
              item.copyWith(
                productId: alt.id,
                productName: alt.name,
                unitPrice: unitPrice,
                stock: alt.stock,
                ambiguous: false,
                candidates: const [],
              ),
            ],
          );
        }
      } else {
        final pool = effective.action == CommandAction.vendorOrder ||
                effective.action == CommandAction.vendorPayment ||
                effective.action == CommandAction.vendorBill
            ? _vendors
            : _customers;
        final alt = pool.firstWhere((e) => e.name == _chosenCandidate,
            orElse: () => NameEntry('', ''));
        if (alt.id.isNotEmpty) {
          effective = ParsedCommand(
            action: effective.action,
            entityName: alt.name,
            entityId: alt.id,
            amount: effective.amount,
            preview: effective.preview.replaceFirst(
                effective.entityName ?? '', alt.name),
            confident: true,
            method: effective.method,
            entryDate: effective.entryDate,
          );
        }
      }
    } else if (_chosenCandidate != null) {
      _chosenCandidate = null; // text changed, reset
    }
    if (mounted) {
      setState(() {
        _parsed = effective;
        // any new keystroke invalidates a previous AI result
        if (_aiUsed) {
          _aiUsed = false;
          _aiError = null;
        }
        // a new command resets the duplicate warning + acknowledgement
        _duplicateWarning = null;
        _duplicateAck = false;
        // v2.7.115: a new command also clears the Wasool channel pick
        // — the entry changed, so Cash/Online is asked again.
        _wasoolChannel = null;
        // v2.7.122: the same for a sale — the channel pick is
        // cleared, then re-synced from the words when they named
        // one, so a named channel arrives pre-picked on the chips.
        _saleChannel = null;
        _saleMethod = null;
        _saleOnlineMethod = 'Bank Transfer';
        if (effective.action == CommandAction.sale &&
            effective.method != null &&
            !isKhataPaymentMethod(effective.method!)) {
          _saleMethod = effective.method;
          const onlineChannels = {
            'Bank Transfer',
            'JazzCash',
            'EasyPaisa',
            'Card',
            'Cheque',
          };
          if (onlineChannels.contains(effective.method)) {
            _saleChannel = 'online';
            _saleOnlineMethod = effective.method!;
          } else {
            _saleChannel = 'cash';
          }
        }
        // v2.7.96: the parser's saved-cash method becomes the Cash
        // method + the Yesterday's source on the selector.
        if (effective.method != null) {
          if (isPreviousDayCashMethod(effective.method)) {
            _vendorMethod = 'Cash';
            _cashSource = CashSource.saved;
          } else {
            _vendorMethod = effective.method!;
          }
        }
        _entryDate = effective.entryDate ?? _today();
      });
      if (effective.confident) _scheduleDuplicateCheck();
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
          // Bounded (v2.7.160): the duplicate check is best-effort
          // and fails open (the catch below clears the warning), so
          // a stalled read must time out instead of holding the
          // check forever.
          final entries = await svc
              .getCustomerKhataStream(p.entityId!)
              .first
              .timeout(const Duration(seconds: 5));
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
          final expenses = await svc
              .getExpensesStream()
              .first
              .timeout(const Duration(seconds: 5));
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
        case CommandAction.sale:
          // v2.7.139: the duplicate guard — same day, same items
          // in the same quantities, same total, same customer when
          // on credit, same method when one is picked. The warning
          // and the "Add anyway" tick are the same as the other
          // actions; the sale still confirms — a genuine repeat
          // writes exactly one more sale.
          final sales = await svc
              .getSalesStream()
              .first
              .timeout(const Duration(seconds: 5));
          if (gen != _dupGen || !mounted) return;
          hit = findSaleDuplicate(
            sales: sales,
            items: p.saleItems,
            total: p.amount!,
            date: _entryDate,
            method: _saleMethod ?? p.method,
            customerId: p.saleCustomerId,
            customerName: p.saleCustomerName,
          );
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
    // Bounded (v2.7.160): same fail-open duplicate-check read as
    // above — a stalled stream must time out, not hang the check.
    final all = await svc
        .getPurchaseOrdersStream()
        .first
        .timeout(const Duration(seconds: 5));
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
      final keyword = commandKeywordForAction(ai.action);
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
        products: _products,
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
          // v2.7.122: a sale's items and credit customer survive the
          // rebuild — dropping them would leave a sale the executor
          // refuses.
          saleItems: parsed.saleItems,
          saleCustomerId: parsed.saleCustomerId,
          saleCustomerName: parsed.saleCustomerName,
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
      // v2.7.121: a wasool whose words name no channel carries no
      // method — the same rule the Ask path applies (v2.7.120), so
      // the cloud's Cash default can never leak into the preview
      // or the recorded correction; the chips ask instead.
      // v2.7.122: a sale is the same — a cloud Cash the words never
      // named is cleared, and the chips ask. A khata sale keeps
      // its method.
      if (parsed.confident &&
          parsed.action == CommandAction.khataWasool &&
          CommandParser.detectWasoolChannel(_ctrl.text) == null) {
        parsed = parsed.withMethod(null);
      }
      if (parsed.confident &&
          parsed.action == CommandAction.sale &&
          parsed.method != null &&
          !isKhataPaymentMethod(parsed.method!) &&
          CommandParser.detectWasoolChannel(_ctrl.text) == null) {
        parsed = parsed.withMethod(null);
      }
      setState(() {
        _parsed = parsed;
        _aiUsed = parsed.confident;
        if (!parsed.confident) _aiError = 'AI understood it, but I can\'t match the name. ${parsed.preview}';
        // Keep the editable method/date in step with the AI result, and
        // re-check duplicates for the new parse.
        _duplicateWarning = null;
        _duplicateAck = false;
        // v2.7.115: the AI result is a new entry, so the Wasool
        // channel pick is cleared and Cash/Online is asked again.
        _wasoolChannel = null;
        // v2.7.122: the same for a sale, re-synced from the words
        // when they named a channel.
        _saleChannel = null;
        _saleMethod = null;
        _saleOnlineMethod = 'Bank Transfer';
        if (parsed.action == CommandAction.sale &&
            parsed.method != null &&
            !isKhataPaymentMethod(parsed.method!)) {
          _saleMethod = parsed.method;
          const onlineChannels = {
            'Bank Transfer',
            'JazzCash',
            'EasyPaisa',
            'Card',
            'Cheque',
          };
          if (onlineChannels.contains(parsed.method)) {
            _saleChannel = 'online';
            _saleOnlineMethod = parsed.method!;
          } else {
            _saleChannel = 'cash';
          }
        }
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
              primary: Color(0xFFEDEDEA),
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

  /// The method actually written for a money-out entry: 'Cash'
  /// with the saved source is stored as 'Cash (Previous Day)' —
  /// the same folding the shared executor applies — so the
  /// correction recorded on Confirm re-derives the same entry.
  /// Wasool never folds: its channel is the method as picked.
  String _writtenMethod(String method) =>
      method == 'Cash' ? cashMethodForSource(_cashSource) : method;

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
    // v2.7.115: a Wasool must say Cash or Online — never silently
    // default to Cash. The preview asks; Confirm is blocked until
    // the user picks a chip.
    if (p.action == CommandAction.khataWasool && _wasoolChannel == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please choose Cash or Online for this wasool')),
      );
      return;
    }
    // v2.7.122: a sale is the same — Cash or Online, never a
    // silent Cash. A khata sale already carries its method.
    if (p.action == CommandAction.sale && _saleMethod == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please choose Cash or Online for this sale')),
      );
      return;
    }
    // v2.7.122: the entry actually written — a sale carries the
    // channel the chips picked (or the words named) and mints its
    // checkout-attempt id once, here, so a Confirm retried after a
    // flaky save writes the sale exactly once.
    final toWrite = p.action == CommandAction.sale
        ? p.copyWith(
            method: _saleMethod ?? p.method,
            clientTxId: p.clientTxId ?? newClientTxId(),
          )
        : p;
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
                    backgroundColor: const Color(0xFFEDEDEA),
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

      // The write itself lives in the shared executor
      // (command_execution.dart) so the Ask bar writes exactly what
      // Quick Entry writes. The pile guard runs inside it, via the
      // same confirm dialog; a refusal returns false and nothing is
      // written, so the fingerprint below is never recorded for it.
      final written = await executeParsedCommand(
        svc: svc,
        parsed: toWrite,
        cashSource: _cashSource,
        paymentMethod: _paymentMethod,
        vendorMethod: _vendorMethod,
        expenseMethod: _expenseMethod,
        entryDate: _entryDate,
        rawText: _ctrl.text,
        confirmPile: ({required double amount, required double pile}) =>
            confirmSavedCashPile(context, amount: amount, pile: pile),
      );
      if (!written) return;
      // v2.7.121: learn the correction — the confirmed
      // interpretation for these words, so the Ask bar applies it
      // next time and Quick Entry itself does too. The method
      // recorded is the one actually written (wasool channel chip /
      // method dropdown, with the saved-cash source folded in the
      // same way the executor writes it), not the raw parse, so a
      // later lookup re-derives the same entry. Nothing is recorded
      // when the write did not land; the store fails open.
      final effMethod = switch (p.action) {
        CommandAction.khataWasool => _paymentMethod,
        CommandAction.khataLoan => _writtenMethod(_paymentMethod),
        CommandAction.vendorPayment => _writtenMethod(_vendorMethod),
        CommandAction.expense => _writtenMethod(_expenseMethod),
        // v2.7.122: the sale's written method — the chip pick, or
        // the channel the words named.
        CommandAction.sale => _saleMethod ?? p.method,
        _ => p.method,
      };
      await _brainCorrections().recordPhrase(
        typedText: _ctrl.text,
        finalParsed: toWrite.copyWith(method: effMethod),
      );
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
        _wasoolChannel = null;
        _saleChannel = null;
        _saleMethod = null;
        _saleOnlineMethod = 'Bank Transfer';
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
        SnackBar(content: Text(plainFailureMessage('save that entry', e))),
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
    // Pattern-in-cards toggle rebuilds this screen live.
    PatternInCardsScope.of(context);
    final p = _parsed;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Quick Entry'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings, color: GraphiteTheme.slate),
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
                hintText: 'e.g. jamshad mamu loan 700 · pay falak naz 3000 cash · sold 2 atta for 500 cash',
                hintStyle: TextStyle(color: Colors.white.withOpacity(0.35)),
                filled: true,
                // v2.7.218: shared input alpha + theme hairline
                // (was opaque fill, bright/no border vs the
                // hairlines elsewhere).
                fillColor: GraphiteTheme.inputFill,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: GraphiteTheme.cardBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: GraphiteTheme.cardBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                      color:
                          GraphiteTheme.platinum.withValues(alpha: 0.45)),
                ),
                prefixIcon:
                    const Icon(Icons.bolt, color: Color(0xFFEDEDEA)),
                suffixIcon: _ctrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: GraphiteTheme.slate),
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
              Builder(builder: (context) {
                // v2.7.122: a sale with an ambiguous item or no
                // channel picked cannot confirm — the chips above
                // must be answered first. The button dims until
                // then, like an unacknowledged duplicate warning.
                final saleBlocked =
                    p.action == CommandAction.sale &&
                        (p.saleItems
                                .any((item) => item.ambiguous) ||
                            _saleMethod == null);
                return Pressable(
                  onTap: saleBlocked ? null : _execute,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: BoxDecoration(
                      color: _duplicateWarning != null && !_duplicateAck
                          ? const Color(0xFFEDEDEA).withOpacity(0.45)
                          : saleBlocked
                              ? const Color(0xFFEDEDEA).withOpacity(0.35)
                              : const Color(0xFFEDEDEA),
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
                );
              }),
          ],
        ),
      ),
    );
  }

  /// One Cash/Online chip for the preview (v2.7.115 wasool,
  /// v2.7.122 sale). Tapping picks the channel; Cash needs no
  /// further choice, Online starts at the bank transfer and the
  /// dropdown below refines it.
  Widget _channelChip({
    required String channel,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          // v2.7.218: shared chip fill + hairline border (was
          // transparent fill, bright white54 border).
          color: selected
              ? const Color(0xFFEDEDEA)
              : GraphiteTheme.chipFill,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? const Color(0xFFEDEDEA)
                : GraphiteTheme.cardBorderHi,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  /// A Cash/Online tap for a sale (v2.7.122): the channel and the
  /// method to write, at once. Online defaults to Bank Transfer
  /// until the dropdown refines it.
  void _pickSaleChannel(String channel) {
    setState(() {
      _saleChannel = channel;
      _saleMethod =
          channel == 'cash' ? 'Cash' : _saleOnlineMethod;
    });
  }

  /// An online-channel tap for a sale.
  void _pickSaleOnlineMethod(String method) {
    setState(() {
      _saleOnlineMethod = method;
      _saleMethod = method;
    });
  }

  Widget _buildPreview(ParsedCommand p) {
    final ok = p.confident;
    return Container(
      padding: const EdgeInsets.all(14),
      // v2.7.218: shared card gradient/alpha; semantic border kept.
      decoration: GraphiteTheme.surfaceCardDecoration(
        radius: 12,
        borderColor: ok
            ? const Color(0xFF34D399).withOpacity(0.4)
            : const Color(0xFFFBBF24).withOpacity(0.4),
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
                  style: TextStyle(color: GraphiteTheme.slate, fontSize: 12)),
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
            // v2.7.115: a Wasool asks Cash or Online explicitly — the
            // chips start unpicked and Confirm is blocked until one
            // is tapped. Cash needs no further choice; Online opens
            // the channel dropdown below.
            if (p.action == CommandAction.khataWasool)
              Row(
                children: [
                  const Text('Received as: ',
                      style: TextStyle(color: GraphiteTheme.slate, fontSize: 13)),
                  const SizedBox(width: 6),
                  _channelChip(
                    channel: 'cash',
                    label: 'Cash',
                    selected: _wasoolChannel == 'cash',
                    onTap: () => setState(() {
                      _wasoolChannel = 'cash';
                      _paymentMethod = 'Cash';
                    }),
                  ),
                  const SizedBox(width: 8),
                  _channelChip(
                    channel: 'online',
                    label: 'Online',
                    selected: _wasoolChannel == 'online',
                    onTap: () => setState(() {
                      _wasoolChannel = 'online';
                      _paymentMethod = 'Bank Transfer';
                    }),
                  ),
                ],
              ),
            if (p.action == CommandAction.khataLoan ||
                (p.action == CommandAction.khataWasool &&
                    _wasoolChannel == 'online'))
              Row(
                children: [
                  const Text('Payment method: ',
                      style:
                          TextStyle(color: GraphiteTheme.slate, fontSize: 13)),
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
          // v2.7.122: a word-based sale — the item line (what, how
          // many, at what price, and where the price came from),
          // then Cash or Online, asked explicitly like a wasool.
          // A khata sale never shows the chips: its method is the
          // credit side, not a channel.
          if (p.action == CommandAction.sale &&
              p.saleItems.isNotEmpty) ...[
            const SizedBox(height: 10),
            Builder(builder: (context) {
              final item = p.saleItems.first;
              final lowStock = item.stock < item.quantity;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item.quantity} × ${item.productName} — '
                    'Rs ${_fmtAmount(item.unitPrice)} each '
                    '(${item.priceFromWords ? 'as you said' : 'catalog price'})',
                    style:
                        const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    lowStock
                        ? 'Stock: ${item.stock} — selling ${item.quantity} takes it below zero. Check the shelf.'
                        : 'Stock: ${item.stock}',
                    style: TextStyle(
                      color: lowStock
                          ? const Color(0xFFF87171)
                          : Colors.white54,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              );
            }),
            if (p.method == null ||
                !isKhataPaymentMethod(p.method!)) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Paid as: ',
                      style: TextStyle(color: GraphiteTheme.slate, fontSize: 13)),
                  const SizedBox(width: 6),
                  _channelChip(
                    channel: 'cash',
                    label: 'Cash',
                    selected: _saleChannel == 'cash',
                    onTap: () => _pickSaleChannel('cash'),
                  ),
                  const SizedBox(width: 8),
                  _channelChip(
                    channel: 'online',
                    label: 'Online',
                    selected: _saleChannel == 'online',
                    onTap: () => _pickSaleChannel('online'),
                  ),
                ],
              ),
              if (_saleChannel == 'online')
                Row(
                  children: [
                    const Text('Channel: ',
                        style:
                            TextStyle(color: GraphiteTheme.slate, fontSize: 13)),
                    const SizedBox(width: 6),
                    DropdownButton<String>(
                      value: _saleOnlineMethod,
                      dropdownColor: GraphiteTheme.graphiteCard,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 13),
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                            value: 'Bank Transfer',
                            child: Text('Bank Transfer')),
                        DropdownMenuItem(
                            value: 'JazzCash', child: Text('JazzCash')),
                        DropdownMenuItem(
                            value: 'EasyPaisa', child: Text('EasyPaisa')),
                        DropdownMenuItem(
                            value: 'Card', child: Text('Card')),
                      ],
                      onChanged: (val) {
                        if (val != null) _pickSaleOnlineMethod(val);
                      },
                    ),
                  ],
                ),
            ],
          ],
          if (p.action == CommandAction.vendorPayment) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Method: ',
                    style: TextStyle(color: GraphiteTheme.slate, fontSize: 13)),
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
                    style: TextStyle(color: GraphiteTheme.slate, fontSize: 13)),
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
                      size: 14, color: GraphiteTheme.slate),
                  const SizedBox(width: 6),
                  Text(
                    'Date: ${_fmtDate(_entryDate)}',
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                  const SizedBox(width: 6),
                  const Text('Change',
                      style: TextStyle(
                          color: Color(0xFFEDEDEA),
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
                      activeColor: const Color(0xFFEDEDEA),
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
                  style: TextStyle(color: Color(0xFFEDEDEA), fontSize: 12)),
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
                          color: const Color(0xFFEDEDEA).withOpacity(0.5)),
                    ),
                    child: const Text('✨ Try AI interpretation',
                        style: TextStyle(
                            color: Color(0xFFEDEDEA),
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
                      style: TextStyle(color: GraphiteTheme.slate, fontSize: 12)),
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
                style: TextStyle(color: GraphiteTheme.slate, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: p.candidates
                  .map((c) => ChoiceChip(
                        label: Text(c),
                        selected: _chosenCandidate == c,
                        onSelected: (_) {
                          setState(() => _chosenCandidate = c);
                          unawaited(_reparse());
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

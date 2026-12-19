import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/batch_sale_repair.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_batch_paste.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/khata_photo_review_sheet.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Batch khata paste (v2.7.204): paste comma-separated lines to add
/// many khata entries at once — asked 2026-12-11, restated
/// 2026-12-16 ("paste csv comma seperated so that i can add khatas
/// multiple at once"), date column added the same evening.
///
/// Format, one entry per line: `Name, Amount[, Date[, Note]]` —
/// positive is udhaar given, negative is wasool received, the date
/// is DD-MM-YYYY or YYYY-MM-DD (omitted = today, never future), and
/// a third field that is not a date is the note. The paste box and
/// preview mirror the vendor bulk import; the confirm discipline
/// mirrors the khata photo flow: nothing is written until Confirm,
/// names resolve by alias memory + fuzzy scorer over full
/// customers AND quick ledgers, an unknown name asks (pick a
/// person or start a quick khata — never a guess), possible
/// duplicates warn and stay included until removed by hand, and
/// wasool lines demand one Cash/Online + today's/older pick for
/// the batch before Confirm. Writes go through the existing
/// Money-mode path ([FirebaseService.recordKhataTransaction], one
/// call per line, one minted-once entry key per line): udhaar
/// lines write 'Khata (Udhaar)' — goods on credit, no cash moves,
/// exactly as the photo flow — and a backdated line stamps noon on
/// its date so day accounting attributes it to that day. A partial
/// failure names the lines that did not land; Retry re-sends only
/// those, with the same keys.
class KhataBatchPasteSheet extends StatefulWidget {
  /// The caller's context: on Confirm the sheet pops at once and
  /// the save runs after the dismiss, reported on the caller's
  /// screen (the .144 close discipline).
  final BuildContext screenContext;

  const KhataBatchPasteSheet({super.key, required this.screenContext});

  @override
  State<KhataBatchPasteSheet> createState() => _KhataBatchPasteSheetState();
}

class _KhataBatchPasteSheetState extends State<KhataBatchPasteSheet> {
  final TextEditingController _pasteCtrl = TextEditingController();

  /// Alias memory + the merged people list (full customers and
  /// quick ledgers, one row per person) for name resolution.
  Map<String, String> _aliases = const {};
  List<CustomerModel> _people = const [];
  bool _peopleLoaded = false;
  String? _loadError;

  /// Preview rows, null until the first Preview tap.
  List<KhataBatchRowReview>? _reviews;
  bool _previewStale = false;

  /// Loaded ledgers by key, for duplicate checks and the running
  /// balance each row chains from. Loaded once per person, bounded.
  final Map<String, ({List<Map<String, dynamic>> entries, double balance})>
      _ledgers = {};
  bool _ledgersLoading = false;
  String? _ledgerError;

  /// One wasool selector pair for the whole batch. Both start
  /// unpicked: a wasool is never silently Cash, never silently
  /// 'older'.
  String? _wasoolChannel; // 'cash' | 'online'
  String? _wasoolOnlineMethod;
  String? _wasoolFor; // 'today' | 'older'

  /// "Count in sale" (v2.7.208, default ON — the shopkeeper's
  /// pick): each udhaar line also creates a khata bill on its
  /// entry date, so the goods count in that day's sale like a
  /// checkout khata bill. Off restores the ledger-only behaviour.
  bool _countInSale = true;

  /// One-time repair (v2.7.208): already-pasted batch udhaar
  /// entries still missing their khata bill, so yesterday's and
  /// today's pastes count in sale without re-entering. Null until
  /// the scan lands; empty once nothing remains (card hidden).
  List<BatchSaleRepairCandidate>? _repairCandidates;
  bool _repairDismissed = false;
  String? _repairError;

  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPeople();
    _loadRepairCandidates();
  }

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  /// Load alias memory and the people list once, bounded (the .160
  /// discipline — a stream that never emits fails plainly with a
  /// Retry instead of hanging the card). Quick ledgers merge in so
  /// a pasted quick-khata name resolves to its real ledger.
  Future<void> _loadPeople() async {
    final svc = context.read<FirebaseService>();
    setState(() {
      _peopleLoaded = false;
      _loadError = null;
    });
    try {
      final aliases = await BrainCorrections().aliases();
      var customers = svc.cachedCustomers ?? <CustomerModel>[];
      if (customers.isEmpty) {
        customers = await svc
            .getCustomersStream()
            .first
            .timeout(const Duration(seconds: 5));
      }
      final quick = await svc
          .getQuickKhataLedgersStream()
          .first
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _aliases = aliases;
        _people = QuickKhata.mergeRows(customers: customers, ledgers: quick);
        _peopleLoaded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = 'Could not load customers — $e');
    }
  }

  /// Scan for already-pasted batch udhaar entries missing their
  /// khata bill (v2.7.208 repair). Bounded reads; a failed scan
  /// shows a plain error with Retry on the card, never a silent
  /// absence. Names resolve from customers + quick ledgers.
  Future<void> _loadRepairCandidates() async {
    final svc = context.read<FirebaseService>();
    try {
      final entries = await svc
          .getAllKhataEntriesStream()
          .first
          .timeout(const Duration(seconds: 8));
      // Cached sales first: a stale cache can only re-list an
      // already-billed entry, and Confirm is idempotent per entry,
      // so it can never double-count — while a slow sales stream
      // must not error the card on every open.
      final cachedSales = svc.cachedSales;
      final sales = (cachedSales != null && cachedSales.isNotEmpty)
          ? cachedSales
          : await svc
              .getSalesStream()
              .first
              .timeout(const Duration(seconds: 8));
      var customers = svc.cachedCustomers ?? <CustomerModel>[];
      if (customers.isEmpty) {
        customers = await svc
            .getCustomersStream()
            .first
            .timeout(const Duration(seconds: 5));
      }
      final quick = await svc
          .getQuickKhataLedgersStream()
          .first
          .timeout(const Duration(seconds: 5));
      final names = <String, String>{
        for (final c in customers) c.dbKey: c.name,
        for (final q in quick) q.key: q.displayName,
      };
      if (!mounted) return;
      setState(() {
        _repairCandidates = findBatchSaleRepairCandidates(
          entries: entries,
          sales: sales,
          namesByCustomerId: names,
        );
        _repairError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _repairError = 'Could not check past batch '
          'entries — $e');
    }
  }

  /// Confirm the repair: create the missing khata bill for each
  /// listed entry (no second ledger entry — the debt already
  /// stands). Idempotent per entry, so a retry or re-run never
  /// double-counts; offline bills queue Pending with the same ids.
  Future<void> _confirmRepair() async {
    final candidates = _repairCandidates ?? const [];
    if (candidates.isEmpty) return;
    final svc = context.read<FirebaseService>();
    final totals = batchSaleRepairTotalsByDay(candidates);
    final totalAmount =
        totals.values.fold<double>(0, (sum, v) => sum + v);
    await completeSheetSave<int>(
      sheetContext: context,
      screenContext: widget.screenContext,
      timeout: Duration(seconds: 25 + 10 * candidates.length),
      savingMessage: 'Counting past batch udhaar in sale…',
      savedMessage: 'Past batch udhaar counted in sale — '
          '${candidates.length} '
          '${candidates.length == 1 ? 'bill' : 'bills'}, '
          '${AppDateUtils.formatCurrency(totalAmount)}. '
          'Check Total Sale History.',
      failedMessage: 'Counting past batch udhaar failed',
      save: () async {
        var landed = 0;
        var pending = 0;
        PendingWrite? firstPending;
        final failures = <String>[];
        for (final candidate in candidates) {
          final notes = candidate.entry.notes.trim();
          final note = notes.startsWith('$kBatchKhataPasteNotesMarker:')
              ? notes.substring(kBatchKhataPasteNotesMarker.length + 1).trim()
              : null;
          try {
            await svc.recordBatchKhataUdhaarBill(
              customerId: candidate.customerId,
              customerName: candidate.customerName,
              amount: candidate.amount,
              timestampIso: candidate.entry.timestamp,
              entryKey: candidate.entryKey,
              createLedgerEntry: false,
              note: (note == null || note.isEmpty) ? null : note,
            );
            landed++;
          } on SaleWritePendingException catch (e) {
            firstPending ??= e.item;
            pending++;
          } catch (e) {
            failures.add(
              '${candidate.customerName} '
              '${AppDateUtils.formatCurrency(candidate.amount)}: '
              '${_plainError(e)}',
            );
          }
        }
        if (failures.isNotEmpty) {
          throw Exception(
            '$landed of ${candidates.length} counted'
            '${pending > 0 ? ', $pending pending' : ''}. '
            'Not counted — ${failures.join('; ')}. '
            'Tap Retry; counted bills will not repeat.',
          );
        }
        if (firstPending != null) {
          throw SaleWritePendingException(
            firstPending,
            note: '$landed of ${candidates.length} counted; '
                '$pending pending — will send when back online.',
          );
        }
        return candidates.length;
      },
    );
  }

  /// Load the ledgers for [keys] that are not loaded yet (once,
  /// bounded at 5s each), then refresh duplicate warnings. Confirm
  /// waits for this — it never writes against a ledger it has not
  /// seen.
  Future<void> _ensureLedgers(Iterable<String> keys) async {
    final svc = context.read<FirebaseService>();
    final missing = keys.where((k) => !_ledgers.containsKey(k)).toSet();
    if (missing.isEmpty) {
      if (mounted) setState(_recomputeDuplicates);
      return;
    }
    setState(() {
      _ledgersLoading = true;
      _ledgerError = null;
    });
    try {
      for (final key in missing) {
        final entries = await svc
            .getCustomerKhataStream(key)
            .first
            .timeout(const Duration(seconds: 5));
        _ledgers[key] = (
          entries: entries,
          balance: khataBalanceFromEntries(entries),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ledgersLoading = false;
        _ledgerError = 'Could not load a ledger — $e';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _ledgersLoading = false;
      _recomputeDuplicates();
    });
  }

  /// Duplicate warnings for every included resolved row: against
  /// the person's ledger (same entry date, amount, direction)
  /// first, then against an earlier line of this same paste.
  void _recomputeDuplicates() {
    final reviews = _reviews;
    if (reviews == null) return;
    final today = DateTime.now();
    for (var i = 0; i < reviews.length; i++) {
      final review = reviews[i];
      review.duplicate = null;
      review.duplicateInBatch = false;
      if (!review.included || !review.row.isValid || !review.resolved) {
        continue;
      }
      final ledger = _ledgers[review.ledgerKey];
      if (ledger != null) {
        review.duplicate = findKhataDuplicate(
          entries: ledger.entries,
          amount: review.row.absAmount,
          date: review.row.bookDate(today),
          type: review.row.type,
        );
      }
      if (review.duplicate == null &&
          khataBatchRepeatsEarlierLine(
            reviews: reviews,
            index: i,
            today: today,
          )) {
        review.duplicateInBatch = true;
        review.duplicate = DuplicateHit(
          kind: 'khata',
          amount: review.row.absAmount,
          date: review.row.bookDate(today),
          label: review.row.type,
        );
      }
    }
  }

  Future<void> _preview() async {
    final parsed = parseKhataBatchText(_pasteCtrl.text);
    final reviews = [
      for (final row in parsed.rows) KhataBatchRowReview(row),
    ];
    for (final review in reviews) {
      if (!review.row.isValid) continue;
      final match = resolveKhataPhotoPerson(
        writtenName: review.row.name,
        aliases: _aliases,
        customers: _people,
      );
      review.customer = match.customer;
      review.candidates = match.candidates;
    }
    setState(() {
      _reviews = reviews;
      _previewStale = false;
      _error = null;
    });
    await _ensureLedgers(
      reviews.where((r) => r.resolved).map((r) => r.ledgerKey),
    );
  }

  /// Set a row's person by hand (candidate chip, picker, or new
  /// quick khata): the typed name is remembered as an alias on
  /// Confirm for a picked person, and the ledger loads before
  /// Confirm can proceed.
  Future<void> _setPerson(
    KhataBatchRowReview review,
    CustomerModel picked, {
    bool createQuick = false,
  }) async {
    setState(() {
      review.customer = picked;
      review.candidates = const [];
      review.createQuick = createQuick;
      review.personChangedByHand = !createQuick;
    });
    await _ensureLedgers([review.ledgerKey]);
  }

  Future<void> _pickPerson(KhataBatchRowReview review) async {
    final picked = await showModalBottomSheet<CustomerModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => ThemedSheetSurface(
        topRadius: 24,
        child: KhataPersonPicker(
          customers: _people,
          knownCustomer: null,
          current: review.customer,
        ),
      ),
    );
    if (picked != null && mounted) {
      await _setPerson(review, picked);
    }
  }

  String? get _blocked {
    if (_loadError != null) return _loadError;
    if (_ledgerError != null) return _ledgerError;
    if (_previewStale) {
      return 'Text changed — tap Preview again before adding.';
    }
    return khataBatchNeedsReview(
      reviews: _reviews ?? const [],
      peopleReady: _peopleLoaded && !_ledgersLoading,
      wasoolChannel: _wasoolChannel,
      wasoolOnlineMethod: _wasoolOnlineMethod,
      wasoolFor: _wasoolFor,
    );
  }

  List<KhataBatchRowReview> get _included => (_reviews ?? const [])
      .where((r) => r.included && r.row.isValid)
      .toList();

  bool get _hasIncludedWasool => _included.any((r) => r.row.isWasool);

  bool get _hasBackdatedWasool {
    final today = DateTime.now();
    return _included.any((r) => r.row.isWasool && r.row.isBackdated(today));
  }

  Future<void> _confirm() async {
    final blocked = _blocked;
    if (blocked != null) {
      setState(() => _error = blocked);
      return;
    }
    // Capture the service before the first await.
    final svc = context.read<FirebaseService>();
    // Teach the aliases: every person picked by hand is remembered
    // under the typed name, so next time it resolves on its own.
    // An auto-match and a new quick khata never record.
    final corrections = BrainCorrections();
    for (final review in _included) {
      if (review.personChangedByHand &&
          !review.createQuick &&
          review.customer != null) {
        await corrections.recordAlias(
          wrongName: review.row.name,
          entityId: review.customer!.dbKey,
          entityName: review.customer!.name,
        );
      }
    }
    if (!mounted) return;
    final items = _included;
    for (final review in items) {
      review.entryKey ??= newKhataEntryKey();
    }
    // One running balance per person, chained as lines land, in
    // paste order. Captured by the save closure so a Retry resumes
    // the chain instead of restarting it.
    final balances = <String, double>{
      for (final review in items)
        review.ledgerKey:
            _ledgers[review.ledgerKey]?.balance ?? review.customer!.balance,
    };
    final totals = khataBatchTotals(_reviews!);
    final errorRows =
        _reviews!.where((r) => !r.row.isValid).toList();
    final channel = _wasoolChannel;
    final onlineMethod = _wasoolOnlineMethod;
    final wasoolFor = _wasoolFor;
    final today = DateTime.now();
    final peopleWord = totals.peopleCount == 1 ? 'person' : 'people';
    final entryWord = items.length == 1 ? 'entry' : 'entries';
    final errorNote = errorRows.isEmpty
        ? ''
        : ' (${errorRows.length} '
            '${errorRows.length == 1 ? 'line' : 'lines'} with errors '
            '${errorRows.length == 1 ? 'was' : 'were'} not added)';
    // The .144 close discipline: pop at once, save after the
    // dismiss, report on the caller's screen. Retry re-runs this
    // closure: landed lines are skipped, pending/failed lines
    // re-send with the same entry keys, so a retry can never
    // double-write a line.
    await completeSheetSave<int>(
      sheetContext: context,
      screenContext: widget.screenContext,
      // A batch is many verified writes; bound the whole save by
      // its size instead of the single-entry 25s.
      timeout: Duration(seconds: 25 + 10 * items.length),
      savingMessage: 'Saving khata entries…',
      savedMessage:
          'Batch khata saved — ${items.length} $entryWord across '
          '${totals.peopleCount} $peopleWord$errorNote',
      failedMessage: 'Batch khata save failed',
      save: () async {
        var landed = 0;
        var pending = 0;
        PendingWrite? firstPending;
        final failures = <String>[];
        for (final review in items) {
          if (review.outcome == KhataBatchRowOutcome.landed) {
            landed++;
            continue;
          }
          final row = review.row;
          final isWasool = row.isWasool;
          // Udhaar: goods on credit — the 'Khata (Udhaar)' method
          // moves no drawer cash. Wasool: the batch selector's
          // channel, never a silent Cash.
          final method = !isWasool
              ? 'Khata (Udhaar)'
              : (channel == 'cash' ? 'Cash' : onlineMethod!);
          final bookDate = row.bookDate(today);
          final isToday = bookDate.year == today.year &&
              bookDate.month == today.month &&
              bookDate.day == today.day;
          try {
            if (!isWasool && _countInSale) {
              // Count in sale (v2.7.208): the udhaar line creates
              // its khata bill (general items, entry date) plus
              // the sale-linked ledger leg — one debt, counted
              // once in that day's sale. Same minted-once key, so
              // a retry resolves to the same bill.
              final result = await svc.recordBatchKhataUdhaarBill(
                customerId: review.ledgerKey,
                customerName: review.ledgerName,
                amount: row.absAmount,
                timestampIso: isToday
                    ? DateTime.now().toIso8601String()
                    : DateTime(bookDate.year, bookDate.month,
                            bookDate.day, 12)
                        .toIso8601String(),
                entryKey: review.entryKey!,
                createLedgerEntry: true,
                note: row.note.isEmpty ? null : row.note,
              );
              if (result.khataError != null) {
                throw Exception(result.khataError);
              }
              balances[review.ledgerKey] =
                  balances[review.ledgerKey]! + row.absAmount;
              if (result.khataPending) {
                review.outcome = KhataBatchRowOutcome.pending;
                firstPending ??= result.khataPendingItem;
                pending++;
              } else {
                review.outcome = KhataBatchRowOutcome.landed;
                review.failureReason = null;
                landed++;
              }
              continue;
            }
            balances[review.ledgerKey] =
                await svc.recordKhataTransaction(
              customerId: review.ledgerKey,
              customerName: review.ledgerName,
              currentBalance: balances[review.ledgerKey]!,
              amount: row.absAmount,
              type: row.type,
              paymentMethod: method,
              notes: row.note.isEmpty
                  ? 'Batch khata paste'
                  : 'Batch khata paste: ${row.note}',
              // Today stamps now; a backdated line stamps noon on
              // its date (the service's convention), so the entry
              // belongs to that day in Daily Cash.
              entryDate: isToday ? null : bookDate,
              // 'today' = credit given on the entry's own date;
              // 'older' = previous credit, to saved cash. The
              // read side keys both off the entry timestamp, so a
              // backdated wasool lands in its own day either way.
              wasoolFor: isWasool ? wasoolFor : null,
              entryKey: review.entryKey,
            );
            review.outcome = KhataBatchRowOutcome.landed;
            review.failureReason = null;
            landed++;
          } on KhataWritePendingException catch (e) {
            // No connection for this line: queued durably in the
            // outbox with the same key — keep going with the rest
            // of the batch instead of aborting it. The balance
            // chain does not advance for a line that did not land.
            review.outcome = KhataBatchRowOutcome.pending;
            firstPending ??= e.item;
            pending++;
          } on SaleWritePendingException catch (e) {
            // Count-in-sale bill queued offline with the same
            // deterministic id — pending, never reported saved.
            review.outcome = KhataBatchRowOutcome.pending;
            firstPending ??= e.item;
            pending++;
          } catch (e) {
            review.outcome = KhataBatchRowOutcome.failed;
            review.failureReason = _plainError(e);
            failures.add(
              'line ${row.lineNumber} (${review.ledgerName}): '
              '${review.failureReason}',
            );
          }
        }
        if (failures.isNotEmpty) {
          throw Exception(
            '$landed of ${items.length} added'
            '${pending > 0 ? ', $pending pending' : ''}. '
            'Not added — ${failures.join('; ')}. '
            'Tap Retry to send the rest; added lines will not repeat.',
          );
        }
        if (firstPending != null) {
          throw KhataWritePendingException(
            firstPending,
            note: '$landed of ${items.length} added; $pending '
                'pending — will send when back online. Pending '
                'lines already count in balances, marked Pending.',
          );
        }
        return items.length;
      },
    );
  }

  String _plainError(Object e) {
    final text = e.toString();
    return text.startsWith('Exception: ')
        ? text.substring('Exception: '.length)
        : text;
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

  /// "Count in sale" toggle (v2.7.208, default on): udhaar lines
  /// also create a khata bill on their entry date.
  Widget _countInSaleCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Count in sale',
                  style: TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  _countInSale
                      ? 'Each udhaar line also makes a khata bill on '
                          'its date, so it counts in that day\'s sale.'
                      : 'Udhaar lines write to the khata only — '
                          'nothing enters the sale figure.',
                  style: const TextStyle(
                      color: GraphiteTheme.slate, fontSize: 12),
                ),
              ],
            ),
          ),
          Switch(
            value: _countInSale,
            activeTrackColor: AppTheme.successGreen,
            onChanged: (value) => setState(() => _countInSale = value),
          ),
        ],
      ),
    );
  }

  /// One-time repair card (v2.7.208): past batch udhaar still
  /// missing its bill, listed for one Confirm. Hidden while the
  /// scan runs and once nothing remains; dismissible.
  Widget _repairCard() {
    if (_repairError != null) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: GraphiteTheme.cardSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: GraphiteTheme.errorRed.withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _repairError!,
                style: const TextStyle(
                    color: GraphiteTheme.errorRed, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: _loadRepairCandidates,
              child: const Text('Retry'),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.xmark,
                  color: GraphiteTheme.slate, size: 18),
              onPressed: () => setState(() => _repairDismissed = true),
            ),
          ],
        ),
      );
    }
    final candidates = _repairCandidates;
    if (candidates == null || candidates.isEmpty) {
      return const SizedBox.shrink();
    }
    final totals = batchSaleRepairTotalsByDay(candidates);
    final days = totals.keys.toList()..sort();
    String dayLabel(String day) {
      final parsed = DateTime.tryParse(day);
      return parsed == null ? day : AppDateUtils.formatDate(parsed);
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.warningOrange.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppTheme.warningOrange.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Past batch udhaar not in sale yet',
                  style: TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(CupertinoIcons.xmark,
                    color: GraphiteTheme.slate, size: 18),
                onPressed: () =>
                    setState(() => _repairDismissed = true),
              ),
            ],
          ),
          const Text(
            'These udhaar entries are already on the khata, but no '
            'bill was made, so the sale figure missed them. Confirm '
            'creates the missing bills only — no entry is written '
            'again, no balance moves.',
            style: TextStyle(color: GraphiteTheme.slate, fontSize: 12),
          ),
          const SizedBox(height: 8),
          for (final candidate in candidates)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      candidate.customerName,
                      style: const TextStyle(
                          color: GraphiteTheme.ink, fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    AppDateUtils.formatDate(
                      DateTime.tryParse(candidate.entry.timestamp) ??
                          DateTime.now(),
                    ),
                    style: const TextStyle(
                        color: GraphiteTheme.slate, fontSize: 12),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    AppDateUtils.formatCurrency(candidate.amount),
                    style: const TextStyle(
                      color: GraphiteTheme.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Text(
            [
              for (final day in days)
                '${dayLabel(day)} sale +'
                    '${AppDateUtils.formatCurrency(totals[day]!)}',
            ].join('  ·  '),
            style: const TextStyle(
              color: AppTheme.warningOrange,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.successGreen,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _confirmRepair,
              child: const Text(
                'Count these in sale',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The one wasool selector pair for the batch: Cash/Online (+
  /// online method) and today's/older credit, both unpicked until
  /// the shopkeeper chooses.
  Widget _wasoolSelectorCard() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Wasool lines',
            style: TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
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
                  selected: _wasoolChannel == 'cash',
                  selectedColor: AppTheme.successGreen,
                  onTap: () => setState(() => _wasoolChannel = 'cash'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _toggle(
                  label: 'Online',
                  selected: _wasoolChannel == 'online',
                  selectedColor: AppTheme.successGreen,
                  onTap: () => setState(() => _wasoolChannel = 'online'),
                ),
              ),
            ],
          ),
          if (_wasoolChannel == 'online') ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _wasoolOnlineMethod,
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
                    value: 'Bank Transfer', child: Text('Bank Transfer')),
                DropdownMenuItem(value: 'JazzCash', child: Text('JazzCash')),
                DropdownMenuItem(
                    value: 'EasyPaisa', child: Text('EasyPaisa')),
                DropdownMenuItem(value: 'Card', child: Text('Card')),
              ],
              onChanged: (val) =>
                  setState(() => _wasoolOnlineMethod = val),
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
                  selected: _wasoolFor == 'today',
                  selectedColor: AppTheme.successGreen,
                  onTap: () => setState(() => _wasoolFor = 'today'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _toggle(
                  label: 'Older credit',
                  selected: _wasoolFor == 'older',
                  selectedColor: AppTheme.successGreen,
                  onTap: () => setState(() => _wasoolFor = 'older'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _hasBackdatedWasool
                ? 'For a backdated wasool, "today\'s credit" means '
                    'credit given on that entry\'s date. Older credit '
                    'goes to saved cash, never the drawer.'
                : 'Today\'s credit counts in today\'s sale. Older '
                    'credit goes to saved cash, never the drawer.',
            style: const TextStyle(color: GraphiteTheme.slate, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _errorRowCard(KhataBatchRowReview review) {
    final row = review.row;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: GraphiteTheme.errorRed.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Line ${row.lineNumber}: ${row.rawLine.trim()}',
            style: const TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${row.error} This line will not be added.',
            style: const TextStyle(color: GraphiteTheme.errorRed, fontSize: 12),
          ),
        ],
      ),
    );
  }

  /// One preview row. [balanceBefore] is the person's running
  /// balance before this row (paste order), null while the ledger
  /// is still loading or the row is excluded/unresolved.
  Widget _rowCard(KhataBatchRowReview review, double? balanceBefore) {
    final row = review.row;
    if (!row.isValid) return _errorRowCard(review);
    final today = DateTime.now();
    final isWasool = row.isWasool;
    final backdated = row.isBackdated(today);
    final customer = review.customer;
    final dimmed = !review.included;
    return Opacity(
      opacity: dimmed ? 0.55 : 1,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: GraphiteTheme.cardSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: customer == null && review.included
                ? AppTheme.warningOrange.withValues(alpha: 0.5)
                : GraphiteTheme.cardBorder,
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
                    color: (isWasool
                            ? AppTheme.successGreen
                            : GraphiteTheme.errorRed)
                        .withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    isWasool ? 'Wasool' : 'Udhaar',
                    style: TextStyle(
                      color: isWasool
                          ? AppTheme.successGreen
                          : GraphiteTheme.errorRed,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppDateUtils.formatCurrency(row.absAmount),
                    style: const TextStyle(
                      color: GraphiteTheme.ink,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    review.included = !review.included;
                    _recomputeDuplicates();
                  }),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: review.included
                          ? GraphiteTheme.errorRed.withValues(alpha: 0.12)
                          : AppTheme.successGreen.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: review.included
                            ? GraphiteTheme.errorRed.withValues(alpha: 0.4)
                            : AppTheme.successGreen,
                      ),
                    ),
                    child: Text(
                      review.included ? 'Remove' : 'Removed — tap to keep',
                      style: TextStyle(
                        color: review.included
                            ? GraphiteTheme.errorRed
                            : AppTheme.successGreen,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _pickPerson(review),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: customer == null
                        ? AppTheme.warningOrange.withValues(alpha: 0.15)
                        : GraphiteTheme.platinumFaint,
                    child: Icon(
                      customer == null
                          ? CupertinoIcons.question
                          : CupertinoIcons.person_fill,
                      color: customer == null
                          ? AppTheme.warningOrange
                          : GraphiteTheme.platinum,
                      size: 14,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          customer == null
                              ? 'Who is "${row.name}"?'
                              : customer.name,
                          style: TextStyle(
                            color: customer == null
                                ? AppTheme.warningOrange
                                : GraphiteTheme.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (customer != null &&
                            row.name.trim().toLowerCase() !=
                                customer.name.trim().toLowerCase())
                          Text(
                            'Typed: "${row.name}"',
                            style: const TextStyle(
                              color: GraphiteTheme.slate,
                              fontSize: 12,
                            ),
                          ),
                        if (customer != null &&
                            QuickKhata.isQuickKey(customer.dbKey))
                          Text(
                            review.createQuick
                                ? 'New quick khata — name only, no customer record'
                                : 'Quick khata',
                            style: const TextStyle(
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
            if (customer == null && review.included) ...[
              if (review.candidates.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final candidate in review.candidates)
                      GestureDetector(
                        onTap: () => _setPerson(review, candidate),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color:
                                AppTheme.successGreen.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(20),
                            border:
                                Border.all(color: AppTheme.successGreen),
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
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GraphiteTheme.platinum,
                        side:
                            const BorderSide(color: GraphiteTheme.cardBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => _pickPerson(review),
                      child: const Text('Pick person'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryTeal,
                        side: BorderSide(
                          color: AppTheme.primaryTeal.withValues(alpha: 0.5),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => _setPerson(
                        review,
                        QuickKhata.asCustomer(
                          key: QuickKhata.keyForName(row.name),
                          displayName: QuickKhata.normalizeName(row.name),
                        ),
                        createQuick: true,
                      ),
                      child: Text(
                        'New quick khata "${QuickKhata.normalizeName(row.name)}"',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  row.date == null
                      ? 'Today'
                      : AppDateUtils.formatDate(row.date!),
                  style: TextStyle(
                    color: backdated
                        ? AppTheme.warningOrange
                        : GraphiteTheme.slate,
                    fontSize: 13,
                    fontWeight:
                        backdated ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                if (backdated) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.warningOrange.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Backdated',
                      style: TextStyle(
                        color: AppTheme.warningOrange,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Text(
                  'Line ${row.lineNumber}',
                  style: const TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            if (row.note.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                row.note,
                style:
                    const TextStyle(color: GraphiteTheme.ink, fontSize: 13),
              ),
            ],
            if (balanceBefore != null) ...[
              const SizedBox(height: 4),
              Text(
                'Balance ${AppDateUtils.formatCurrency(balanceBefore)} → '
                '${AppDateUtils.formatCurrency(balanceBefore + review.balanceDelta)}',
                style:
                    const TextStyle(color: GraphiteTheme.slate, fontSize: 12),
              ),
            ],
            if (review.duplicate != null && review.included) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.warningOrange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  review.duplicateInBatch
                      ? 'Possible duplicate — same as an earlier line '
                          'in this paste. Keep it only if it is a '
                          'separate entry, or tap Remove.'
                      : 'Possible duplicate — '
                          '${AppDateUtils.formatCurrency(review.duplicate!.amount)} '
                          '${isWasool ? 'wasool' : 'udhaar'} already on '
                          'this khata on '
                          '${AppDateUtils.formatDate(review.duplicate!.date)}. '
                          'Keep it only if it is a separate entry, or '
                          'tap Remove.',
                  style: const TextStyle(
                    color: AppTheme.warningOrange,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final blocked = _blocked;
    final reviews = _reviews;
    final totals = khataBatchTotals(reviews ?? const []);
    final errorRows =
        reviews?.where((r) => !r.row.isValid).toList() ?? const [];
    // Running balance before each row, paste order, included rows
    // only — the per-row balance effect on the card.
    final balanceBefore = <KhataBatchRowReview, double?>{};
    if (reviews != null) {
      final running = <String, double>{};
      for (final review in reviews) {
        if (!review.included || !review.row.isValid || !review.resolved) {
          balanceBefore[review] = null;
          continue;
        }
        final ledger = _ledgers[review.ledgerKey];
        if (ledger == null && !running.containsKey(review.ledgerKey)) {
          balanceBefore[review] = null;
          continue;
        }
        final before =
            running[review.ledgerKey] ?? ledger!.balance;
        balanceBefore[review] = before;
        running[review.ledgerKey] = before + review.balanceDelta;
      }
    }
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
                    'Batch khata paste',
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
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              keyboardDismissBehavior:
                  ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'One entry per line: Name, Amount — positive is '
                    'udhaar given, negative is wasool received. Add a '
                    'date and note if needed: Name, Amount, Date, '
                    'Note (date as DD-MM-YYYY; no date means today). '
                    'Nothing is written until you Confirm.',
                    style:
                        TextStyle(color: GraphiteTheme.slate, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Udhaar lines are goods on credit — no cash moves. '
                    'Cash loans still go in one by one.',
                    style:
                        TextStyle(color: GraphiteTheme.slate, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (!_repairDismissed) _repairCard(),
                  _countInSaleCard(),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pasteCtrl,
                    keyboardType: TextInputType.multiline,
                    minLines: 6,
                    maxLines: 10,
                    onChanged: (_) {
                      if (_reviews != null && !_previewStale) {
                        setState(() => _previewStale = true);
                      }
                    },
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      labelText: 'Paste khata lines',
                      hintText: 'Shoaib, 500, 11-12-2026, atta\n'
                          'MQ, -200\n'
                          'Mamu, 160',
                      prefixIcon:
                          const Icon(CupertinoIcons.doc_on_clipboard),
                      filled: true,
                      fillColor: GraphiteTheme.inputFill,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: GraphiteTheme.cardBorder),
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
                      onPressed: _peopleLoaded ? _preview : null,
                    ),
                  ),
                  if (!_peopleLoaded && _loadError == null) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Loading customers…',
                      style:
                          TextStyle(color: GraphiteTheme.slate, fontSize: 12),
                    ),
                  ],
                  if (_previewStale) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Text changed — tap Preview again before adding.',
                      style: TextStyle(
                        color: AppTheme.warningOrange,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (_loadError != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _loadError!,
                            style: const TextStyle(
                              color: GraphiteTheme.errorRed,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _loadPeople,
                          child: const Text(
                            'Retry',
                            style: TextStyle(
                              color: GraphiteTheme.platinum,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_ledgerError != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _ledgerError!,
                            style: const TextStyle(
                              color: GraphiteTheme.errorRed,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _ensureLedgers(
                            (_reviews ?? const [])
                                .where((r) => r.resolved)
                                .map((r) => r.ledgerKey),
                          ),
                          child: const Text(
                            'Retry',
                            style: TextStyle(
                              color: GraphiteTheme.platinum,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (reviews != null) ...[
                    const SizedBox(height: 16),
                    if (reviews.isEmpty)
                      const Text(
                        'No lines found — paste at least one line.',
                        style: TextStyle(
                          color: GraphiteTheme.errorRed,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    else ...[
                      if (_hasIncludedWasool) _wasoolSelectorCard(),
                      ...reviews.map(
                        (review) => _rowCard(review, balanceBefore[review]),
                      ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: GraphiteTheme.cardSurface,
                          borderRadius: BorderRadius.circular(12),
                          border:
                              Border.all(color: GraphiteTheme.cardBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Udhaar out '
                              '${AppDateUtils.formatCurrency(totals.udhaarTotal)}'
                              '  ·  Wasool in '
                              '${AppDateUtils.formatCurrency(totals.wasoolTotal)}',
                              style: const TextStyle(
                                color: GraphiteTheme.ink,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${totals.entryCount} '
                              '${totals.entryCount == 1 ? 'entry' : 'entries'}'
                              ' across ${totals.peopleCount} '
                              '${totals.peopleCount == 1 ? 'person' : 'people'}',
                              style: const TextStyle(
                                color: GraphiteTheme.slate,
                                fontSize: 13,
                              ),
                            ),
                            if (errorRows.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '${errorRows.length} '
                                  '${errorRows.length == 1 ? 'line has' : 'lines have'}'
                                  ' errors and will not be added: '
                                  '${errorRows.map((r) => 'line ${r.row.lineNumber}').join(', ')}.',
                                  style: const TextStyle(
                                    color: AppTheme.warningOrange,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: GraphiteTheme.errorRed,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  if (blocked != null &&
                      _loadError == null &&
                      _ledgerError == null) ...[
                    const SizedBox(height: 10),
                    Text(
                      blocked,
                      style: const TextStyle(
                        color: AppTheme.warningOrange,
                        fontSize: 13,
                      ),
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
                        totals.entryCount == 0
                            ? 'Add entries'
                            : 'Add ${totals.entryCount} '
                                '${totals.entryCount == 1 ? 'entry' : 'entries'}'
                                ' across ${totals.peopleCount} '
                                '${totals.peopleCount == 1 ? 'person' : 'people'}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text(
                        'Cancel — add nothing',
                        style: TextStyle(color: GraphiteTheme.slate),
                      ),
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

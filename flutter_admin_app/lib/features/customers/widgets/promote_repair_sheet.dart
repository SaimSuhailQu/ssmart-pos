import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Repair sheet for the 2026-12-11 promote disaster (v2.7.168).
///
/// On 2026-12-11 the user promoted four quick ledgers to full
/// customers (Waleed, Naji, Ramzan, Imam) and each promote copied
/// other customers' whole ledgers under the new customer key, then
/// deleted the real ledger. This sheet is the deliberate, user-triggered
/// cleanup for that incident only:
///
/// 1. It first runs a dry-run plan ([FirebaseService.planPromoteRepair])
///    and shows, per victim, what would be deleted (nested wrong copies
///    + junk tombstones) and what would be kept (real entries added
///    after the promote, if any).
/// 2. "Clean up the wrong copies" runs the cleanup after a confirm
///    dialog. It deletes ONLY the wrong copies and junk markers, leaves
///    the four customer records in place, and every delete is
///    server-verified before it is reported cleaned.
/// 3. It does NOT restore the victims' original entries — those are gone
///    from the server and come back only through
///    [FirebaseService.restoreKhataEntries] with Dec 8 backup / paper
///    book data. The sheet says that plainly so the cleanup is never
///    mistaken for a recovery.
///
/// The sheet never runs anything on open and never runs on launch.
class PromoteRepairSheet extends StatefulWidget {
  const PromoteRepairSheet({super.key});

  @override
  State<PromoteRepairSheet> createState() => _PromoteRepairSheetState();
}

class _PromoteRepairSheetState extends State<PromoteRepairSheet> {
  List<PromoteRepairPlan>? _plans;
  List<PromoteRepairOutcome>? _outcomes;
  String? _loadError;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _loadPlan();
  }

  Future<void> _loadPlan() async {
    // Capture the service before the first await: context reads after
    // an await are unsafe once the widget may be gone.
    final svc = context.read<FirebaseService>();
    try {
      final plans = await svc.planPromoteRepair();
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = 'Could not check the ledgers — $e');
    }
  }

  Future<void> _runCleanup() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Clean up the wrong copies?'),
        content: const Text(
          'This deletes only the wrong copies and junk markers for the '
          'four customers. Their customer records stay, and their '
          'original entries are NOT restored by this — those come back '
          'from the Dec 8 backup or the paper book afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Go back'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Clean up'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final svc = context.read<FirebaseService>();
    setState(() => _running = true);
    try {
      final outcomes = await svc.executePromoteRepair();
      if (!mounted) return;
      setState(() {
        _outcomes = outcomes;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _loadError = 'The cleanup failed — $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plans = _plans;
    final outcomes = _outcomes;
    final totalGarbage =
        plans?.fold<int>(0, (n, p) => n + p.garbageChildKeys.length) ?? 0;
    final totalJunk =
        plans?.fold<int>(0, (n, p) => n + p.junkTombstoneKeys.length) ?? 0;
    final anyUnsafe =
        plans?.any((p) => !p.isSafeToExecute) ?? false;
    final anyWork = plans?.any((p) => p.hasWork) ?? false;
    return Container(
      decoration: const BoxDecoration(
        color: GraphiteTheme.graphiteDeep,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: GraphiteTheme.slateDim.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Repair promoted ledgers',
              style: TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'On Dec 11, making Waleed, Naji, Ramzan and Imam full '
              'customers copied other people\'s ledgers under their names '
              'instead of moving their own entries. This cleanup deletes '
              'only those wrong copies and the junk markers left behind. '
              'Their original entries are still missing afterwards — they '
              'come back from the Dec 8 backup or the paper book, not '
              'from this cleanup.',
              style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (_loadError != null)
              Text(
                _loadError!,
                style: const TextStyle(color: GraphiteTheme.errorRed),
              ),
            if (plans == null && _loadError == null)
              const Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Checking the four ledgers…',
                    style: TextStyle(color: GraphiteTheme.slate),
                  ),
                ],
              ),
            if (outcomes != null) ...[
              for (final outcome in outcomes)
                _outcomeRow(outcome),
              const SizedBox(height: 12),
              const Text(
                'If a customer still shows 0, that is expected until '
                'their original entries are restored from the backup or '
                'the paper book.',
                style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
              ),
            ] else if (plans != null) ...[
              for (final plan in plans) _planRow(plan),
              const SizedBox(height: 12),
              Text(
                'Total to delete: $totalGarbage wrong '
                '${totalGarbage == 1 ? 'copy' : 'copies'} and $totalJunk '
                'junk ${totalJunk == 1 ? 'marker' : 'markers'}.',
                style: const TextStyle(
                  color: GraphiteTheme.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (anyUnsafe)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'One ledger holds rows that are neither real entries '
                    'nor wrong copies — cleanup is blocked for that '
                    'customer until someone looks at it.',
                    style: TextStyle(color: GraphiteTheme.errorRed),
                  ),
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.black,
                  ),
                  icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                  label: const Text(
                    'Clean up the wrong copies',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: (!anyWork || anyUnsafe || _running)
                      ? null
                      : _runCleanup,
                ),
              ),
              if (!anyWork)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Nothing to clean — no wrong copies were found.',
                    style: TextStyle(color: GraphiteTheme.slate),
                  ),
                ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _planRow(PromoteRepairPlan plan) {
    final victim = plan.victim;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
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
            victim.displayName,
            style: const TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${plan.garbageChildKeys.length} wrong '
            '${plan.garbageChildKeys.length == 1 ? 'copy' : 'copies'} to delete'
            ' · ${plan.junkTombstoneKeys.length} junk '
            '${plan.junkTombstoneKeys.length == 1 ? 'marker' : 'markers'}'
            ' · ${plan.keptEntryKeys.length} real '
            '${plan.keptEntryKeys.length == 1 ? 'entry' : 'entries'} kept',
            style: const TextStyle(color: GraphiteTheme.slate, fontSize: 13),
          ),
          if (!plan.isSafeToExecute)
            Text(
              'Needs review: ${plan.unclassifiableChildKeys.length} row(s) '
              'that are neither a real entry nor a wrong copy.',
              style: const TextStyle(color: GraphiteTheme.errorRed),
            ),
        ],
      ),
    );
  }

  Widget _outcomeRow(PromoteRepairOutcome outcome) {
    final cleaned =
        outcome.status == PromoteRepairStatus.cleaned ||
            outcome.status == PromoteRepairStatus.alreadyClean;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                cleaned
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.exclamationmark_circle_fill,
                color: cleaned
                    ? GraphiteTheme.success
                    : GraphiteTheme.errorRed,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                outcome.victim.displayName,
                style: const TextStyle(
                  color: GraphiteTheme.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            outcome.detail,
            style: const TextStyle(color: GraphiteTheme.slate, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

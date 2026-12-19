import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/backup_history.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';
import 'package:ssmart_pos_admin/core/utils/promote_restore.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';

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
/// 3. After a victim's cleanup succeeds, "Restore entries" brings
///    their original entries back (v2.7.176): pick a Drive backup
///    (the Dec 8 file by default), see the entries it holds for that
///    victim plus the paper-book rows as a read-only preview, and
///    confirm. Nothing is written until Confirm. Restore refuses when
///    the victim has no customer record — that is the Waleed/Naji/Imam
///    situation, out of scope here.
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

  /// Restore flow (v2.7.176): per victim, after that victim's
  /// cleanup succeeds. [_restorePreview] rows are built once and kept
  /// in state — the paper rows' minted keys must survive a retry
  /// unchanged, so the preview is never rebuilt mid-flow.
  PromoteVictim? _restoreVictim;
  List<DriveBackupFile>? _restoreFiles;
  DriveBackupFile? _restoreSelectedFile;
  List<RestorePreviewRow>? _restorePreview;
  RestoreKhataEntriesResult? _restoreResult;
  String? _restoreError;
  bool _restoreBusy = false;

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
        _resetRestore();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _loadError = 'The cleanup failed — $e';
      });
    }
  }

  void _resetRestore() {
    _restoreVictim = null;
    _restoreFiles = null;
    _restoreSelectedFile = null;
    _restorePreview = null;
    _restoreResult = null;
    _restoreError = null;
    _restoreBusy = false;
  }

  /// Start the restore flow for one victim: only after that victim's
  /// cleanup succeeded, and only when their customer record exists.
  /// Loads the Drive backup list (defaulting to the Dec 8 file) and
  /// then the read-only preview. Nothing is written here.
  Future<void> _startRestore(PromoteVictim victim) async {
    final svc = context.read<FirebaseService>();
    setState(() {
      _resetRestore();
      _restoreVictim = victim;
      _restoreBusy = true;
    });
    try {
      final exists = await svc.customerRecordExists(victim.newKey);
      if (!exists) {
        if (!mounted) return;
        setState(() {
          _restoreBusy = false;
          _restoreError =
              'No customer record for ${victim.displayName} — their '
              'entries cannot be restored under a missing record. '
              'Nothing was changed.';
        });
        return;
      }
      final files = await DriveBackupService.listDriveSnapshots();
      if (!mounted) return;
      if (files.isEmpty) {
        setState(() {
          _restoreBusy = false;
          _restoreError =
              'No Drive backups were found — the Dec 8 backup is not '
              'reachable. Nothing was changed.';
        });
        return;
      }
      final preferred = files.where(
        (f) => f.name == promoteRestoreDec8BackupFileName,
      );
      setState(() {
        _restoreFiles = files;
        _restoreSelectedFile =
            preferred.isNotEmpty ? preferred.first : files.first;
      });
      await _loadRestorePreview();
    } on DriveBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreBusy = false;
        _restoreError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreBusy = false;
        _restoreError = 'Could not reach the backups — $e';
      });
    }
  }

  /// Download the selected backup and build the read-only preview:
  /// the victim's entries from the backup (original keys, tombstoned
  /// rows excluded) plus the paper-book rows (keys minted once here
  /// and kept in state, so a retry reuses them). Read-only.
  Future<void> _loadRestorePreview() async {
    final victim = _restoreVictim;
    final file = _restoreSelectedFile;
    if (victim == null || file == null) return;
    setState(() {
      _restoreBusy = true;
      _restorePreview = null;
      _restoreResult = null;
      _restoreError = null;
    });
    try {
      final snapshot =
          await DriveBackupService.downloadDriveSnapshot(file.id);
      if (!mounted) return;
      final backupRows = extractVictimBackupEntries(
        snapshotData: snapshot.data,
        victim: victim,
      );
      // Minted once, kept in state: a retry must reuse these keys.
      final paperRows = paperBookEntriesForVictim(victim);
      setState(() {
        _restorePreview = buildRestorePreview(
          backupRows: backupRows,
          paperRows: paperRows,
        );
        _restoreBusy = false;
      });
    } on DriveBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreBusy = false;
        _restoreError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreBusy = false;
        _restoreError = 'Could not read that backup — $e';
      });
    }
  }

  /// Confirm-and-restore the previewed rows through
  /// `restoreKhataEntries` (original keys, presence-checked first,
  /// server-verified per row). Then reload the plan so the shown
  /// balance is the fresh stored balance.
  Future<void> _runRestore() async {
    final victim = _restoreVictim;
    final preview = _restorePreview;
    if (victim == null || preview == null || preview.isEmpty) return;
    final total = preview.fold<double>(0, (n, r) => n + r.amount);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: Text('Restore ${preview.length} entries for '
            '${victim.displayName}?'),
        content: Text(
          'This writes the previewed rows back to '
          '${victim.displayName}\u2019s ledger — ${preview.length} rows, '
          'Rs. ${_rs(total)} in total. Rows already on the server are '
          'left untouched, never added twice.',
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
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final svc = context.read<FirebaseService>();
    setState(() => _restoreBusy = true);
    try {
      final result = await svc.restoreKhataEntries(
        customerKey: victim.newKey,
        entries: preview.map((r) => r.entry).toList(),
      );
      if (!mounted) return;
      setState(() {
        _restoreResult = result;
        _restoreBusy = false;
      });
      await _loadPlan();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreBusy = false;
        _restoreError = 'The restore failed — $e';
      });
    }
  }

  static String _rs(double amount) =>
      amount == amount.truncateToDouble()
          ? amount.toInt().toString()
          : amount.toStringAsFixed(2);

  static String _dateLabel(DateTime? date) => date == null
      ? '—'
      : '${date.day}/${date.month}/${date.year}';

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
    return ThemedSheetSurface(
      topRadius: 24,
      child: Container(
      decoration: const BoxDecoration(
        color: Colors.transparent,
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
              'After a cleanup, their original entries can be restored '
              'from the Dec 8 backup and the paper book, below.',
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
              const SizedBox(height: 16),
              const Text(
                'Restore original entries',
                style: TextStyle(
                  color: GraphiteTheme.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'After a cleanup, bring a customer\u2019s own entries '
                'back from the Dec 8 backup plus the paper book. You '
                'see every row first — nothing is written until you '
                'confirm the preview.',
                style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
              ),
              const SizedBox(height: 12),
              for (final outcome in outcomes)
                if (outcome.status == PromoteRepairStatus.cleaned ||
                    outcome.status == PromoteRepairStatus.alreadyClean)
                  _restoreVictimRow(outcome.victim),
              if (_restoreVictim != null) ...[
                const SizedBox(height: 12),
                _restorePanel(),
              ],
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
    ));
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

  /// One cleaned victim's restore entry point. The button stays
  /// usable while another victim's restore is open — tapping it
  /// switches the panel to that victim.
  Widget _restoreVictimRow(PromoteVictim victim) {
    final selected = _restoreVictim?.newKey == victim.newKey;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected
              ? AppTheme.primaryTeal
              : GraphiteTheme.cardBorder,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              victim.displayName,
              style: const TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          TextButton(
            onPressed: _restoreBusy ? null : () => _startRestore(victim),
            child: Text(selected ? 'Reload preview' : 'Restore entries'),
          ),
        ],
      ),
    );
  }

  /// The restore panel for [_restoreVictim]: backup picker, read-only
  /// preview, Confirm, and per-row outcomes. Nothing here writes
  /// until the Confirm button's dialog is accepted.
  Widget _restorePanel() {
    final victim = _restoreVictim!;
    final preview = _restorePreview;
    final result = _restoreResult;
    final total = preview?.fold<double>(0, (n, r) => n + r.amount) ?? 0;
    final storedBalance = _plans
        ?.where((p) => p.victim.newKey == victim.newKey)
        .map((p) => p.storedBalance)
        .firstOrNull;
    return Container(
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
            'Restore — ${victim.displayName}',
            style: const TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          if (_restoreError != null)
            Text(
              _restoreError!,
              style: const TextStyle(color: GraphiteTheme.errorRed),
            ),
          if (_restoreFiles != null) ...[
            DropdownButton<DriveBackupFile>(
              value: _restoreSelectedFile,
              isExpanded: true,
              dropdownColor: GraphiteTheme.cardSurface,
              style: const TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 13,
              ),
              items: _restoreFiles!
                  .map(
                    (f) => DropdownMenuItem(
                      value: f,
                      child: Text(f.name),
                    ),
                  )
                  .toList(),
              onChanged: _restoreBusy
                  ? null
                  : (f) {
                      if (f == null) return;
                      setState(() => _restoreSelectedFile = f);
                      _loadRestorePreview();
                    },
            ),
            const SizedBox(height: 8),
          ],
          if (_restoreBusy)
            const Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text(
                  'Reading the backup…',
                  style: TextStyle(color: GraphiteTheme.slate),
                ),
              ],
            ),
          if (preview != null) ...[
            if (preview.isEmpty)
              const Text(
                'This backup holds no entries for this customer, and '
                'there are no paper-book rows either. Nothing to restore.',
                style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
              )
            else ...[
              for (final row in preview) _restorePreviewRow(row),
              const SizedBox(height: 8),
              Text(
                '${preview.length} rows · Rs. ${_rs(total)} in total',
                style: const TextStyle(
                  color: GraphiteTheme.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.black,
                  ),
                  icon:
                      const Icon(CupertinoIcons.checkmark_alt_circle),
                  label: Text(
                    'Restore these ${preview.length} entries',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: _restoreBusy ? null : _runRestore,
                ),
              ),
            ],
          ],
          if (result != null) ...[
            const SizedBox(height: 12),
            for (final outcome in result.outcomes)
              _restoreOutcomeRow(outcome, preview),
            if (storedBalance != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Balance now: Rs. ${_rs(storedBalance)}',
                  style: const TextStyle(
                    color: GraphiteTheme.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _restorePreviewRow(RestorePreviewRow row) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${_dateLabel(row.date)} · '
              '${row.isLoan ? 'Udhaar' : 'Wasool'} Rs. ${_rs(row.amount)}',
              style: const TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 13,
              ),
            ),
          ),
          Text(
            row.sourceLabel,
            style: const TextStyle(
              color: GraphiteTheme.slate,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _restoreOutcomeRow(
    RestoreKhataEntryOutcome outcome,
    List<RestorePreviewRow>? preview,
  ) {
    final match = preview?.where((r) => r.key == outcome.entryKey).firstOrNull;
    final label = match == null
        ? outcome.entryKey
        : '${_dateLabel(match.date)} · '
            '${match.isLoan ? 'Udhaar' : 'Wasool'} '
            'Rs. ${_rs(match.amount)}';
    final ok = outcome.status == RestoreEntryStatus.restored ||
        outcome.status == RestoreEntryStatus.alreadyPresent;
    final statusText = switch (outcome.status) {
      RestoreEntryStatus.restored => 'Restored',
      RestoreEntryStatus.alreadyPresent => 'Already there',
      RestoreEntryStatus.refused => 'Refused',
      RestoreEntryStatus.unknown => 'Unknown — not written',
      RestoreEntryStatus.failed => 'Failed',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(
            ok
                ? CupertinoIcons.checkmark_circle_fill
                : CupertinoIcons.exclamationmark_circle_fill,
            color: ok ? GraphiteTheme.success : GraphiteTheme.errorRed,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 13,
              ),
            ),
          ),
          Text(
            statusText,
            style: TextStyle(
              color: ok ? GraphiteTheme.success : GraphiteTheme.errorRed,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

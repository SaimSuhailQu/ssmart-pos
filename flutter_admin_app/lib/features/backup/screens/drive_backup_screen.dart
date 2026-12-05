import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ssmart_pos_admin/core/backup_history.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Node keys a Drive snapshot is allowed to restore. This is the same
/// key set the backup snapshotter writes (see
/// FirebaseService.fetchBusinessDataForExport). Anything else in a
/// snapshot file is ignored on restore — a hand-edited or foreign
/// file must never be able to write to licensing, tenant, or other
/// nodes through restore.
const _restoreAllowlist = <String>{
  'sales',
  'products',
  'customers',
  'customer_khata',
  'expenses',
  'vendors',
  'purchase_orders',
  'daily_closings',
  'items_to_bring',
  'daily_cash_adjustments',
  'deleted_customers',
  'deleted_khata_entries',
};

/// Cloud backup: a versioned snapshot of the whole shop dataset in
/// the owner's Google Drive (hidden app-only folder, shared with the
/// laptop's daily backup). Live sync already saves every entry to
/// Firebase the moment it is entered; this snapshot is what survives
/// a bad sync or a bad cloud write.
///
/// One tap, on purpose: the Drive permission needs a Google sign-in
/// prompt, which must never appear uninvited. In test mode the screen
/// explains backup is off and the button stays disabled, so demo data
/// can never land in the owner's Drive.
class DriveBackupScreen extends StatefulWidget {
  const DriveBackupScreen({super.key});

  @override
  State<DriveBackupScreen> createState() => _DriveBackupScreenState();
}

class _DriveBackupScreenState extends State<DriveBackupScreen> {
  DriveBackupStatus _status = const DriveBackupStatus();
  List<BackupHistoryEntry> _history = const [];
  bool _backingUp = false;

  /// Snapshots listed from Drive. Null means the list has never been
  /// loaded (the button below loads it on demand).
  List<DriveBackupFile>? _snapshots;
  bool _loadingSnapshots = false;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final status = await DriveBackupStatus.load();
    final history = await BackupHistoryStore.load();
    if (!mounted) return;
    setState(() {
      _status = status;
      _history = history.entries;
    });
  }

  Future<void> _backUpNow() async {
    if (_backingUp) return;
    setState(() => _backingUp = true);
    try {
      final result = await DriveBackupService.backupNow(
        context.read<FirebaseService>(),
      );
      if (!mounted) return;
      await _loadStatus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backed up to Google Drive — ${result.fileName} '
            '(${result.recordCount} records).'
            '${result.skippedSections.isEmpty ? '' : '\nSkipped: ${result.skippedSections.keys.join(', ')} — left out of this backup, see the note below.'}',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on DriveBackupException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.errorRed,
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Backup failed: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppTheme.errorRed,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  Future<void> _loadSnapshots() async {
    if (_loadingSnapshots) return;
    setState(() => _loadingSnapshots = true);
    try {
      final files = await DriveBackupService.listDriveSnapshots();
      if (!mounted) return;
      setState(() => _snapshots = files);
    } on DriveBackupException catch (e) {
      if (!mounted) return;
      _showError(e.message);
    } catch (e) {
      if (!mounted) return;
      _showError('Could not list the Drive backups: $e');
    } finally {
      if (mounted) setState(() => _loadingSnapshots = false);
    }
  }

  /// Tapping a listed snapshot downloads and validates it, then asks
  /// for confirmation before anything is written. No uncaught throws:
  /// every failure is a red snackbar.
  Future<void> _onSnapshotTap(DriveBackupFile file) async {
    if (_restoring) return;
    // Capture the services before the first await: the context must
    // not be re-read across async gaps.
    final firebaseService = context.read<FirebaseService>();
    final database = context.read<FirebaseDatabase>();
    late final ParsedBackupSnapshot snapshot;
    try {
      snapshot = await DriveBackupService.downloadDriveSnapshot(file.id);
    } on DriveBackupException catch (e) {
      if (!mounted) return;
      _showError(e.message);
      return;
    } catch (e) {
      if (!mounted) return;
      _showError('Could not download that backup: $e');
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Text(
          '${file.name}\n'
          'Saved ${_snapshotDateLabel(file)}\n'
          '${snapshot.recordCount} records'
          '${snapshot.trigger == null ? '' : ' • ${_triggerLabel(snapshot.trigger!)}'}'
          '${snapshot.skippedSections.isEmpty ? '' : '\n\nThis backup is missing: ${snapshot.skippedSections.keys.join(', ')}. Restoring leaves the current data in those sections untouched.'}\n\n'
          'This replaces your current shop data — sales, customers, '
          'khata and everything else — with this snapshot. A safety '
          'copy of the current data is saved on this phone first, and '
          'a safety backup is saved to Drive too, so this restore can '
          'itself be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.errorRed,
            ),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _performRestore(firebaseService, database, snapshot, file);
  }

  /// Safety order (Phase 4): the snapshot is validated first
  /// (schema version + non-empty core tables — a refused file never
  /// reaches a write), then a local pre-restore safety snapshot of
  /// the CURRENT data is saved on this phone, then the Drive safety
  /// backup. The restore aborts if any of those steps fails, with
  /// live data untouched. Only then is each allowlisted node written
  /// to the REAL namespace, and the service rebinds so every
  /// collection re-reads the restored data. A failure part-way
  /// through the writes is reported honestly: the safety snapshots
  /// saved just before are the way back. Sections the snapshot
  /// never read (its manifest flag) are never written: live data in
  /// those sections stays exactly as it is.
  Future<void> _performRestore(
    FirebaseService firebaseService,
    FirebaseDatabase database,
    ParsedBackupSnapshot snapshot,
    DriveBackupFile file,
  ) async {
    if (_restoring) return;
    setState(() => _restoring = true);
    try {
      try {
        validateRestoreSnapshot(snapshot);
      } on DriveBackupException catch (e) {
        if (!mounted) return;
        _showError(
          'Restore refused: ${e.message} Nothing was changed.',
        );
        return;
      }
      try {
        await DriveBackupService.savePreRestoreSafetySnapshot(
          firebaseService,
        );
      } catch (e) {
        if (!mounted) return;
        _showError(
          'Restore cancelled: a safety copy of the current data '
          'could not be saved ($e). Nothing was changed.',
        );
        return;
      }
      try {
        await DriveBackupService.backupNow(firebaseService);
      } on DriveBackupException catch (e) {
        if (!mounted) return;
        _showError(
          'Restore cancelled: the safety backup could not be saved '
          '(${e.message}). Nothing was changed.',
        );
        return;
      }
      final plan = restorePlan(
        snapshot.data,
        _restoreAllowlist,
        snapshot.skippedSections,
      );
      final totalSections = plan.length;
      var wroteSections = 0;
      try {
        for (final entry in plan) {
          final path = FirebasePaths.inNamespace(entry.key, false);
          await database.ref(path).set(entry.value);
          wroteSections++;
        }
      } catch (e) {
        if (!mounted) return;
        _showError(
          'Restore stopped after $wroteSections of $totalSections '
          'sections. A safety copy was saved on this phone and a '
          'safety backup was saved to Drive just before this restore '
          '— restore that Drive file to get your previous data back.',
        );
        return;
      }
      firebaseService.rebindToCurrentNamespace();
      if (!mounted) return;
      await _loadStatus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${snapshot.recordCount} records from ${file.name}.'
            '${snapshot.skippedSections.isEmpty ? '' : ' The ${snapshot.skippedSections.keys.join(', ')} section was missing from this backup and was left untouched.'}',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _showError('Restore failed: $e');
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  String _triggerLabel(String trigger) => switch (trigger) {
        'sale' => 'After sale',
        'nightly' => 'Daily',
        'closing' => 'Daily closing',
        _ => 'Manual',
      };

  String _snapshotDateLabel(DriveBackupFile file) {
    final parsed = DateTime.tryParse(file.createdTime);
    if (parsed == null) return file.createdTime;
    return _formatDateTime(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final inDemo = DemoMode.isDemo;
    final last = _status.lastSuccess;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cloud Backup (Google Drive)'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Every entry you make already saves to the cloud straight '
              'away. This is the extra safety copy: one snapshot of all '
              'your shop data — sales, products, customers, khata, '
              'expenses, vendors and purchase orders — saved in a '
              'hidden folder in your Google Drive that only this app '
              'can see. The laptop saves its own snapshot to the same '
              'folder every day. The newest 30 snapshots are kept.',
              style: AppTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            Text(
              last == null
                  ? 'Last phone backup: never'
                  : 'Last phone backup: ${_formatDateTime(last)}'
                      '${_status.lastFileName == null ? '' : '\n${_status.lastFileName}'}',
              style: AppTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            if (inDemo)
              Text(
                'Test mode is on. Drive backup is off while test mode '
                'is on, so demo data never lands in your Drive. Exit '
                'test mode to back up your real data.',
                style: AppTheme.bodyMedium,
              ),
            if (inDemo) const SizedBox(height: 20),
            ElevatedButton(
              onPressed: (_backingUp || inDemo) ? null : _backUpNow,
              child: _backingUp
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Text('Backing up…'),
                      ],
                    )
                  : const Text('Back up now'),
            ),
            if (_status.lastSkippedSections.isNotEmpty) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color:
                      AppTheme.warningOrange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color:
                        AppTheme.warningOrange.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry
                        in _status.lastSkippedSections.entries)
                      Text(
                        skippedSectionMessage(entry.key, entry.value),
                        style: AppTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            Text(
              'The first backup asks you to sign in with Google and '
              'allow Drive access for this app only — it cannot see any '
              'other file in your Drive. If it says the Drive API is not '
              'enabled, switch it on once in Google Cloud Console '
              '(APIs & Services > Library > Google Drive API), the same '
              'step as the laptop backup.',
              style: AppTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            Text(
              'Automatic backups run after each sale, after a Daily '
              'Closing is saved, and once a day when the app is opened, '
              'once you have backed up manually at least once. Change '
              'that in Settings.',
              style: AppTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            Text(
              'Backup history',
              style: AppTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_history.isEmpty)
              Text(
                'No backups yet.',
                style: AppTheme.bodySmall,
              ),
            for (final entry in _history) ...[
              _historyRow(entry),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 24),
            Text(
              'Restore from Drive',
              style: AppTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (inDemo)
              Text(
                'Restore only works on real data. Exit test mode to '
                'restore a backup.',
                style: AppTheme.bodySmall,
              ),
            if (!inDemo) ...[
              Text(
                'Replace the current shop data with a snapshot saved '
                'in Drive. A safety copy is saved on this phone and a '
                'safety backup is saved to Drive first, so a restore '
                'can itself be undone.',
                style: AppTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (_snapshots == null)
                ElevatedButton(
                  onPressed: _loadingSnapshots ? null : _loadSnapshots,
                  child: _loadingSnapshots
                      ? const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 10),
                            Text('Loading…'),
                          ],
                        )
                      : const Text('Show Drive backups'),
                ),
              if (_snapshots != null) ...[
                if (_snapshots!.isEmpty)
                  Text(
                    'No Drive backups found.',
                    style: AppTheme.bodySmall,
                  ),
                for (final file in _snapshots!)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      file.name,
                      style: AppTheme.bodyMedium,
                    ),
                    subtitle: Text(
                      _snapshotDateLabel(file),
                      style: AppTheme.bodySmall,
                    ),
                    trailing: _restoring
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.restore),
                    onTap: _restoring ? null : () => _onSnapshotTap(file),
                  ),
                TextButton(
                  onPressed: _loadingSnapshots ? null : _loadSnapshots,
                  child: const Text('Refresh list'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _historyRow(BackupHistoryEntry entry) {
    final triggerLabel = switch (entry.trigger) {
      'sale' => 'After sale',
      'nightly' => 'Daily',
      'closing' => 'Daily closing',
      _ => 'Manual',
    };
    final detail = entry.isFirst
        ? 'First backup — ${entry.recordCount} records'
        : _changeSummary(entry);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$triggerLabel • ${_formatDateTime(entry.occurredAt)}',
          style: AppTheme.bodyMedium,
        ),
        Text(
          detail,
          style: AppTheme.bodySmall,
        ),
        Text(
          entry.fileName,
          style: AppTheme.bodySmall,
        ),
      ],
    );
  }

  String _changeSummary(BackupHistoryEntry entry) {
    if (entry.changes.isEmpty) {
      return 'No changes — ${entry.recordCount} records';
    }
    final parts = <String>[];
    for (final change in entry.changes) {
      final bits = <String>[];
      if (change.added > 0) bits.add('+${change.added}');
      if (change.changed > 0) bits.add('~${change.changed}');
      if (change.removed > 0) bits.add('−${change.removed}');
      parts.add('${_nodeLabel(change.node)} ${bits.join(' ')}');
    }
    return parts.join(' · ');
  }

  String _nodeLabel(String node) => node.replaceAll('_', ' ');

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }
}

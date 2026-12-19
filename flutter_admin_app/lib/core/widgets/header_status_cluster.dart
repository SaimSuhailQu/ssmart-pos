import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../drive_backup.dart';
import '../theme/app_theme.dart';
import '../theme/graphite_theme.dart';
import '../utils/backup_status.dart';
import '../utils/sheet_completion.dart';
import 'graphite_page_route.dart';
import 'haptics.dart';
import 'themed_sheet_surface.dart';
import '../../features/backup/screens/drive_backup_screen.dart';
import '../../services/firebase_service.dart';

/// The Option J (v2.7.18) dashboard header status cluster: the right-hand
/// half of the single header row. Three compact items, edge to edge with
/// the title block on the left:
///
///   glowing dot + Online  ·  Synced HH:mm  ·  Drive icon + time
///
/// The strings and state logic are the DashboardStatusPill's (which this
/// replaces — the pill below the header is gone, its content moved up
/// here): the same connection stream, the same last-contact time, the
/// same stored Drive backup status. The compact row abbreviates only
/// where the 200px trailing slot forces it (the Drive item shows the
/// backup time, not the words "Drive backup"; failure/never-run show
/// short labels); the bottom sheet below keeps the pill's full wording
/// verbatim. Tapping the cluster opens that same "Sync & backup" sheet.
/// The cluster stays visible while offline (the OfflineBanner above the
/// dashboard still carries the offline message, and the dot + "Offline"
/// text stay truthful).
///
/// The middle item flexes and ellipsizes so the cluster can never
/// overflow the trailing slot on narrow bars; the connection item never
/// shrinks. The Drive badge is age-aware (see backup_status.dart):
/// green only while the last backup is under 24h old, amber at
/// 24–72h, red when over 72h or when the last attempt failed — a
/// 4-day-old backup never shows a green checkmark. The sync item
/// shows a compact age (`Live`, `23m`, `2h`) instead of a clock
/// time, so it can never clip mid-number.
class HeaderStatusCluster extends StatelessWidget {
  const HeaderStatusCluster({super.key});

  @override
  Widget build(BuildContext context) {
    final service = context.read<FirebaseService>();
    return StreamBuilder<ConnectionStatus>(
      stream: service.connectionStatusStream,
      builder: (context, snapshot) {
        final status = snapshot.data ?? ConnectionStatus.connecting;
        // Re-load the stored backup status whenever a backup outcome
        // is recorded (DriveBackupStatus.statusChanged bumps on every
        // success and failure, including silent automatic runs), so
        // the header backup time updates when a backup completes
        // instead of waiting for the next dashboard rebuild.
        return ValueListenableBuilder<int>(
          valueListenable: DriveBackupStatus.statusChanged,
          builder: (context, _revision, _child) =>
              _statusFuture(status, service),
        );
      },
    );
  }

  Widget _statusFuture(ConnectionStatus status, FirebaseService service) {
    return FutureBuilder<DriveBackupStatus>(
          future: DriveBackupStatus.load(),
          builder: (context, backupSnapshot) {
            final backup = backupSnapshot.data;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptics.fire(Haptics.tap());
                if (!context.mounted) return;
                _showStatusSheet(context, service, status, backup);
              },
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _connectionItem(status),
                      _divider(),
                      Flexible(
                        flex: 3,
                        child: _syncItem(status, service.lastOnlineAt),
                      ),
                      _divider(),
                      _driveItem(backup),
                    ],
                  ),
                ),
              ),
            );
          },
        );
  }

  /// Hairline divider between cluster items (the pill's divider style).
  Widget _divider() {
    return Container(
      width: 1,
      height: 14,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: GraphiteTheme.platinum.withValues(alpha: 0.16),
    );
  }

  /// First item: connection dot + state word. The dot reuses the old
  /// title-block style: 6px, green with a soft glow while online.
  Widget _connectionItem(ConnectionStatus status) {
    final Color dot;
    final Color textColor;
    switch (status) {
      case ConnectionStatus.online:
        dot = GraphiteTheme.success;
        textColor = GraphiteTheme.platinumLight;
      case ConnectionStatus.connecting:
        dot = AppTheme.warningOrange;
        textColor = GraphiteTheme.slate;
      case ConnectionStatus.offline:
        dot = GraphiteTheme.slateDim;
        textColor = GraphiteTheme.slate;
    }
    final online = status.isOnline;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: dot,
            boxShadow: online
                ? [
                    BoxShadow(
                      color: GraphiteTheme.success.withValues(alpha: 0.8),
                      blurRadius: 6,
                    ),
                  ]
                : null,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          status.displayName,
          maxLines: 1,
          style: TextStyle(
            color: textColor,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  /// Middle item: compact age of the last sync confirmation, muted
  /// secondary colour. Same time source as the pill's sync half
  /// ([FirebaseService.lastOnlineAt]); the label is the pure
  /// [syncAgeLabel] mapping (`Live`, `23m`, `2h`, `3d`), short
  /// enough that it can never clip in the 200px trailing slot. The
  /// full "last synced …" wording lives in the sheet below.
  Widget _syncItem(ConnectionStatus status, DateTime? lastOnlineAt) {
    final text = syncAgeLabel(
      lastOnlineAt: lastOnlineAt,
      isOnline: status.isOnline,
    );
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: GraphiteTheme.slate,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  /// Last item: Drive backup state, compact, age-aware. Same stored
  /// state as the pill's backup half (last success / last failure /
  /// never-run / loading); the colour and icon come from the pure
  /// [backupHealth] mapping, so a backup over 72h old — or one whose
  /// most recent attempt failed — is red and never carries the green
  /// checkmark, however recent its last success looks. The row shows
  /// the backup time when there is a success, and a short label
  /// otherwise — the sheet carries the full wording.
  Widget _driveItem(DriveBackupStatus? backup) {
    if (backup == null) {
      return const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 12, height: 12),
          SizedBox(width: 4),
          Text(
            '…',
            maxLines: 1,
            style: TextStyle(
              color: GraphiteTheme.slate,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }
    final lastOk = backup.lastSuccess;
    final lastFail = backup.lastFailure;
    final health = backupHealth(
      lastSuccess: lastOk,
      lastFailure: lastFail,
    );
    final Color color;
    final IconData icon;
    final String text;
    switch (health) {
      case BackupHealth.fresh:
        color = AppTheme.successGreen;
        icon = CupertinoIcons.checkmark_alt;
        text = _isToday(lastOk!)
            ? DateFormat('HH:mm').format(lastOk)
            : DateFormat('d MMM').format(lastOk);
      case BackupHealth.aging:
        color = AppTheme.warningOrange;
        icon = CupertinoIcons.clock;
        text = _isToday(lastOk!)
            ? DateFormat('HH:mm').format(lastOk)
            : DateFormat('d MMM').format(lastOk);
      case BackupHealth.stale:
        color = GraphiteTheme.danger;
        icon = CupertinoIcons.exclamationmark_triangle_fill;
        text = _isToday(lastOk!)
            ? DateFormat('HH:mm').format(lastOk)
            : DateFormat('d MMM').format(lastOk);
      case BackupHealth.failed:
        color = GraphiteTheme.danger;
        icon = CupertinoIcons.exclamationmark_triangle_fill;
        text = 'Failed';
      case BackupHealth.never:
        color = AppTheme.warningOrange;
        icon = CupertinoIcons.exclamationmark_triangle_fill;
        text = 'No backup';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        // Bounded, never flexed: this Row is measured with unbounded
        // width by its parent, so a Flexible here would throw.
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 58),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: GraphiteTheme.platinum,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  bool _isToday(DateTime value) {
    final now = DateTime.now();
    final local = value.toLocal();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }

  void _showStatusSheet(
    BuildContext context,
    FirebaseService service,
    ConnectionStatus status,
    DriveBackupStatus? backup,
  ) {
    final lastOnlineAt = service.lastOnlineAt;
    final String syncDetail;
    switch (status) {
      case ConnectionStatus.online:
        syncDetail = lastOnlineAt == null
            ? 'Connected — waiting for the first sync confirmation.'
            : 'Last synced ${_formatFull(lastOnlineAt)}.';
      case ConnectionStatus.connecting:
        syncDetail = lastOnlineAt == null
            ? 'Connecting to the cloud…'
            : 'Reconnecting… last synced ${_formatFull(lastOnlineAt)}.';
      case ConnectionStatus.offline:
        syncDetail = lastOnlineAt == null
            ? 'Offline — changes will sync when you are back online.'
            : 'Offline — last synced ${_formatFull(lastOnlineAt)}. '
                'Changes will sync when you are back online.';
    }

    final String backupDetail;
    String? failureDetail;
    final lastOk = backup?.lastSuccess;
    final lastFail = backup?.lastFailure;
    final backupHealthValue = backupHealth(
      lastSuccess: lastOk,
      lastFailure: lastFail,
    );
    if (lastOk != null) {
      backupDetail = 'Last backup ${_formatFull(lastOk)}'
          '${backup?.lastFileName == null ? '' : ' · ${backup!.lastFileName}'}';
    } else if (lastFail != null) {
      backupDetail = 'No successful backup yet.';
    } else {
      backupDetail = 'No backup has run yet on this phone.';
    }
    if (lastFail != null && (lastOk == null || lastFail.isAfter(lastOk))) {
      failureDetail = 'Last attempt failed ${_formatFull(lastFail)}'
          '${(backup?.lastFailureMessage ?? '').isEmpty ? '' : ' — ${backup!.lastFailureMessage}'}';
    }

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return ThemedSheetSurface(
          child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: GraphiteTheme.platinum.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('Sync & backup', style: GraphiteTheme.screenTitle),
                const SizedBox(height: 16),
                _sheetRow(
                  'CLOUD SYNC',
                  status.displayName,
                  syncDetail,
                  status == ConnectionStatus.online
                      ? AppTheme.successGreen
                      : status == ConnectionStatus.connecting
                          ? AppTheme.warningOrange
                          : GraphiteTheme.slateDim,
                ),
                const SizedBox(height: 16),
                _sheetRow(
                  'DRIVE BACKUP',
                  switch (backupHealthValue) {
                    BackupHealth.fresh || BackupHealth.aging =>
                      'Backed up',
                    BackupHealth.stale => 'Backup stale',
                    BackupHealth.failed => 'Failed',
                    BackupHealth.never => 'Not run yet',
                  },
                  backupDetail,
                  switch (backupHealthValue) {
                    BackupHealth.fresh => AppTheme.successGreen,
                    BackupHealth.aging || BackupHealth.never =>
                      AppTheme.warningOrange,
                    BackupHealth.stale || BackupHealth.failed =>
                      GraphiteTheme.danger,
                  },
                  extraDetail: failureDetail,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Automatic backup runs after each sale, after a '
                  'Daily Closing is saved, and once a day.',
                  style: TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: () async {
                    Haptics.fire(Haptics.medium());
                    if (!sheetContext.mounted) return;
                    // v2.7.141: the sheet snaps shut first; the backup
                    // screen pushes only after the dismiss finishes.
                    await dismissSheetPromptly(sheetContext);
                    if (!context.mounted) return;
                    await graphitePush(context, const DriveBackupScreen());
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    decoration: GraphiteTheme.primaryButtonDecoration,
                    alignment: Alignment.center,
                    child: Text(
                      'Open Drive backup',
                      style: GraphiteTheme.primaryButtonText
                          .copyWith(fontSize: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ),
        );
      },
    );
  }

  Widget _sheetRow(
    String label,
    String title,
    String detail,
    Color dotColor, {
    String? extraDetail,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 9,
          height: 9,
          margin: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: dotColor,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: GraphiteTheme.sectionLabel),
              const SizedBox(height: 3),
              Text(
                title,
                style: GraphiteTheme.bodyStrong.copyWith(fontSize: 14),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: const TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (extraDetail != null) ...[
                const SizedBox(height: 2),
                Text(
                  extraDetail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.warningOrange,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  String _formatFull(DateTime value) {
    final local = value.toLocal();
    final now = DateTime.now();
    final today = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final time = DateFormat('HH:mm').format(local);
    if (today) return 'today $time';
    return DateFormat('d MMM HH:mm').format(local);
  }
}

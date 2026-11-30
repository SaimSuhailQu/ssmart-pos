import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../drive_backup.dart';
import '../theme/app_theme.dart';
import '../theme/graphite_theme.dart';
import 'graphite_page_route.dart';
import 'haptics.dart';
import '../../features/backup/screens/drive_backup_screen.dart';
import '../../services/firebase_service.dart';

/// One integrated status pill replacing the two separate dashboard
/// strips (sync health + Drive backup). A single row in the card
/// system — same surface, border, radius and padding language as the
/// rest of the dashboard — instead of two full-bleed strips crowding
/// the header.
///
/// Left half: cloud sync, from the same stream and last-contact time
/// the old SyncHealthStrip used. Right half: Drive backup, from the
/// same stored status the old DriveBackupStrip read. Tapping opens a
/// bottom sheet with both statuses in full and a button to the backup
/// screen. The pill stays visible while offline (the old sync strip
/// hid then); the OfflineBanner above it still carries the offline
/// message, and the pill's dot + "Offline" text stay truthful.
class DashboardStatusPill extends StatelessWidget {
  const DashboardStatusPill({super.key});

  @override
  Widget build(BuildContext context) {
    final service = context.read<FirebaseService>();
    return StreamBuilder<ConnectionStatus>(
      stream: service.connectionStatusStream,
      builder: (context, snapshot) {
        final status = snapshot.data ?? ConnectionStatus.connecting;
        return FutureBuilder<DriveBackupStatus>(
          future: DriveBackupStatus.load(),
          builder: (context, backupSnapshot) {
            final backup = backupSnapshot.data;
            return Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.spacingM,
                12,
                AppTheme.spacingM,
                0,
              ),
              child: GestureDetector(
                onTap: () async {
                  await Haptics.tap();
                  if (!context.mounted) return;
                  _showStatusSheet(context, service, status, backup);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: GraphiteTheme.cardSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: GraphiteTheme.cardBorder),
                  ),
                  child: Row(
                    children: [
                      _syncHalf(status, service.lastOnlineAt),
                      Container(
                        width: 1,
                        height: 16,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        color: GraphiteTheme.platinum.withValues(alpha: 0.16),
                      ),
                      _backupHalf(backup),
                      const SizedBox(width: 6),
                      const Icon(
                        CupertinoIcons.chevron_right,
                        size: 12,
                        color: GraphiteTheme.slateDim,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Left half: sync dot + short status text.
  Widget _syncHalf(ConnectionStatus status, DateTime? lastOnlineAt) {
    final Color dot;
    final String text;
    switch (status) {
      case ConnectionStatus.online:
        dot = AppTheme.successGreen;
        text = lastOnlineAt == null
            ? 'Synced — waiting'
            : 'Synced ${DateFormat('HH:mm').format(lastOnlineAt)}';
      case ConnectionStatus.connecting:
        dot = AppTheme.warningOrange;
        text = 'Connecting…';
      case ConnectionStatus.offline:
        dot = GraphiteTheme.slateDim;
        text = 'Offline';
    }
    return Flexible(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dot,
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: GraphiteTheme.platinum,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Right half: backup check/dot + short status text. While the stored
  /// status loads, a neutral placeholder holds the layout (no flicker).
  Widget _backupHalf(DriveBackupStatus? backup) {
    if (backup == null) {
      return const Flexible(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 13, height: 13),
            SizedBox(width: 7),
            Flexible(
              child: Text(
                'Checking backup…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final lastOk = backup.lastSuccess;
    final lastFail = backup.lastFailure;
    final Color color;
    final IconData icon;
    final String text;
    if (lastOk != null) {
      color = AppTheme.successGreen;
      icon = CupertinoIcons.checkmark_alt;
      text = _isToday(lastOk)
          ? 'Drive backup ${DateFormat('HH:mm').format(lastOk)}'
          : 'Drive backup ${DateFormat('d MMM HH:mm').format(lastOk)}';
    } else if (lastFail != null) {
      color = AppTheme.warningOrange;
      icon = CupertinoIcons.exclamationmark_triangle_fill;
      text = 'Backup failed';
    } else {
      color = AppTheme.warningOrange;
      icon = CupertinoIcons.exclamationmark_triangle_fill;
      text = 'Backup needed';
    }
    return Flexible(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: GraphiteTheme.platinum,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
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
      backgroundColor: GraphiteTheme.graphiteCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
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
                  lastOk != null
                      ? 'Backed up'
                      : lastFail != null
                          ? 'Failed'
                          : 'Not run yet',
                  backupDetail,
                  lastOk != null
                      ? AppTheme.successGreen
                      : AppTheme.warningOrange,
                  extraDetail: failureDetail,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Automatic backup runs after each sale and once a day.',
                  style: TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: () async {
                    await Haptics.medium();
                    if (!sheetContext.mounted) return;
                    Navigator.of(sheetContext).pop();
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

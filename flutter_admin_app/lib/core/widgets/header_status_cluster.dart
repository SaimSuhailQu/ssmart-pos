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
/// shrinks.
class HeaderStatusCluster extends StatelessWidget {
  const HeaderStatusCluster({super.key});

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
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                await Haptics.tap();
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

  /// Middle item: last sync time, muted secondary colour. Same time
  /// source and same branches as the pill's sync half. The synced
  /// branch shows ONLY the time (the green dot + "Online" beside it
  /// already say "synced"): "Synced 23:43" clipped to "Synced 23…"
  /// in the 200px trailing slot, cutting the informative part.
  Widget _syncItem(ConnectionStatus status, DateTime? lastOnlineAt) {
    final String text;
    if (lastOnlineAt != null) {
      text = DateFormat('HH:mm').format(lastOnlineAt);
    } else if (status.isOnline) {
      text = 'Synced — waiting';
    } else {
      text = 'Never synced';
    }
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

  /// Last item: Drive backup state, compact. Same state branches as the
  /// pill's backup half (success / failure / never-run / loading); the
  /// row shows the backup time when there is one, and a short label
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
    final Color color;
    final IconData icon;
    final String text;
    if (lastOk != null) {
      color = AppTheme.successGreen;
      icon = CupertinoIcons.checkmark_alt;
      text = _isToday(lastOk)
          ? DateFormat('HH:mm').format(lastOk)
          : DateFormat('d MMM').format(lastOk);
    } else if (lastFail != null) {
      color = AppTheme.warningOrange;
      icon = CupertinoIcons.exclamationmark_triangle_fill;
      text = 'Failed';
    } else {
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

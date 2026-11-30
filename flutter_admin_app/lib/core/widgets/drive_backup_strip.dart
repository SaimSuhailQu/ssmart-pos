import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/features/backup/screens/drive_backup_screen.dart';

/// Dashboard backup-status strip: the phone counterpart of the
/// laptop header's Drive backup pill. One slim row under the
/// sync-health strip: green when a backup succeeded, amber when it
/// never ran or the last attempt failed. Tapping opens the backup
/// screen. It shows the last SUCCESS (or the last failure), never a
/// live "backing up" state — auto-backups run silently in the
/// background and the strip refreshes when the dashboard rebuilds,
/// which the sales stream does often.
///
/// While the status loads, nothing is shown (no flicker).
class DriveBackupStrip extends StatelessWidget {
  const DriveBackupStrip({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DriveBackupStatus>(
      future: DriveBackupStatus.load(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        final status = snapshot.data!;
        final lastOk = status.lastSuccess;
        final lastFail = status.lastFailure;

        final String text;
        final Color dot;
        if (lastOk != null) {
          dot = AppTheme.successGreen;
          text = _isToday(lastOk)
              ? 'Drive backup ✓ ${DateFormat('HH:mm').format(lastOk)}'
              : 'Drive backup ✓ ${DateFormat('d MMM HH:mm').format(lastOk)}';
        } else if (lastFail != null) {
          dot = AppTheme.warningOrange;
          text = 'Drive backup failed — tap to retry';
        } else {
          dot = AppTheme.warningOrange;
          text = 'Drive backup never run — tap to set up';
        }

        return GestureDetector(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const DriveBackupScreen(),
            ),
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: GraphiteTheme.platinumFaint,
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dot,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Icon(
                  CupertinoIcons.chevron_right,
                  size: 12,
                  color: GraphiteTheme.slateDim,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool _isToday(DateTime value) {
    final now = DateTime.now();
    final local = value.toLocal();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }
}

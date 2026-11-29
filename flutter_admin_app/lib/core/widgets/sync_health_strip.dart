import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../theme/app_theme.dart';
import '../theme/graphite_theme.dart';
import '../../services/firebase_service.dart';

/// Always-visible sync-health strip: the phone counterpart of the laptop
/// header's "Last sync" line. One slim row under the license/offline
/// banners on the dashboard and checkout screens: green dot + last
/// confirmed contact time while online, amber while connecting. It hides
/// while offline — the [OfflineBanner] above it already says offline plus
/// the same last-synced time, and two rows saying it would be noise.
///
/// No pending-writes count: the RTDB SDK exposes none (same limit as the
/// offline banner), so none is guessed.
class SyncHealthStrip extends StatelessWidget {
  const SyncHealthStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final service = context.read<FirebaseService>();
    return StreamBuilder<ConnectionStatus>(
      stream: service.connectionStatusStream,
      builder: (context, snapshot) {
        final status = snapshot.data ?? ConnectionStatus.connecting;
        if (status == ConnectionStatus.offline) {
          return const SizedBox.shrink();
        }
        final online = status == ConnectionStatus.online;
        final last = service.lastOnlineAt;
        final text = online
            ? (last == null
                ? 'Synced — waiting for first confirmation'
                : 'Synced ${DateFormat('HH:mm').format(last)}')
            : 'Connecting…';
        return Container(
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
                  color: online ? AppTheme.successGreen : AppTheme.warningOrange,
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
                CupertinoIcons.checkmark_seal_fill,
                size: 12,
                color: GraphiteTheme.slateDim,
              ),
            ],
          ),
        );
      },
    );
  }
}

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../theme/app_theme.dart';
import '../theme/graphite_theme.dart';
import '../../services/firebase_service.dart';

/// Full-width offline banner, shown only while the RTDB connection is
/// down. Sales and changes keep working from the on-device cache and
/// the SDK syncs them when the connection returns — the banner says
/// exactly that, plus when the phone last confirmed contact, so a
/// cashier never mistakes a locally-recorded sale for a synced one.
///
/// The RTDB SDK exposes no pending-writes count, so none is shown:
/// a guessed number would be worse than none. (A real count needs an
/// outbox layer in front of the writes — a bigger change, not done.)
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final service = context.read<FirebaseService>();
    return StreamBuilder<ConnectionStatus>(
      stream: service.connectionStatusStream,
      builder: (context, snapshot) {
        final status = snapshot.data ?? ConnectionStatus.connecting;
        if (status != ConnectionStatus.offline) {
          return const SizedBox.shrink();
        }
        final last = service.lastOnlineAt;
        final lastText = last == null
            ? 'Not synced yet this session.'
            : 'Last synced ${DateFormat('HH:mm').format(last)}.';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          color: AppTheme.warningOrange.withValues(alpha: 0.16),
          child: Row(
            children: [
              const Icon(
                CupertinoIcons.wifi_slash,
                size: 18,
                color: AppTheme.warningOrange,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Offline — sales and changes are saved on this phone '
                  'and will sync when you are back online. $lastText',
                  style: const TextStyle(
                    color: GraphiteTheme.platinumLight,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

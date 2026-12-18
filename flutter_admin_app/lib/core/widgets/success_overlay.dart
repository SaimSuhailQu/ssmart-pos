import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// Brief success confirmation ("Payment done", "Khata entry saved").
///
/// v2.7.231: this used to be a modal dialog route — 280ms transition
/// in, 1.1s hold behind a tap-blocking barrier, dismiss animation
/// out, and callers awaited the whole thing before the next step
/// (the owner: "that message payment done is hangy"). Now it is a
/// non-blocking overlay entry: appears instantly, taps pass through,
/// auto-removes, and the returned future completes at once so no
/// caller ever waits on the flourish. A second confirmation replaces
/// the first instead of stacking/queueing behind it.
OverlayEntry? _activeEntry;
Timer? _activeTimer;

Future<void> showSuccessOverlay(BuildContext context,
    {String message = 'Saved'}) async {
  Haptics.success();
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _activeTimer?.cancel();
  _activeEntry?.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => IgnorePointer(
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
            decoration: BoxDecoration(
              color: AppTheme.surfaceDark,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: GraphiteTheme.cardBorder),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutBack,
                  builder: (context, value, child) {
                    return Transform.scale(
                      scale: value,
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.successGreen.withValues(alpha: 0.15),
                          border: Border.all(
                            color: AppTheme.successGreen,
                            width: 2.5,
                          ),
                        ),
                        child: Icon(
                          CupertinoIcons.check_mark,
                          color: AppTheme.successGreen,
                          size: 32 * value.clamp(0.01, 1.0),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                Text(
                  message,
                  style: GraphiteTheme.bodyStrong.copyWith(fontSize: 17),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  _activeEntry = entry;
  overlay.insert(entry);
  _activeTimer = Timer(const Duration(milliseconds: 900), () {
    if (identical(_activeEntry, entry)) {
      entry.remove();
      _activeEntry = null;
    }
  });
}

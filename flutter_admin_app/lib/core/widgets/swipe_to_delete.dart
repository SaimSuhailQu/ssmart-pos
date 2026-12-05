import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'haptics.dart';

/// The app's swipe-to-delete gesture, mirroring the khata-entry swipe:
/// swipe left, red background, a haptic knock, then [onDelete] runs —
/// it shows that row's confirm dialog, performs the delete, and
/// returns whether the row may dismiss. The row only leaves the list
/// when the delete actually succeeded, so a cancelled dialog or a
/// failed write snaps it back instead of vanishing the row.
///
/// Callers pass a [ValueKey] that is unique per row (the row's id),
/// and keep their existing confirm/delete method, refactored to
/// return `Future<bool>`.
class SwipeToDelete extends StatelessWidget {
  const SwipeToDelete({
    super.key,
    required this.child,
    required this.onDelete,
    this.label = 'Delete',
    this.enabled = true,
  });

  final Widget child;

  /// Show the confirm dialog, delete, and report success. Called once
  /// the user has swiped far enough to trigger dismissal.
  final Future<bool> Function() onDelete;

  final String label;

  /// When false the swipe is disabled (e.g. while the list is in
  /// multi-select mode, where a swipe would fight with selection).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: key!,
      direction:
          enabled ? DismissDirection.endToStart : DismissDirection.none,
      confirmDismiss: (_) async {
        Haptics.fire(Haptics.medium());
        final deleted = await onDelete();
        if (deleted) Haptics.fire(Haptics.heavy());
        return deleted;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            const Icon(CupertinoIcons.trash_fill, color: Colors.white, size: 22),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
      child: child,
    );
  }
}

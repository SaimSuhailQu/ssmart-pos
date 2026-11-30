import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Unmissable test-mode banner. Rendered only while [DemoMode.isDemo];
/// otherwise a zero-size box.
///
/// Pinned at the top of the dashboard (first child of its body column)
/// and under the title bar of the Customer Khata screen (AppBar bottom,
/// so it stays pinned while the list scrolls). It also implements
/// [PreferredSizeWidget] for the AppBar placement; in a Column the
/// preferred size is ignored and the banner sizes to its content.
///
/// "Exit test mode" turns the flag OFF, rebinds FirebaseService to the
/// real namespace (dropping every demo-bound subscription and cache),
/// and signs out so the auth-state listener in main.dart returns to the
/// login screen. Demo data stays in the cloud under `demo/` — nothing
/// is deleted by exiting.
class DemoModeBanner extends StatelessWidget implements PreferredSizeWidget {
  const DemoModeBanner({super.key});

  @override
  Size get preferredSize =>
      DemoMode.isDemo ? const Size.fromHeight(56) : Size.zero;

  Future<void> _exitTestMode(BuildContext context) async {
    // Capture the services before the first await: the context must not
    // be re-read across async gaps.
    final firebaseService = context.read<FirebaseService>();
    final authService = context.read<AuthService>();
    await DemoMode.setDemo(false);
    // Rebind now, while this screen is still up: the next collection
    // access would rebind lazily anyway, but exiting must never leave a
    // demo-bound subscription alive behind the login screen.
    firebaseService.rebindToCurrentNamespace();
    if (!context.mounted) return;
    await authService.signOut();
  }

  @override
  Widget build(BuildContext context) {
    if (!DemoMode.isDemo) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: const Color(0xFFDC2626),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          const Icon(
            Icons.science_outlined,
            size: 18,
            color: Colors.white,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'TEST MODE — demo data only. Real shop data is untouched.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: () => _exitTestMode(context),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Exit test mode',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

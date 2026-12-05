import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// Startup loading screen for the owner phone build (v2.7.69): the
/// SS Mart logo centered on the graphite screen base with a subtle
/// loading indicator underneath. Shown while the auth state resolves;
/// the license gate is bypassed on this build (see main.dart), so no
/// license UI ever appears on startup.
class LogoLoadingScreen extends StatelessWidget {
  const LogoLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: GraphiteTheme.screenBase,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Logo
            ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.radiusL),
              child: Image.asset(
                'assets/images/ss_mart_logo.png',
                height: 100,
                width: 100,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => const Icon(
                  CupertinoIcons.chart_bar_square_fill,
                  size: 100,
                  color: GraphiteTheme.slate,
                ),
              ),
            ),
            const SizedBox(height: AppTheme.spacingL),

            // App name
            Text(
              'SS MART Admin',
              style: AppTheme.displayLarge,
            ),
            const SizedBox(height: AppTheme.spacingS),

            // Subtitle
            Text(
              'Sales Monitoring Dashboard',
              style: AppTheme.bodyMedium.copyWith(
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: AppTheme.spacingXL * 2),

            // Loading indicator
            const SizedBox(
              width: 40,
              height: 40,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                valueColor:
                    AlwaysStoppedAnimation<Color>(GraphiteTheme.slate),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

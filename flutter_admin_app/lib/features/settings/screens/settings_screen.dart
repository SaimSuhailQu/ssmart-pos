import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/app_settings.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/utils/full_data_export.dart';
import 'package:ssmart_pos_admin/core/utils/perf_timings.dart';
import 'package:ssmart_pos_admin/core/utils/shop_setup_checklist.dart';
import 'package:ssmart_pos_admin/core/utils/statement_pdf_helper.dart';
import 'package:ssmart_pos_admin/features/backup/screens/drive_backup_screen.dart';
import 'package:ssmart_pos_admin/features/licensing/screens/license_manager_screen.dart';
import 'package:ssmart_pos_admin/features/settings/screens/allowed_accounts_screen.dart';
import 'package:ssmart_pos_admin/features/printing/screens/printer_settings_screen.dart';
import 'package:ssmart_pos_admin/features/quick_entry/screens/quick_entry_settings_screen.dart';
import 'package:ssmart_pos_admin/features/settings/widgets/admin_password_dialogs.dart';
import 'package:ssmart_pos_admin/features/transactions/screens/transactions_screen.dart';
import 'package:ssmart_pos_admin/services/admin_password_service.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// One settings screen for the whole app. The dashboard profile menu
/// used to scatter these across separate entries; this is the hub:
/// backup, printing, Quick Entry / AI, account and licence, data
/// export, and test mode. Each row opens the screen that already
/// owns that area — nothing is duplicated here, so settings cannot
/// drift between two places.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _autoAfterSale = true;
  bool _autoNightly = true;
  bool _passwordSet = false;
  bool _passwordReadFailed = false;
  bool _isOwner = false;
  DriveBackupStatus _backupStatus = const DriveBackupStatus();
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final afterSale = await AppBackupSettings.autoAfterSale();
    final nightly = await AppBackupSettings.autoNightly();
    final status = await DriveBackupStatus.load();
    // A secure-storage read failure must not kill the whole load
    // (it escaped uncaught before v2.7.206) and must not read as
    // "no password set" — that would offer setup over an existing
    // password. The row reports it and offers a retry instead.
    var passwordSet = false;
    var passwordReadFailed = false;
    try {
      passwordSet =
          await context.read<AdminPasswordService>().hasPassword();
    } catch (_) {
      passwordReadFailed = true;
    }
    // Owner-only "Allowed accounts" entry: read once here, not in
    // build — the screen is also pumped standalone (tests) with no
    // AuthService above it, and a build-time read would throw
    // ProviderNotFoundException there. No auth context means not
    // provably the owner, so the entry stays hidden (fail closed).
    bool isOwner = false;
    try {
      isOwner = OwnerConfig.isMasterEmail(
        context.read<AuthService>().currentUser?.email,
      );
    } on ProviderNotFoundException {
      isOwner = false;
    }
    if (!mounted) return;
    setState(() {
      _autoAfterSale = afterSale;
      _autoNightly = nightly;
      _backupStatus = status;
      _passwordSet = passwordSet;
      _passwordReadFailed = passwordReadFailed;
      _isOwner = isOwner;
    });
  }

  Future<void> _openAdminPassword() async {
    if (_passwordReadFailed) {
      final retry = await AdminPasswordGate.showAdminGateMessageDialog(
        context,
        title: 'Admin password unavailable',
        message: AdminPasswordStorageException.userMessage,
        retryLabel: 'Try again',
      );
      if (retry && mounted) _load();
      return;
    }
    final changed = _passwordSet
        ? await AdminPasswordGate.showAdminPasswordChangeSheet(context)
        : await AdminPasswordGate.showAdminPasswordSetupSheet(context);
    if (!mounted) return;
    if (changed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Admin password saved.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
    _load();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => screen),
    );
    if (mounted) _load();
  }

  Future<void> _exitTestMode() async {
    final firebaseService = context.read<FirebaseService>();
    final authService = context.read<AuthService>();
    await DemoMode.setDemo(false);
    firebaseService.rebindToCurrentNamespace();
    if (!mounted) return;
    await authService.signOut();
  }

  Future<void> _exportData() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final result = await exportAndShareFullData(
        context,
        sharePositionOrigin: StatementPdfHelper.shareOriginFromContext(context),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.failedNodes.isNotEmpty
                ? 'Backup shared (${result.totalRecords} records), but these sections could not be read: ${result.failedNodes.join(', ')}.'
                : 'Backup shared — ${result.totalRecords} records.',
          ),
          backgroundColor: result.failedNodes.isNotEmpty
              ? AppTheme.warningOrange
              : AppTheme.successGreen,
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not export data: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inDemo = DemoMode.isDemo;
    final last = _backupStatus.lastSuccess;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        children: [
          _section('Backup & safety'),
          ListTile(
            leading: const Icon(Icons.cloud_upload_outlined),
            title: const Text('Cloud backup (Google Drive)'),
            subtitle: Text(
              last == null
                  ? 'Never backed up'
                  : 'Last backup ${_formatDateTime(last)}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const DriveBackupScreen()),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.bolt_outlined),
            title: const Text('Back up after every sale'),
            subtitle: const Text(
              'Saves a snapshot to Drive a moment after each sale.',
            ),
            value: _autoAfterSale,
            onChanged: (value) async {
              setState(() => _autoAfterSale = value);
              await AppBackupSettings.setAutoAfterSale(value);
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.nightlight_outlined),
            title: const Text('Back up once a day'),
            subtitle: const Text(
              'First time the app is opened each day.',
            ),
            value: _autoNightly,
            onChanged: (value) async {
              setState(() => _autoNightly = value);
              await AppBackupSettings.setAutoNightly(value);
            },
          ),
          ListTile(
            leading: const Icon(Icons.science_outlined),
            title: const Text('Test mode'),
            subtitle: Text(
              inDemo
                  ? 'ON — demo data only, real data untouched'
                  : 'Off — enter from the login screen',
            ),
            trailing: inDemo
                ? TextButton(
                    onPressed: _exitTestMode,
                    child: const Text('Exit test mode'),
                  )
                : null,
          ),
          _section('Appearance'),
          const ListTile(
            leading: Icon(Icons.wallpaper_outlined),
            title: Text('ASCII background'),
            subtitle: Text(
              'Character pattern behind the screens. '
              'Tap a design to apply it at once.',
            ),
          ),
          ValueListenableBuilder<AsciiBackgroundDesign>(
            valueListenable: AsciiBackgroundSettings.design,
            builder: (context, selected, _) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final design in AsciiBackgroundDesign.values)
                    _AsciiDesignPreview(
                      design: design,
                      selected: design == selected,
                      onTap: () =>
                          AsciiBackgroundSettings.setDesign(design),
                    ),
                ],
              ),
            ),
          ),
          _section('Printing'),
          ListTile(
            leading: const Icon(Icons.print_outlined),
            title: const Text('USB Printer (OTG)'),
            subtitle: const Text('Thermal printer and shop print relay.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const PrinterSettingsScreen()),
          ),
          _section('Quick Entry'),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('AI Settings (Gemini + NVIDIA keys)'),
            subtitle: const Text('Quick Entry voice and AI setup.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const QuickEntrySettingsScreen()),
          ),
          _section('Account & licence'),
          ListTile(
            leading: const Icon(Icons.shield_outlined),
            title: const Text('License Manager'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const LicenseManagerScreen()),
          ),
          // Owner only: who else may sign in is the owner's call.
          // (_isOwner is read once in _load, not in build.)
          if (_isOwner)
            ListTile(
              leading: const Icon(Icons.group_outlined),
              title: const Text('Allowed accounts'),
              subtitle: const Text(
                'Google accounts that can sign in to this shop.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(const AllowedAccountsScreen()),
            ),
          _section('Security'),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Admin password'),
            subtitle: Text(
              _passwordReadFailed
                  ? 'Could not be read on this phone — tap to try again.'
                  : _passwordSet
                      ? 'Set — asked when editing or deleting vendor records older than 30 minutes.'
                      : 'Not set — set one to edit or delete old vendor records.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openAdminPassword,
          ),
          _section('Data'),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('All Transactions'),
            subtitle: const Text(
              'Every sale, with details, corrections and delete.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const TransactionsScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Export full data (backup file)'),
            subtitle: const Text(
              'Whole shop dataset as one file, shared from this phone.',
            ),
            trailing: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _exporting ? null : _exportData,
          ),
          _section('New shop setup'),
          ListTile(
            leading: const Icon(Icons.checklist_outlined),
            title: const Text('Setup checklist'),
            subtitle: Text(_setupChecklist().summaryLine),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showSetupChecklist,
          ),
          _section('Performance'),
          // Diagnostics line (v2.7.209, deferred since .199): the
          // on-device timings recorder finally has a surface, so a
          // slow screen can be reported with real numbers from this
          // phone instead of a guess. Read-only; figures are this
          // session's slowest/last wall times.
          ListTile(
            leading: const Icon(Icons.speed_outlined),
            title: const Text('Speed timings'),
            subtitle: Text(
              PerfTimings.slowestLine().isEmpty
                  ? 'No timings yet — open the dashboard first.'
                  : PerfTimings.slowestLine(),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showPerfTimings,
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Automatic backups use the Google sign-in from your last '
              'manual backup and never ask again. Signing out of the '
              'app does not revoke Drive access — revoke it in your '
              'Google Account settings if you ever need to.',
              style: AppTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  ShopSetupChecklist _setupChecklist() {
    final fb = context.read<FirebaseService>();
    return shopSetupChecklist(
      productCount: fb.cachedProducts?.length ?? 0,
      customerCount: fb.cachedCustomers?.length ?? 0,
      vendorCount: fb.cachedVendors?.length ?? 0,
      saleCount: fb.cachedSales?.length ?? 0,
      adminPasswordSet: _passwordSet,
      hasBackup: _backupStatus.lastSuccess != null,
    );
  }

  void _showSetupChecklist() {
    final checklist = _setupChecklist();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Setup checklist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final step in checklist.steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      step.done
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 20,
                      color: step.done
                          ? AppTheme.successGreen
                          : AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            step.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(step.hint, style: AppTheme.bodySmall),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _showPerfTimings() {
    final snapshot = PerfTimings.snapshot();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Speed timings'),
        content: Text(
          snapshot.isEmpty
              ? 'No timings yet — open the dashboard, make a sale, '
                  'then come back here.'
              : snapshot.entries
                  .map(
                    (e) => '${e.key}: last '
                        '${e.value.last.inMilliseconds}ms, slowest '
                        '${e.value.max.inMilliseconds}ms '
                        '(seen ${e.value.count} '
                        'time${e.value.count == 1 ? '' : 's'})',
                  )
                  .join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        title,
        style: AppTheme.titleMedium,
      ),
    );
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }
}

/// One tappable design preview in Settings -> Appearance: a live
/// miniature of the real background painter (same code, small size)
/// over the Noir base, labelled, ringed + ticked when selected.
class _AsciiDesignPreview extends StatelessWidget {
  const _AsciiDesignPreview({
    required this.design,
    required this.selected,
    required this.onTap,
  });

  final AsciiBackgroundDesign design;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 150,
            decoration: BoxDecoration(
              color: AppTheme.backgroundLight,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? AppTheme.successGreen
                    : AppTheme.borderColor,
                width: selected ? 2.5 : 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AsciiBackground(
                      design: design,
                      fontSize: 4.5,
                      lineHeight: 5.5,
                    ),
                  ),
                  if (selected)
                    const Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(
                        Icons.check_circle,
                        size: 20,
                        color: AppTheme.successGreen,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            design.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              color: selected
                  ? AppTheme.textPrimary
                  : AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

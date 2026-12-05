import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/features/customers/screens/customers_khata_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Day udhaar verification list (v2.7.54): every component of the
/// hero's "of which Udhaar" line for one day, itemised, summing
/// exactly to the header total. Read-only — no writes, no edits. The
/// list is [DayUdhaarBreakdown], the SAME computation behind
/// [saleLinkedUdhaarForDay]: the hero, the history rows, and this
/// screen can never disagree. Direct money loans never appear: this
/// is goods sold on credit only, per the locked spec.
///
/// Opens from a tap on the hero's "of which Udhaar" line and from a
/// tap on a Total Sale History row. Tapping a row opens that
/// customer's khata ledger (the khata screen, pre-filtered to the
/// customer); rows with no identifiable customer are not tappable.
class DayUdhaarScreen extends StatefulWidget {
  final DateTime day;
  final DayUdhaarBreakdown breakdown;

  const DayUdhaarScreen({
    super.key,
    required this.day,
    required this.breakdown,
  });

  @override
  State<DayUdhaarScreen> createState() => _DayUdhaarScreenState();
}

class _DayUdhaarScreenState extends State<DayUdhaarScreen> {
  /// Created once in initState and reused by the StreamBuilder:
  /// creating it in build() would resubscribe — and replay the whole
  /// customer list — on every rebuild.
  late final Stream<List<CustomerModel>> _customersStream;

  @override
  void initState() {
    super.initState();
    _customersStream =
        context.read<FirebaseService>().getCustomersStream();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<CustomerModel>>(
      stream: _customersStream,
      builder: (context, snapshot) {
        final names = <String, String>{};
        for (final c in snapshot.data ?? const <CustomerModel>[]) {
          names[c.dbKey] = c.name;
          if (c.id.isNotEmpty) names.putIfAbsent(c.id, () => c.name);
        }
        return DayUdhaarView(
          day: widget.day,
          breakdown: widget.breakdown,
          customerNames: names,
        );
      },
    );
  }
}

/// The pure presentation half of [DayUdhaarScreen]: no streams, no
/// Firebase, so it is widget-testable with a fixture breakdown and a
/// plain names map. Customer names resolve: quick ledger name, then
/// the customers map, then the sale's recorded customer name.
class DayUdhaarView extends StatelessWidget {
  final DateTime day;
  final DayUdhaarBreakdown breakdown;
  final Map<String, String> customerNames;

  const DayUdhaarView({
    super.key,
    required this.day,
    required this.breakdown,
    this.customerNames = const {},
  });

  /// The display name for a row, plus whether it names a real ledger
  /// that can be opened. Unknown customers show a plain label and
  /// are not tappable.
  ({String name, bool canOpen}) _resolve(UdhaarBreakdownEntry entry) {
    if (entry.quickName.isNotEmpty) {
      return (name: entry.quickName, canOpen: true);
    }
    final mapped = customerNames[entry.customerId];
    if (mapped != null && mapped.isNotEmpty) {
      return (name: mapped, canOpen: true);
    }
    if (entry.fallbackName.isNotEmpty) {
      return (name: entry.fallbackName, canOpen: true);
    }
    if (entry.kind == UdhaarBreakdownKind.unmatchedSaleLeg) {
      return (name: 'Walk-in sale', canOpen: false);
    }
    return (name: 'Unknown customer', canOpen: false);
  }

  String _timeLabel(String timestamp) {
    final formatted = AppDateUtils.formatTime(timestamp);
    if (formatted.startsWith('Invalid')) return '—';
    return formatted;
  }

  @override
  Widget build(BuildContext context) {
    final entries = breakdown.entries;
    return Scaffold(
      backgroundColor: GraphiteTheme.screenBase,
      appBar: AppBar(
        backgroundColor: GraphiteTheme.screenBase,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: const Border(
          bottom: BorderSide(color: GraphiteTheme.cardBorder),
        ),
        title: const Text(
          'Day Udhaar',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: GraphiteTheme.ink,
          ),
        ),
        leading: IconButton(
          icon: const Icon(
            CupertinoIcons.back,
            color: GraphiteTheme.platinumLight,
          ),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: entries.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(AppTheme.spacingXL),
                child: Text(
                  'No udhaar recorded this day.',
                  style: TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(AppTheme.spacingM),
              itemCount: entries.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) return _headerCard();
                if (index == entries.length + 1) return _footerNote();
                final entry = entries[index - 1];
                return _row(context, entry);
              },
            ),
    );
  }

  Widget _headerCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: GraphiteTheme.cardDecoration,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _dateLabel(day),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: GraphiteTheme.ink,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              AppDateUtils.formatCurrency(breakdown.total),
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w900,
                color: GraphiteTheme.success,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Goods sold on credit · ${breakdown.entries.length} '
            '${breakdown.entries.length == 1 ? 'entry' : 'entries'}',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: GraphiteTheme.slate,
            ),
          ),
        ],
      ),
    );
  }

  Widget _footerNote() {
    return const Padding(
      padding: EdgeInsets.only(top: 4, bottom: 8),
      child: Text(
        'Direct money loans are not included — this is goods sold on '
        'credit only. Each entry counts once.',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: GraphiteTheme.slate,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _row(BuildContext context, UdhaarBreakdownEntry entry) {
    final resolved = _resolve(entry);
    final content = Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: GraphiteTheme.cardDecoration,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Names never truncate: they wrap instead, so a long
                // customer name is always fully visible.
                Text(
                  resolved.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: GraphiteTheme.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${entry.source} · ${_timeLabel(entry.timestamp)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GraphiteTheme.slate,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              AppDateUtils.formatCurrency(entry.amount),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: GraphiteTheme.ink,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (resolved.canOpen) ...[
            const SizedBox(width: 4),
            const Icon(
              CupertinoIcons.chevron_right,
              size: 14,
              color: GraphiteTheme.slate,
            ),
          ],
        ],
      ),
    );
    if (!resolved.canOpen) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => graphitePush(
          context,
          CustomersKhataScreen(initialSearch: resolved.name),
        ),
        child: content,
      ),
    );
  }

  String _dateLabel(DateTime day) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${weekdays[day.weekday - 1]} ${day.day} ${months[day.month - 1]} ${day.year}';
  }
}

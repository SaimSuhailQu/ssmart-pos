import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/features/customers/screens/customers_khata_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

/// Day udhaar verification list (v2.7.54): every component of the
/// hero's "of which Udhaar" line for one day, itemised, summing
/// exactly to the header total. The list is [DayUdhaarBreakdown], the SAME computation behind
/// [saleLinkedUdhaarForDay]: the hero, the history rows, and this
/// screen can never disagree. Direct money loans never appear: this
/// is goods sold on credit only, per the locked spec.
///
/// Opens from a tap on the hero's "of which Udhaar" line and from a
/// tap on a Total Sale History row. Tapping a row opens that
/// customer's khata ledger (the khata screen, pre-filtered to the
/// customer); rows with no identifiable customer are not tappable.
///
/// v2.7.189: a "Bill, no khata entry" row offers "Link to customer"
/// — the shopkeeper picks who the bill was for and the missing
/// sale-linked leg is written for that customer. The sale itself is
/// never rewritten and the day total never moves: the leg amount
/// equals the row amount it replaces.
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

  /// Sale ids linked to a customer in this session (sale id -> picked
  /// name). The breakdown prop is fixed when the screen is pushed,
  /// so a link done here is reflected locally until the screen is
  /// reopened — the header total never moves, because the leg amount
  /// equals the row amount it replaces.
  final Map<String, String> _linkedNames = {};

  @override
  void initState() {
    super.initState();
    final service = context.read<FirebaseService>();
    _customersStream = service.getCustomersStream();
  }

  /// Link one "Bill, no khata entry" row to its customer: pick the
  /// person, confirm, write the missing leg. The sale itself is
  /// never rewritten and no cash moves — the leg only records who
  /// owes the goods. A leg that is already on the server is refused
  /// plainly by the service (never double-added); an unconfirmed
  /// write is reported as pending, never as saved.
  Future<void> _onLinkPressed(UdhaarBreakdownEntry entry) async {
    final service = context.read<FirebaseService>();
    // Alias memory for the picker's name matching (the photo flow's
    // resolver). It loads in the background and the picker opens at
    // once — the read is a secure-storage platform call, and waiting
    // for it before opening the sheet can hold the sheet closed
    // indefinitely when the read never lands. A failed or slow read
    // just means no alias suggestions; fuzzy matching still works.
    final aliasesFuture = BrainCorrections()
        .aliases()
        .catchError((_) => <String, String>{});
    if (!mounted) return;
    // Fresh streams for the picker (the checkout picker's pattern):
    // the screen's own streams are already listened to by its
    // StreamBuilder, and a single-subscription stream cannot be
    // listened to twice — the picker must subscribe to its own.
    final picked = await showModalBottomSheet<CustomerModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _LinkCustomerSheet(
        amount: entry.amount,
        customersStream: service.getCustomersStream(),
        quickLedgersStream: service.getQuickKhataLedgersStream(),
        aliasesFuture: aliasesFuture,
      ),
    );
    if (picked == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Link this bill?'),
        content: Text(
          'Link ${AppDateUtils.formatCurrency(entry.amount)} to '
          '${picked.name}?\n\n'
          '• A ledger entry of the bill amount is created for this customer.\n'
          '• The day’s totals do not change; the sale is not rewritten.\n'
          '• No cash moves — this is goods on credit, not a cash loan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Link'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final result = await service.linkSaleToCustomer(
        saleId: entry.entryKey,
        customerId: picked.dbKey,
        customerName: picked.name,
        amount: entry.amount,
        // The sale as the stream parsed it (v2.7.196): the link
        // never depends on a one-shot re-read, which returned an
        // all-zero sale for this bill on .194 and .195 alike.
        sale: entry.sale,
      );
      if (!mounted) return;
      if (result.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not link: ${result.error}'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
        return;
      }
      if (result.unconfirmed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Link pending for ${picked.name} — it will send when back online.',
            ),
          ),
        );
        return;
      }
      setState(() => _linkedNames[entry.entryKey] = picked.name);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${AppDateUtils.formatCurrency(entry.amount)} linked to ${picked.name}.',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not link: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Pattern-in-cards toggle rebuilds this screen live.
    PatternInCardsScope.of(context);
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
          linkedNames: _linkedNames,
          onLinkPressed: _onLinkPressed,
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

  /// Called when the shopkeeper taps "Link to customer" on a "Bill,
  /// no khata entry" row. Null when the screen is shown read-only.
  final ValueChanged<UdhaarBreakdownEntry>? onLinkPressed;

  /// Sale ids linked to a customer in this session (sale id -> picked
  /// name), so a linked row renders with its customer instead of
  /// offering the link again.
  final Map<String, String> linkedNames;

  const DayUdhaarView({
    super.key,
    required this.day,
    required this.breakdown,
    this.customerNames = const {},
    this.onLinkPressed,
    this.linkedNames = const {},
  });

  /// The display name for a row, plus whether it names a real ledger
  /// that can be opened. Unknown customers show a plain label and
  /// are not tappable. A row linked in this session names its picked
  /// customer and opens that ledger.
  ({String name, bool canOpen}) _resolve(UdhaarBreakdownEntry entry) {
    final linked = linkedNames[entry.entryKey];
    if (linked != null && linked.isNotEmpty) {
      return (name: linked, canOpen: true);
    }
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
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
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
    final isLinked = linkedNames.containsKey(entry.entryKey);
    // A "Bill, no khata entry" row that is not linked yet offers the
    // repair: pick who the bill was for and write the missing leg.
    final isLinkable = entry.kind == UdhaarBreakdownKind.unmatchedSaleLeg &&
        !isLinked &&
        onLinkPressed != null;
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
                  isLinked
                      ? 'Linked · ${_timeLabel(entry.timestamp)}'
                      : '${entry.source} · ${_timeLabel(entry.timestamp)}',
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
          // Amount over the link button (v2.7.203): side by side
          // they crushed the name column to a narrow stack on
          // linkable rows. Same tap target, same callback.
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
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
              if (isLinkable)
                TextButton(
                  onPressed: () => onLinkPressed!(entry),
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Link to customer',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryCyan,
                    ),
                  ),
                ),
            ],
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

/// Customer picker for linking a "Bill, no khata entry" row to its
/// customer (v2.7.189). Same merged rows as the checkout picker
/// (full customers plus quick ledgers via [QuickKhata.mergeRows]),
/// a free-text quick-khata name, and the photo flow's alias/fuzzy
/// matching on the typed text: a resolved name ("mamu" -> Jamshad
/// Mamu) is offered first as a one-tap pick, close rivals next.
/// Returns the picked [CustomerModel], or null when dismissed.
class _LinkCustomerSheet extends StatefulWidget {
  final double amount;
  final Stream<List<CustomerModel>> customersStream;
  final Stream<List<QuickKhataLedger>> quickLedgersStream;

  /// Alias memory for name matching, loaded in the background: the
  /// sheet opens at once and the suggestions appear when the read
  /// lands. A read that never lands just means no alias suggestions.
  final Future<Map<String, String>> aliasesFuture;

  const _LinkCustomerSheet({
    required this.amount,
    required this.customersStream,
    required this.quickLedgersStream,
    required this.aliasesFuture,
  });

  @override
  State<_LinkCustomerSheet> createState() => _LinkCustomerSheetState();
}

class _LinkCustomerSheetState extends State<_LinkCustomerSheet> {
  String _query = '';
  String _quickName = '';

  /// Alias memory once loaded (empty until then — matching still
  /// works, via the fuzzy scorer, without it).
  Map<String, String> _aliases = {};

  @override
  void initState() {
    super.initState();
    widget.aliasesFuture.then((loaded) {
      if (mounted) setState(() => _aliases = loaded);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.7,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Link ${AppDateUtils.formatCurrency(widget.amount)} to…',
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(CupertinoIcons.xmark_circle),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const Divider(),
          TextField(
            style: const TextStyle(color: AppTheme.textPrimary),
            decoration: InputDecoration(
              hintText: 'Search by name or phone…',
              prefixIcon: const Icon(
                CupertinoIcons.search,
                color: AppTheme.textSecondary,
              ),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(
                        CupertinoIcons.xmark_circle_fill,
                        color: AppTheme.textSecondary,
                      ),
                      onPressed: () => setState(() => _query = ''),
                    )
                  : null,
            ),
            onChanged: (val) => setState(() => _query = val),
          ),
          const SizedBox(height: 8),
          // Quick khata: name only, no customer record. The typed
          // name becomes a quick ledger; the debt is tracked under
          // just this name and can be made a full customer later
          // from the Khata screen.
          TextField(
            style: const TextStyle(color: AppTheme.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Quick khata name (no customer needed)…',
              prefixIcon: Icon(
                CupertinoIcons.bolt,
                color: AppTheme.textSecondary,
              ),
            ),
            onChanged: (val) => setState(() => _quickName = val),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: QuickKhata.normalizeName(_quickName).isEmpty
                  ? null
                  : () {
                      final displayName =
                          QuickKhata.normalizeName(_quickName);
                      Navigator.pop(
                        context,
                        QuickKhata.asCustomer(
                          key: QuickKhata.keyForName(displayName),
                          displayName: displayName,
                        ),
                      );
                    },
              child: Text(
                _quickName.trim().isEmpty
                    ? 'Type a name for quick khata'
                    : 'Use "$_quickName" for Quick Khata',
                style: const TextStyle(
                  color: AppTheme.primaryCyan,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const Divider(),
          Expanded(
            child: StreamBuilder<List<CustomerModel>>(
              stream: widget.customersStream,
              builder: (context, snap) {
                return StreamBuilder<List<QuickKhataLedger>>(
                  stream: widget.quickLedgersStream,
                  builder: (context, quickSnap) {
                    final allCustomers = QuickKhata.mergeRows(
                      customers: snap.data ?? const [],
                      ledgers: quickSnap.data ?? const [],
                    );
                    // Alias/fuzzy match on the typed text (the photo
                    // flow's resolver): a clear match is offered
                    // first; close rivals are offered as picks.
                    final match = _query.trim().isEmpty
                        ? const KhataPhotoPersonMatch()
                        : resolveKhataPhotoPerson(
                            writtenName: _query.trim(),
                            aliases: _aliases,
                            customers: allCustomers,
                          );
                    final q = _query.trim().toLowerCase();
                    final filtered = q.isEmpty
                        ? allCustomers
                        : allCustomers
                            .where(
                              (c) =>
                                  c.name.toLowerCase().contains(q) ||
                                  c.phone.toLowerCase().contains(q),
                            )
                            .toList();
                    final pinned = <CustomerModel>[
                      if (match.customer != null) match.customer!,
                      ...match.candidates,
                    ];
                    final pinnedKeys =
                        pinned.map((c) => c.dbKey).toSet();
                    final rest = filtered
                        .where((c) => !pinnedKeys.contains(c.dbKey))
                        .toList();
                    final rows = [...pinned, ...rest];
                    if (rows.isEmpty) {
                      return Center(
                        child: Text(
                          q.isEmpty
                              ? 'No customers yet.'
                              : 'No customer matches "$_query".',
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final c = rows[i];
                        final isMatch = pinnedKeys.contains(c.dbKey);
                        return ListTile(
                          leading: Icon(
                            isMatch
                                ? CupertinoIcons.checkmark_seal_fill
                                : CupertinoIcons.person_fill,
                            color: isMatch
                                ? AppTheme.primaryCyan
                                : AppTheme.textPrimary,
                          ),
                          title: Text(
                            c.name,
                            style: const TextStyle(
                              color: AppTheme.textPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            c.phone.isEmpty
                                ? 'Udhaar: ${AppDateUtils.formatCurrency(c.balance)}'
                                : '${c.phone} • Udhaar: ${AppDateUtils.formatCurrency(c.balance)}',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          onTap: () => Navigator.pop(context, c),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

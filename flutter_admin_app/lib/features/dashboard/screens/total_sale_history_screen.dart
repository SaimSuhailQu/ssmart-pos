import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/day_udhaar_screen.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

/// Total Sale history (v2.7.32): the days behind the hero number,
/// recent first. Each row shows the day's Total Sale and the same
/// three-addend breakdown line plus the of-which udhaar line the hero
/// shows, so any day's big number can be checked at a glance. Opens
/// from a long-press on the Total Sale hero. The rows are computed
/// once by the dashboard ([totalSaleHistory]) and passed in — this
/// screen reads no streams and computes nothing.
///
/// The closing records themselves live on the Daily Closing screen;
/// the "View closing records" action below the list goes there.
class TotalSaleHistoryScreen extends StatelessWidget {
  final List<TotalSaleHistoryRow> rows;

  const TotalSaleHistoryScreen({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    // Pattern-in-cards toggle rebuilds this screen live.
    PatternInCardsScope.of(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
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
          'Total Sale History',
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
        actions: [
          IconButton(
            icon: const Icon(
              CupertinoIcons.calendar,
              color: GraphiteTheme.platinumLight,
            ),
            tooltip: 'View closing records',
            onPressed: () =>
                graphitePush(context, const DailyClosingsScreen()),
          ),
        ],
      ),
      body: rows.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(AppTheme.spacingXL),
                child: Text(
                  'No sale days recorded yet.',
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
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index == rows.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          graphitePush(context, const DailyClosingsScreen()),
                      icon: const Icon(CupertinoIcons.calendar, size: 15),
                      label: const Text('View closing records'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GraphiteTheme.platinumLight,
                        side: const BorderSide(
                          color: GraphiteTheme.cardBorderHi,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  );
                }
                final row = rows[index];
                final isToday = row.day == today;
                final isYesterday =
                    row.day == today.subtract(const Duration(days: 1));
                final dateLabel = isToday
                    ? 'Today'
                    : isYesterday
                        ? 'Yesterday'
                        : _dateLabel(row.day);
                final total = row.totals.totalSale;
                // Tapping a row opens the day-udhaar verification list
                // for that day: the entries behind its of-which line.
                // The sale decomposition above it stays exactly as
                // spec'd; the wasool line below it reconciles the
                // drawer/online totals from the same day model.
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => graphitePush(
                      context,
                      DayUdhaarScreen(
                        day: row.day,
                        breakdown: row.udhaarBreakdown,
                      ),
                    ),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: GraphiteTheme.cardDecoration,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  dateLabel,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: GraphiteTheme.ink,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  AppDateUtils.formatCurrency(total),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: total > 0
                                        ? GraphiteTheme.success
                                        : GraphiteTheme.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            row.totals.breakdownLine(
                              AppDateUtils.formatAmount,
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: GraphiteTheme.slate,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            row.totals.ofWhichUdhaarLine(
                              AppDateUtils.formatAmount,
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: GraphiteTheme.slate,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            row.totals.inflowReconciliationLine(
                              AppDateUtils.formatAmount,
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: GraphiteTheme.slate,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            row.totals.outflowReconciliationLine(
                              AppDateUtils.formatAmount,
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: GraphiteTheme.slate,
                            ),
                          ),
                          // v2.7.96: the day's pool transfers — deposits,
                          // withdrawals, owner draws — so no money
                          // movement is missing from the card. Display
                          // only; it never changes the figures above.
                          if (row.totals
                              .transfersLine(AppDateUtils.formatAmount)
                              .isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              row.totals.transfersLine(
                                AppDateUtils.formatAmount,
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: GraphiteTheme.slate,
                              ),
                            ),
                          ],
                          // v2.7.97: the drawer/pile split of the closing
                          // cash balance — the drawer (today's cash) and
                          // the pile (saved/previous cash) are always two
                          // separate numbers, never one merged total.
                          // The balance comes from the row's true
                          // carried-forward figure (see
                          // TotalSaleHistoryRow.closingCashBalance).
                          if (row.totals
                              .balancesLine(
                                AppDateUtils.formatAmount,
                                row.closingCashBalance,
                              )
                              .isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              row.totals.balancesLine(
                                AppDateUtils.formatAmount,
                                row.closingCashBalance,
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: GraphiteTheme.slate,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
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

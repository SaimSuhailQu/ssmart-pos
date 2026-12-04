import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/loading_indicator.dart';

/// Bottom sheet behind the Total Online / Total Offline taps (v2.7.32).
/// Loads the day's Daily Cash summary — the same shared computation
/// as the Daily Closing card, with the online section included — and
/// renders it through [CashDetailView]. The sheet owns its stream:
/// one fresh instance per opening, created once in initState, never
/// in build().
class CashDetailSheet extends StatefulWidget {
  final DateTime day;
  final CashDetailSide side;

  const CashDetailSheet({super.key, required this.day, required this.side});

  @override
  State<CashDetailSheet> createState() => _CashDetailSheetState();
}

class _CashDetailSheetState extends State<CashDetailSheet> {
  late final Stream<DailyCashSummary> _summaryStream;

  @override
  void initState() {
    super.initState();
    _summaryStream =
        context.read<FirebaseService>().getDailyCashDetailStream(widget.day);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DailyCashSummary>(
      stream: _summaryStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Could not load the day\'s cash detail.',
              style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: AppLoadingIndicator(message: 'Loading cash detail...'),
          );
        }
        return CashDetailView(summary: snapshot.data!, side: widget.side);
      },
    );
  }
}

/// Opens the Online/Offline cash detail for [day] as a bottom sheet
/// in the existing card theme. The sheet is scroll-controlled with a
/// drag handle so the full breakdown stays reachable on small
/// screens.
Future<void> showCashDetailSheet(
  BuildContext context, {
  required DateTime day,
  required CashDetailSide side,
}) async {
  await Haptics.tap();
  if (!context.mounted) return;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: GraphiteTheme.screenBase,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 10,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 28,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: GraphiteTheme.slateDim,
              ),
            ),
            const SizedBox(height: 16),
            CashDetailSheet(day: day, side: side),
          ],
        ),
      ),
    ),
  );
}

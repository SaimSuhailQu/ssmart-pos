import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';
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
/// in the existing card theme. The sheet body is [CashDetailSheetBody],
/// which owns the scroll linkage and the three ways back (v2.7.69):
/// a visible close button, slide-down to dismiss, and the iOS-style
/// left-edge swipe.
Future<void> showCashDetailSheet(
  BuildContext context, {
  required DateTime day,
  required CashDetailSide side,
}) async {
  // Fire-and-forget: the haptic tick must never gate opening the sheet
  // (an awaited platform-channel future would stall the open if the
  // channel ever hangs).
  unawaited(Haptics.tap());
  if (!context.mounted) return;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    // v2.7.233: themed surface inside (ASCII design + card
    // gradient, pattern-in-cards respected) — no opaque fill.
    backgroundColor: Colors.transparent,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => CashDetailSheetBody(
      child: CashDetailSheet(day: day, side: side),
    ),
  );
}

/// Sheet chrome for the cash detail (v2.7.69): the scrollable content
/// plus the three ways back. The same builder serves both sides
/// ([CashDetailSide.cash] and [CashDetailSide.online]). Public so
/// widget tests can pump the chrome directly with a constructed
/// summary, without the Firebase stream behind [CashDetailSheet].
///
/// 1. **Close button** — an X overlaid at the top right, so the
///    content layout below does not shift.
/// 2. **Slide-down to dismiss** — the content scrolls through a
///    [DraggableScrollableSheet] with its scroll controller linked,
///    so a downward drag at the top of the content dismisses the
///    sheet instead of being swallowed by the scroll view.
/// 3. **Left-edge swipe** — the iOS-style back swipe: a rightward
///    drag that starts within [_edgeWidth] of the left edge
///    dismisses the sheet on release past [_swipeDismissThreshold].
///    The horizontal recognizer only wins drags that are
///    predominantly horizontal, so vertical scrolling and taps pass
///    through untouched.
class CashDetailSheetBody extends StatefulWidget {
  final Widget child;

  const CashDetailSheetBody({super.key, required this.child});

  @override
  State<CashDetailSheetBody> createState() => _CashDetailSheetBodyState();
}

class _CashDetailSheetBodyState extends State<CashDetailSheetBody> {
  static const _edgeWidth = 28.0;
  static const _swipeDismissThreshold = 60.0;

  bool _edgeSwipe = false;
  double _edgeSwipeDx = 0;
  double _headerDragDy = 0;

  void _close() {
    Haptics.tap();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Stack(
        children: [
          DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.92,
            minChildSize: 0.5,
            maxChildSize: 1.0,
            builder: (ctx, scrollController) => ThemedSheetSurface(
              child: GestureDetector(
              onHorizontalDragStart: (details) {
                _edgeSwipe = details.globalPosition.dx <= _edgeWidth;
                _edgeSwipeDx = 0;
              },
              onHorizontalDragUpdate: (details) {
                if (_edgeSwipe) _edgeSwipeDx += details.delta.dx;
              },
              onHorizontalDragEnd: (_) {
                if (_edgeSwipe && _edgeSwipeDx >= _swipeDismissThreshold) {
                  _close();
                }
                _edgeSwipe = false;
                _edgeSwipeDx = 0;
              },
              onHorizontalDragCancel: () {
                _edgeSwipe = false;
                _edgeSwipeDx = 0;
              },
              child: SingleChildScrollView(
                controller: scrollController,
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 10,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 28,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Drag handle: a downward drag here always
                    // dismisses, whatever the sheet physics do with
                    // drags that start on the scrollable content.
                    // The 20px zone keeps the previous header height,
                    // so the content below does not shift.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragStart: (_) => _headerDragDy = 0,
                      onVerticalDragUpdate: (details) {
                        _headerDragDy += details.delta.dy;
                      },
                      onVerticalDragEnd: (_) {
                        if (_headerDragDy > 60) _close();
                        _headerDragDy = 0;
                      },
                      onVerticalDragCancel: () => _headerDragDy = 0,
                      child: SizedBox(
                        height: 20,
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(2),
                              color: GraphiteTheme.slateDim,
                            ),
                          ),
                        ),
                      ),
                    ),
                    widget.child,
                  ],
                ),
              ),
              ),
            ),
          ),
          // Visible close button, overlaid so the content layout
          // below does not shift. IconButton's 48px hit area clears
          // the 44pt minimum.
          Positioned(
            top: 6,
            right: 8,
            child: IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Close',
              color: GraphiteTheme.slate,
              onPressed: _close,
            ),
          ),
        ],
      ),
    );
  }
}

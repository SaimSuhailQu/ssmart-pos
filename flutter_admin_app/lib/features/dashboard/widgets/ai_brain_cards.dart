/// Dashboard Variant B widgets (v2.7.100): the AI brain's cards.
///
/// Presentational only — every figure arrives precomputed from
/// [BrainDayData] via the pure brain module ([ai_brain.dart]), so
/// these widgets never compute money themselves. The layout follows
/// the picked mockup: Ask bar, plain-words summary, anomaly flags,
/// "Today at a glance", "Today's cash vs saved cash", the cash-check
/// strip, and the pile row. The numbers on screen are the live day
/// model, never the mockup's fixed text.
library;

import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_bill_photo.dart';
import 'package:ssmart_pos_admin/core/brain/brain_morning_brief.dart';
import 'package:ssmart_pos_admin/core/brain/brain_search.dart';
import 'package:ssmart_pos_admin/core/commands/ai_interpreter.dart';
import 'package:ssmart_pos_admin/core/brain/brain_shop.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';

/// Amber used for "look at this" flags (the same amber as the
/// items-to-bring banner).
const Color _brainAmber = Color(0xFFF59E0B);

/// Renders [text] with every "Rs. 28,330" occurrence bold and green,
/// so the figures stand out of the plain-words sentences.
Widget buildMoneyRichText(String text, {required TextStyle style}) {
  final money = RegExp(r'Rs\. -?[\d,]+(\.\d+)?');
  final spans = <TextSpan>[];
  var start = 0;
  for (final m in money.allMatches(text)) {
    if (m.start > start) {
      spans.add(TextSpan(text: text.substring(start, m.start), style: style));
    }
    spans.add(TextSpan(
      text: m.group(0),
      style: style.copyWith(
        fontWeight: FontWeight.w800,
        color: GraphiteTheme.success,
      ),
    ));
    start = m.end;
  }
  if (start < text.length) {
    spans.add(TextSpan(text: text.substring(start), style: style));
  }
  return RichText(text: TextSpan(children: spans));
}

Widget _aiChip() {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: GraphiteTheme.success.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(
        color: GraphiteTheme.success.withValues(alpha: 0.45),
      ),
    ),
    child: const Text(
      'AI',
      style: TextStyle(
        color: GraphiteTheme.success,
        fontSize: 10,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}

/// The small (i) circle in a card header (Variant S1, v2.7.104):
/// tap it for "About this section". The old "?" circles on every
/// row are gone — the workings live in the caption under the total
/// and in a tap on the row itself.
class _InfoCircle extends StatelessWidget {
  final VoidCallback onTap;

  const _InfoCircle({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: GraphiteTheme.slate.withValues(alpha: 0.5),
          ),
        ),
        alignment: Alignment.center,
        child: const Text(
          'i',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: GraphiteTheme.slate,
          ),
        ),
      ),
    );
  }
}

/// The "Why?" caption under a section total (Variant S1, v2.7.104):
/// the Daily Closing card's wasool-caption style — a plain
/// paragraph in slate with a bold "Why?", not the old grey box.
Widget _whyCaption(String body) {
  return Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: RichText(
      text: TextSpan(
        children: [
          const TextSpan(
            text: 'Why? ',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: GraphiteTheme.ink,
              height: 1.4,
            ),
          ),
          TextSpan(
            text: body,
            style: const TextStyle(
              fontSize: 13,
              color: GraphiteTheme.slate,
              height: 1.4,
            ),
          ),
        ],
      ),
    ),
  );
}

/// The Ask bar: a tap opens the Ask sheet. The bar itself never takes
/// text — the sheet owns the field, so the keyboard never fights the
/// scrolling dashboard.
class BrainAskBar extends StatelessWidget {
  final VoidCallback onTap;

  const BrainAskBar({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: GraphiteTheme.cardSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: GraphiteTheme.cardBorder),
        ),
        child: Row(
          children: [
            const Text(
              '✦',
              style: TextStyle(
                color: GraphiteTheme.success,
                fontSize: 16,
              ),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Tell me what happened — I\'ll handle it',
                style: TextStyle(color: GraphiteTheme.slate, fontSize: 14),
              ),
            ),
            _aiChip(),
          ],
        ),
      ),
    );
  }
}

/// The plain-words summary card: the whole day in one paragraph.
class AiSummaryCard extends StatelessWidget {
  final String text;

  const AiSummaryCard({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: GraphiteTheme.cardDecoration,
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'AI SUMMARY — IN PLAIN WORDS',
            style: GraphiteTheme.sectionLabel,
          ),
          const SizedBox(height: 8),
          buildMoneyRichText(
            text,
            style: const TextStyle(
              fontSize: 15,
              color: GraphiteTheme.ink,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

/// The anomaly card: one or more flags, worst first. Amber border
/// when every flag is amber; red border when any flag is red (money
/// missing, or the pile cannot fund the payouts).
class BrainFlagsCard extends StatelessWidget {
  final List<BrainFlag> flags;

  const BrainFlagsCard({super.key, required this.flags});

  @override
  Widget build(BuildContext context) {
    final worstRed =
        flags.any((f) => f.severity == BrainFlagSeverity.red);
    final accent = worstRed ? GraphiteTheme.danger : _brainAmber;
    return Container(
      // v2.7.218: alert card shares the card gradient/alpha;
      // red/amber accent border keeps warning semantics.
      decoration: GraphiteTheme.surfaceCardDecoration(
        radius: 18,
        borderColor: accent.withValues(alpha: 0.5),
      ),
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.25),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  '!',
                  style: TextStyle(
                    color: accent,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                flags.length == 1
                    ? 'One thing to check'
                    : '${flags.length} things to check',
                style: TextStyle(
                  color: accent,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < flags.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _BrainFlagRow(flag: flags[i]),
          ],
        ],
      ),
    );
  }
}

/// One flag row, shared by [BrainFlagsCard] and the statement's
/// closing card footer: the severity-coloured "!" plus the title in
/// the same colour, the detail in slate below. The title carries the
/// exact figures; the detail carries the consequence.
class _BrainFlagRow extends StatelessWidget {
  final BrainFlag flag;

  const _BrainFlagRow({required this.flag});

  @override
  Widget build(BuildContext context) {
    final accent = flag.severity == BrainFlagSeverity.red
        ? GraphiteTheme.danger
        : _brainAmber;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.25),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                '!',
                style: TextStyle(
                  color: accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                flag.title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Padding(
          padding: const EdgeInsets.only(left: 28),
          child: Text(
            flag.detail,
            style: const TextStyle(
              fontSize: 13,
              color: GraphiteTheme.slate,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

/// A detail sub-card of the Daily Statement (Variant S1,
/// v2.7.104): one section's full rows in the Daily Closing card's
/// style — plain label-value rows, a small-caps header with an (i)
/// for "About this section", no "?" circles anywhere, no grey
/// sublabels under rows. The section total's workings are a caption
/// paragraph under the total, always visible; tapping any other row
/// toggles that row's workings as the same caption under the row,
/// so no working is ever removed, only tucked away. The flags
/// render at the bottom of the card, below a divider — the
/// statement's closing card carries the pile/shortage flags here,
/// where the count happened, instead of a separate flags card.
/// Null or empty renders no footer.
class BrainFiguresCard extends StatefulWidget {
  final String title;
  final List<BrainFigure> figures;

  /// Optional trailing action in the header ("History").
  final String? headerActionLabel;
  final VoidCallback? onHeaderAction;

  /// The header (i) dialog: what the card's figures are.
  final String cardWhyTitle;
  final String cardWhyBody;

  /// Flags rendered at the bottom of the card, below a divider.
  final List<BrainFlag>? footerFlags;

  /// Extra content below the total's workings caption — the closing
  /// SALE detail's wasool caption and Copy Note button (v2.7.109).
  /// Null on every other card.
  final Widget? footer;

  const BrainFiguresCard({
    super.key,
    required this.title,
    required this.figures,
    this.headerActionLabel,
    this.onHeaderAction,
    required this.cardWhyTitle,
    required this.cardWhyBody,
    this.footerFlags,
    this.footer,
  });

  @override
  State<BrainFiguresCard> createState() => _BrainFiguresCardState();
}

class _BrainFiguresCardState extends State<BrainFiguresCard> {
  /// The row whose workings are open, or -1 for none open. The
  /// total row's workings are always shown as the caption under
  /// the total, so tapping it toggles nothing.
  int _openIndex = -1;

  void _toggle(int index) {
    Haptics.fire(Haptics.tap());
    setState(() {
      _openIndex = _openIndex == index ? -1 : index;
    });
  }

  void _showCardWhy() {
    showCupertinoDialog(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(widget.cardWhyTitle),
        content: Text(widget.cardWhyBody),
        actions: [
          CupertinoDialogAction(
            child: const Text('OK'),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The section total is the highlighted row (the last row in
    // every statement section); its workings are the caption under
    // the total, always visible.
    final totalIndex = widget.figures.lastIndexWhere((f) => f.highlight);
    return Container(
      decoration: GraphiteTheme.cardDecoration,
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title.toUpperCase(),
                  style: GraphiteTheme.sectionLabel,
                ),
              ),
              if (widget.headerActionLabel != null) ...[
                GestureDetector(
                  onTap: widget.onHeaderAction,
                  child: Text(
                    widget.headerActionLabel!,
                    style: const TextStyle(
                      color: GraphiteTheme.platinum,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              _InfoCircle(onTap: _showCardWhy),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < widget.figures.length; i++) ...[
            if (i > 0)
              Container(height: 1, color: GraphiteTheme.cardBorder),
            _figureRow(widget.figures[i], i, i == totalIndex),
          ],
          if (totalIndex >= 0) ...[
            Container(height: 1, color: GraphiteTheme.cardBorder),
            _whyCaption(widget.figures[totalIndex].whyBody),
          ],
          if (widget.footer != null) ...[
            const SizedBox(height: 10),
            Container(height: 1, color: GraphiteTheme.cardBorder),
            const SizedBox(height: 10),
            widget.footer!,
          ],
          if (widget.footerFlags != null &&
              widget.footerFlags!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(height: 1, color: GraphiteTheme.cardBorder),
            const SizedBox(height: 10),
            for (var i = 0; i < widget.footerFlags!.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _BrainFlagRow(flag: widget.footerFlags![i]),
            ],
          ],
        ],
      ),
    );
  }

  Widget _figureRow(BrainFigure fig, int index, bool isTotal) {
    final open = _openIndex == index && !isTotal;
    final valueColor = fig.value == null
        ? GraphiteTheme.slateDim
        : fig.bad
            ? GraphiteTheme.danger
            : fig.highlight
                ? GraphiteTheme.success
                : GraphiteTheme.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The total's workings are already the caption below it;
          // tapping any other row toggles that row's workings.
          onTap: isTotal ? null : () => _toggle(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    fig.label,
                    style: TextStyle(
                      fontSize: fig.highlight ? 16 : 15,
                      fontWeight: fig.highlight
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: GraphiteTheme.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  fig.value == null
                      ? '—'
                      : AppDateUtils.formatAmount(fig.value!),
                  style: TextStyle(
                    fontSize: fig.highlight ? 19 : 16,
                    fontWeight: FontWeight.w800,
                    color: valueColor,
                  ),
                ),
                if (fig.badge != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: fig.badgeMuted
                          ? GraphiteTheme.cardSurface
                          : GraphiteTheme.success.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: fig.badgeMuted
                            ? GraphiteTheme.cardBorder
                            : GraphiteTheme.success.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      fig.badge!,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: fig.badgeMuted
                            ? GraphiteTheme.slate
                            : GraphiteTheme.success,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (open) _whyCaption(fig.whyBody),
      ],
    );
  }
}

/// The Daily Statement summary (Variant S1, v2.7.104): the four
/// section totals as one compact card in the Daily Closing card's
/// style — plain label-value rows, a small-caps SUMMARY header with
/// an (i), and a hint line at the bottom. This is the statement's
/// default view: long-pressing (or tapping) a line opens that
/// section's full detail via [onToggleSection]; the detail cards
/// live below this card and are owned by the screen, so several can
/// be open at once. [openSections] carries the indices currently
/// open. The figures are the section totals from
/// [brainStatementSummaryFigures] — the same numbers the detail
/// cards total to, never a second computation.
///
/// The Daily Closing summary (v2.7.109) shares this card with five
/// lines instead of four: [hintText] and [aboutBody] let it say
/// "Tap a line" (the closing opens on tap, the user's word) and
/// describe five lines instead of four. Nothing else differs — same
/// rows, same chevrons, same tap/long-press.
class BrainStatementSummaryCard extends StatelessWidget {
  final List<BrainFigure> figures;

  /// Indices of the sections whose detail card is open below.
  final Set<int> openSections;

  /// Called on tap or long-press of a summary line, with the
  /// line's index (0 sale, 1 cash in, 2 cash out, 3 closing).
  final ValueChanged<int> onToggleSection;

  /// The hint line at the bottom of the card.
  final String hintText;

  /// The (i) dialog body: what the summary lines are.
  final String aboutBody;

  const BrainStatementSummaryCard({
    super.key,
    required this.figures,
    required this.openSections,
    required this.onToggleSection,
    this.hintText = 'Long-press a line to open its full detail.',
    this.aboutBody = 'The day in four lines: what you sold, what came in, '
        'what went out, and what is left. Long-press a line to '
        'open its full detail — every row, its workings, and any '
        'flags — and long-press it again to close it.',
  });

  void _showSummaryWhy(BuildContext context) {
    showCupertinoDialog(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('About this summary'),
        content: Text(aboutBody),
        actions: [
          CupertinoDialogAction(
            child: const Text('OK'),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: GraphiteTheme.cardDecoration,
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'SUMMARY',
                  style: GraphiteTheme.sectionLabel,
                ),
              ),
              _InfoCircle(onTap: () => _showSummaryWhy(context)),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < figures.length; i++) ...[
            if (i > 0)
              Container(height: 1, color: GraphiteTheme.cardBorder),
            _summaryRow(figures[i], i),
          ],
          const SizedBox(height: 10),
          Container(height: 1, color: GraphiteTheme.cardBorder),
          const SizedBox(height: 8),
          Text(
            hintText,
            style: const TextStyle(
              fontSize: 12,
              color: GraphiteTheme.slate,
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(BrainFigure fig, int index) {
    final valueColor = fig.value == null
        ? GraphiteTheme.slateDim
        : fig.bad
            ? GraphiteTheme.danger
            : fig.highlight
                ? GraphiteTheme.success
                : GraphiteTheme.ink;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onToggleSection(index),
      onLongPress: () => onToggleSection(index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                fig.label,
                style: TextStyle(
                  fontSize: fig.highlight ? 16 : 15,
                  fontWeight:
                      fig.highlight ? FontWeight.w800 : FontWeight.w600,
                  color: GraphiteTheme.ink,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              fig.value == null
                  ? '—'
                  : AppDateUtils.formatAmount(fig.value!),
              style: TextStyle(
                fontSize: fig.highlight ? 19 : 16,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              openSections.contains(index)
                  ? CupertinoIcons.chevron_down
                  : CupertinoIcons.chevron_right,
              size: 14,
              color: GraphiteTheme.slate,
            ),
          ],
        ),
      ),
    );
  }
}

/// The cash-check strip: drawer + pile = closing, in one line. Green
/// when the check passes; amber when a flag says otherwise.
class BrainCashCheckStrip extends StatelessWidget {
  final String text;
  final bool ok;

  const BrainCashCheckStrip({
    super.key,
    required this.text,
    required this.ok,
  });

  @override
  Widget build(BuildContext context) {
    final color = ok ? GraphiteTheme.success : _brainAmber;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              ok ? '✓' : '!',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The pile row under the cash-check strip. Three states, never a
/// false alarm: no counted pile yet → the prompt to count it; counted
/// and matching → the green confirmation; counted and mismatching →
/// only "tap to recount" (the flag card carries the message).
class BrainPileRow extends StatelessWidget {
  final double pile;
  final double? countedPile;
  final String? matchText;
  final VoidCallback onCountPile;

  const BrainPileRow({
    super.key,
    required this.pile,
    required this.countedPile,
    required this.matchText,
    required this.onCountPile,
  });

  @override
  Widget build(BuildContext context) {
    final String text;
    final Color color;
    if (matchText != null) {
      text = '$matchText Tap to recount.';
      color = GraphiteTheme.success;
    } else if (countedPile != null) {
      text = 'Tap to recount the pile.';
      color = GraphiteTheme.slate;
    } else {
      text =
          'Counted the saved pile? Tap here to check it against the app\'s ${AppDateUtils.formatCurrency(pile)}.';
      color = GraphiteTheme.slate;
    }
    return GestureDetector(
      onTap: onCountPile,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: color, fontSize: 12.5),
        ),
      ),
    );
  }
}

/// The Ask sheet: a field, three suggestion chips, and the answer.
/// Stays open for follow-up questions; the answer says whether it
/// came on-device or from Gemini.
/// Opens the Ask sheet (v2.7.110, the alive brain).
///
/// [initialQuestion] pre-fills the bar and submits it at once — the
/// watch banner uses it to open the sheet on a flag's question.
/// [onConfirmEntry] runs when the shopkeeper taps Confirm on an
/// understood entry: it must execute the entry through the shared
/// executor and return true when the write landed. The sheet never
/// writes anything itself.
/// [onBillPhoto] (v2.7.133, bill photo) reads a photographed bill:
/// it takes the photo bytes, runs the vision read, matches the
/// vendor, and returns the understood entry — or null when no AI
/// key is saved. It throws the real failure (see
/// [AiCommandInterpreter.readBillPhoto]) so the sheet can name it
/// and offer a retry from the kept photo.
Future<void> showBrainAskSheet(
  BuildContext context, {
  required Future<BrainAnswer> Function(String question) onAsk,
  String? initialQuestion,
  Future<bool> Function(ParsedCommand entry)? onConfirmEntry,
  Future<ParsedCommand?> Function(List<int> bytes)? onBillPhoto,

  /// Search by words (v2.7.137): a tap on a found record opens the
  /// record's own screen. The sheet closes itself before this runs.
  void Function(BrainSearchResult result)? onOpenSearchResult,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (context) => ThemedSheetSurface(child: _BrainAskSheet(
      onAsk: onAsk,
      initialQuestion: initialQuestion,
      onConfirmEntry: onConfirmEntry,
      onBillPhoto: onBillPhoto,
      onOpenSearchResult: onOpenSearchResult,
    )),
  );
}

/// The watch banner (v2.7.110): one thing the assistant noticed, in
/// plain words, visible without opening anything. Tapping it opens
/// the Ask sheet on the item's question. Red for money that does not
/// add up, amber for things to look at.
class BrainWatchBanner extends StatelessWidget {
  final BrainWatchItem item;
  final VoidCallback onTap;

  const BrainWatchBanner({super.key, required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final red = item.severity == BrainFlagSeverity.red;
    final color = red ? GraphiteTheme.danger : _brainAmber;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Icon(
              red
                  ? CupertinoIcons.exclamationmark_triangle_fill
                  : CupertinoIcons.bell_fill,
              color: color,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(
                      color: GraphiteTheme.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.detail,
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'Check it',
              style: TextStyle(
                color: GraphiteTheme.platinumLight,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Icon(
              CupertinoIcons.chevron_right,
              color: GraphiteTheme.platinumLight,
              size: 15,
            ),
          ],
        ),
      ),
    );
  }
}

/// The morning brief card (v2.7.129): the day's first thing —
/// yesterday's close, who owes, what's low, what's due, and any
/// live flags, in plain words. Presentational only: every line
/// arrives precomputed from [BrainMorningBrief], so the widget
/// never computes money itself. Dismissible — the ✕ hides it for
/// the day; tapping the card opens the Ask sheet on "morning
/// brief". Green, not amber or red: the brief is a summary, not a
/// warning — the warnings inside it keep their own colours on the
/// watch banner below.
class BrainMorningBriefCard extends StatelessWidget {
  final BrainMorningBrief brief;
  final VoidCallback onDismiss;
  final VoidCallback onTap;

  const BrainMorningBriefCard({
    super.key,
    required this.brief,
    required this.onDismiss,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: GraphiteTheme.success.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: GraphiteTheme.success.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  CupertinoIcons.sun_max_fill,
                  color: GraphiteTheme.success,
                  size: 18,
                ),
                const SizedBox(width: 8),
                const Text(
                  'Morning brief',
                  style: TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                _aiChip(),
                const Spacer(),
                IconButton(
                  onPressed: onDismiss,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  iconSize: 16,
                  icon: const Icon(
                    CupertinoIcons.xmark,
                    color: GraphiteTheme.slate,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final section in brief.sections) ...[
              _MorningBriefSectionRow(section: section),
              if (section != brief.sections.last)
                const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }
}

class _MorningBriefSectionRow extends StatelessWidget {
  final BrainMorningBriefSection section;

  const _MorningBriefSectionRow({required this.section});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          section.label,
          style: const TextStyle(
            color: GraphiteTheme.slate,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 1),
        buildMoneyRichText(
          section.text,
          style: const TextStyle(
            color: GraphiteTheme.ink,
            fontSize: 12.5,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

class _BrainAskSheet extends StatefulWidget {
  final Future<BrainAnswer> Function(String question) onAsk;
  final String? initialQuestion;
  final Future<bool> Function(ParsedCommand entry)? onConfirmEntry;
  final Future<ParsedCommand?> Function(List<int> bytes)? onBillPhoto;
  final void Function(BrainSearchResult result)? onOpenSearchResult;

  const _BrainAskSheet({
    required this.onAsk,
    this.initialQuestion,
    this.onConfirmEntry,
    this.onBillPhoto,
    this.onOpenSearchResult,
  });

  @override
  State<_BrainAskSheet> createState() => _BrainAskSheetState();
}

class _BrainAskSheetState extends State<_BrainAskSheet> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _amountController = TextEditingController();
  BrainAnswer? _answer;
  bool _thinking = false;

  /// The entry being confirmed, after any Change edits. Null while
  /// the answer is a plain question answer.
  ParsedCommand? _entry;

  bool _editingEntry = false;
  String? _editMethod;
  bool _confirming = false;
  bool _entryDone = false;
  String? _entryError;

  /// Bill photo (v2.7.133, step 10): the picked photo's bytes are
  /// kept while the sheet is open, so a failed read can be retried
  /// without retaking the photo. [_billChecked] is the shopkeeper's
  /// explicit review of the "?" fields — Confirm stays blocked
  /// until it is tapped when the read was unsure.
  List<int>? _billPhotoBytes;
  bool _billReading = false;
  bool _billChecked = false;
  String? _billError;

  /// Wasool channel ask (v2.7.120): 'cash' or 'online', null until
  /// picked — the card asks Cash or Online on every wasool instead
  /// of silently writing Cash. [_payOnlineMethod] is the picked
  /// online channel, defaulting to Bank Transfer like the khata
  /// dialog.
  String? _payChannel;
  String _payOnlineMethod = 'Bank Transfer';

  static const _suggestions = [
    'Morning brief',
    'How was today?',
    'Yesterday\'s cash?',
    'What is low on stock?',
    'Falak got 5000',
    'How much did I sell last week?',
    'What should I order?',
  ];

  /// Methods the Change step can pick. Wasool never offers
  /// 'Cash (Previous Day)' — money coming in has no source split —
  /// but does offer 'Card', a wasool channel (v2.7.120) like the
  /// khata dialog's online picker. A sale (v2.7.122) is the same:
  /// Cash or an online channel, never 'Cash (Previous Day)' — a
  /// sale is paid now, and previous-day cash is a money-out source.
  /// 'Khata (Udhaar)' is not offered for a sale: switching to
  /// credit needs a customer, and Change has no customer picker —
  /// retype the words with the customer instead. Other actions keep
  /// the six Pay-dialog methods.
  static List<String> _methodsFor(CommandAction action) {
    const all = [
      'Cash',
      'Cash (Previous Day)',
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Cheque',
    ];
    if (action == CommandAction.khataWasool) {
      return [
        ...all.where((m) => m != 'Cash (Previous Day)'),
        'Card',
      ];
    }
    if (action == CommandAction.sale) {
      return [
        ...all.where((m) => m != 'Cash (Previous Day)'),
        'Card',
      ];
    }
    return all;
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuestion;
    if (initial != null && initial.trim().isNotEmpty) {
      _controller.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit(initial);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _submit(String raw) async {
    final question = raw.trim();
    if (question.isEmpty || _thinking) return;
    _focusNode.unfocus();
    setState(() {
      _thinking = true;
      _answer = null;
      _entry = null;
      _editingEntry = false;
      _entryDone = false;
      _entryError = null;
      _payChannel = null;
      _payOnlineMethod = 'Bank Transfer';
      _billChecked = false;
      _billError = null;
    });
    final answer = await widget.onAsk(question);
    if (!mounted) return;
    setState(() {
      _thinking = false;
      _answer = answer;
      if (answer.kind == BrainAnswerKind.entry && answer.entry != null) {
        _entry = answer.entry;
        _initPayChannel(answer.entry!);
      }
    });
  }

  /// Bill photo (v2.7.133, step 10): pick a photo of a vendor
  /// bill — camera or gallery, the same source sheet the vendor PO
  /// sheet uses — and read it. The bytes are kept while the sheet
  /// is open, so a failed read offers a retry without retaking.
  /// A photo is downscaled to 1200px at quality 75, the same as
  /// the PO sheet, so the vision call stays small.
  Future<void> _pickBillPhoto() async {
    final read = widget.onBillPhoto;
    if (read == null || _billReading) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => ThemedSheetSurface(
        topRadius: 16,
        child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: GraphiteTheme.cardBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Photograph a vendor bill',
                style: TextStyle(
                  color: GraphiteTheme.ink,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(
                  CupertinoIcons.camera_fill,
                  color: GraphiteTheme.success,
                ),
                title: const Text(
                  'Take Photo with Camera',
                  style: TextStyle(color: GraphiteTheme.ink),
                ),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(
                  CupertinoIcons.photo_fill,
                  color: GraphiteTheme.platinumLight,
                ),
                title: const Text(
                  'Choose from Photo Gallery',
                  style: TextStyle(color: GraphiteTheme.ink),
                ),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 75,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      setState(() {
        _billPhotoBytes = bytes;
      });
      await _readBillPhoto();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _billError = 'Could not pick the photo — $e';
      });
    }
  }

  /// Run the vision read on the kept photo bytes. Null from the
  /// callback means no AI key is saved; a throw carries the real
  /// failure, shown with a Retry that re-reads the kept bytes.
  Future<void> _readBillPhoto() async {
    final bytes = _billPhotoBytes;
    final read = widget.onBillPhoto;
    if (bytes == null || read == null || _billReading) return;
    _focusNode.unfocus();
    setState(() {
      _billReading = true;
      _thinking = true;
      _answer = null;
      _entry = null;
      _editingEntry = false;
      _entryDone = false;
      _entryError = null;
      _billChecked = false;
      _billError = null;
    });
    ParsedCommand? entry;
    Object? failure;
    try {
      entry = await read(bytes);
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() {
      _billReading = false;
      _thinking = false;
      if (failure != null) {
        _billError = AiCommandInterpreter.askBarMessage(failure);
      } else if (entry == null) {
        _billError =
            'Add a Gemini key in Settings → AI Settings to read bill photos.';
      } else {
        _entry = entry;
        _answer = BrainAnswer(
          text: entry.preview,
          kind: BrainAnswerKind.entry,
          entry: entry,
        );
        _initPayChannel(entry);
      }
    });
  }

  /// A tap on a candidate vendor for a photographed bill
  /// (v2.7.133): the bill takes the picked vendor. The read name
  /// stays in the sentence only until the pick — after it, the
  /// picked vendor's name is the entry's vendor.
  void _pickBillVendor(NameEntry vendor) {
    final entry = _entry;
    if (entry == null || entry.billLines.isEmpty) return;
    setState(() {
      _entry = entry.withBillVendor(vendor);
      _entryError = null;
    });
  }

  /// The "Add as new vendor" tap for a photographed bill
  /// (v2.7.133): the shopkeeper confirms the read name is a vendor
  /// the shop has no record for yet — the write creates the
  /// purchase order under that name. Never a guess: it takes the
  /// explicit tap.
  void _addBillNewVendor() {
    final entry = _entry;
    if (entry == null ||
        entry.billLines.isEmpty ||
        entry.entityName == null ||
        entry.entityName!.isEmpty) {
      return;
    }
    setState(() {
      _entry = entry.withBillNewVendor();
      _entryError = null;
    });
  }

  /// The payment ask starts from what the words named: a detected
  /// channel arrives pre-picked (and Change can still fix it); no
  /// channel named leaves it unpicked, and Confirm stays blocked
  /// until the shopkeeper picks Cash or Online. Wasool (v2.7.120)
  /// and sale (v2.7.122) share it — a khata sale never reaches it,
  /// its method is 'Khata (Udhaar)', not a channel.
  void _initPayChannel(ParsedCommand entry) {
    _payChannel = null;
    _payOnlineMethod = 'Bank Transfer';
    if (entry.action != CommandAction.khataWasool &&
        entry.action != CommandAction.sale) {
      return;
    }
    final method = entry.method;
    if (method == null || isKhataPaymentMethod(method)) return;
    const onlineChannels = {
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Card',
      'Cheque',
    };
    if (onlineChannels.contains(method)) {
      _payChannel = 'online';
      _payOnlineMethod = method;
    } else {
      _payChannel = 'cash';
    }
  }

  /// A Cash/Online tap on the wasool ask: the entry carries the
  /// picked channel at once, so the sentence and the Confirm write
  /// agree. Online defaults to Bank Transfer until a channel chip
  /// is tapped.
  void _pickPayChannel(String channel) {
    final entry = _entry;
    if (entry == null) return;
    setState(() {
      _payChannel = channel;
      _entry = entry.copyWith(
        method: channel == 'cash' ? 'Cash' : _payOnlineMethod,
      );
    });
  }

  /// An online-channel tap on the wasool ask.
  void _pickPayOnlineMethod(String method) {
    final entry = _entry;
    if (entry == null || _payChannel != 'online') return;
    setState(() {
      _payOnlineMethod = method;
      _entry = entry.copyWith(method: method);
    });
  }

  Future<void> _confirmEntry() async {
    final entry = _entry;
    final confirm = widget.onConfirmEntry;
    if (entry == null || confirm == null || _confirming) return;
    // v2.7.120: a wasool with no channel picked cannot confirm —
    // never silently write Cash. v2.7.122: the same for a sale, and
    // an ambiguous item must be picked first — never guessed.
    if (entry.action == CommandAction.sale &&
        entry.saleItems.any((item) => item.ambiguous)) {
      setState(() {
        _entryError = 'Pick which item you mean first.';
      });
      return;
    }
    // v2.7.133: a photographed bill cannot confirm until its
    // vendor is resolved and its "?" figures are checked — never
    // guessed into the wrong vendor or an unread figure.
    final billBlock = entry.billLines.isNotEmpty
        ? billPhotoNeedsReview(entry, checked: _billChecked)
        : null;
    if (billBlock != null) {
      setState(() {
        _entryError = billBlock;
      });
      return;
    }
    if ((entry.action == CommandAction.khataWasool ||
            entry.action == CommandAction.sale) &&
        entry.method == null) {
      setState(() {
        _entryError = entry.action == CommandAction.sale
            ? 'Please choose Cash or Online for this sale.'
            : 'Please choose Cash or Online for this wasool.';
      });
      return;
    }
    setState(() {
      _confirming = true;
      _entryError = null;
    });
    bool ok = false;
    try {
      ok = await confirm(entry);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _confirming = false;
        _entryError = e.toString().replaceFirst('Exception: ', '');
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _confirming = false;
      if (ok) {
        _entryDone = true;
      } else {
        _entryError = 'Not saved — the pile guard refused it.';
      }
    });
  }

  void _startEditEntry() {
    final entry = _entry;
    if (entry == null) return;
    _amountController.text = entry.amount == null
        ? ''
        : AppDateUtils.formatAmount(entry.amount!);
    // v2.7.120: a wasool with no channel picked starts the edit
    // with no method pre-selected — pre-selecting Cash here would
    // silently set it on Update. Other actions keep their default.
    // v2.7.122: a sale with no channel picked is the same — the
    // edit must not silently set Cash either.
    _editMethod = entry.action == CommandAction.khataWasool ||
            entry.action == CommandAction.sale
        ? entry.method
        : (entry.method ?? 'Cash');
    setState(() => _editingEntry = true);
  }

  void _applyEditEntry() {
    final entry = _entry;
    if (entry == null) return;
    final amount = double.tryParse(
      _amountController.text.replaceAll(',', '').trim(),
    );
    if (amount == null || amount <= 0) {
      setState(() => _entryError = 'Enter an amount first.');
      return;
    }
    // v2.7.120: a wasool still needs its channel picked in the
    // edit — Update with nothing picked must not silently keep
    // Cash. v2.7.122: a sale is the same.
    if ((entry.action == CommandAction.khataWasool ||
            entry.action == CommandAction.sale) &&
        _editMethod == null) {
      setState(() => _entryError = 'Choose Cash or Online first.');
      return;
    }
    // v2.7.122: a sale's amount IS its lines — the executor writes
    // the items, not the amount, so a changed total re-prices the
    // item (total / quantity, to the paisa) instead of being
    // silently ignored. The new total is the shopkeeper's own
    // figure, so the price is now from their words.
    var updated = entry.copyWith(amount: amount, method: _editMethod);
    if (entry.action == CommandAction.sale &&
        entry.saleItems.isNotEmpty) {
      final item = entry.saleItems.first;
      final unitPrice =
          double.parse((amount / item.quantity).toStringAsFixed(2));
      updated = updated.copyWith(
        saleItems: [
          item.copyWith(unitPrice: unitPrice, priceFromWords: true),
        ],
      );
    }
    // v2.7.133: a photographed bill's corrected total is the
    // shopkeeper's own figure — it no longer comes from the lines
    // added up, so the "total from the lines" note is cleared. The
    // lines stay as read; the total written is the corrected one.
    if (entry.billLines.isNotEmpty && entry.billTotalFromLines) {
      updated = updated.withBillTotalFromLines(false);
    }
    setState(() {
      _entry = updated;
      _editingEntry = false;
      _entryError = null;
    });
  }

  /// A tap on a candidate item (v2.7.122): the ambiguous sale takes
  /// the picked product. A spoken total stays spoken — the total
  /// does not change when the product does; a catalog-priced sale
  /// re-prices from the picked product's catalog price.
  void _pickSaleItem(ProductEntry candidate) {
    final entry = _entry;
    if (entry == null ||
        entry.action != CommandAction.sale ||
        entry.saleItems.isEmpty) {
      return;
    }
    final item = entry.saleItems.first;
    if (item.productId == candidate.id) return;
    final unitPrice =
        item.priceFromWords ? item.unitPrice : candidate.price;
    final total =
        double.parse((unitPrice * item.quantity).toStringAsFixed(2));
    setState(() {
      _entry = entry.copyWith(
        amount: total,
        entityName: candidate.name,
        entityId: candidate.id.toString(),
        saleItems: [
          item.copyWith(
            productId: candidate.id,
            productName: candidate.name,
            unitPrice: unitPrice,
            stock: candidate.stock,
            ambiguous: false,
            candidates: const [],
          ),
        ],
      );
      _entryError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: AppTheme.spacingM,
        right: AppTheme.spacingM,
        top: 10,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: GraphiteTheme.cardBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text(
                  'Ask the brain',
                  style: TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                _aiChip(),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              focusNode: _focusNode,
              autofocus: widget.initialQuestion == null,
              textInputAction: TextInputAction.send,
              onSubmitted: _submit,
              style: const TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 15,
              ),
              decoration: InputDecoration(
                hintText: 'Tell me what happened — I\'ll handle it',
                hintStyle: const TextStyle(color: GraphiteTheme.slateDim),
                filled: true,
                fillColor: GraphiteTheme.cardSurface,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                  borderSide: BorderSide(color: GraphiteTheme.cardBorder),
                ),
                enabledBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                  borderSide: BorderSide(color: GraphiteTheme.cardBorder),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                  borderSide: BorderSide(color: GraphiteTheme.platinum),
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // v2.7.133: photograph a vendor bill — the
                    // brain reads it and proposes the purchase
                    // order. Hidden when the sheet opened without a
                    // bill-photo reader (old call sites).
                    if (widget.onBillPhoto != null)
                      IconButton(
                        icon: const Icon(
                          CupertinoIcons.camera_fill,
                          color: GraphiteTheme.platinumLight,
                        ),
                        tooltip: 'Photograph a bill',
                        onPressed: _billReading ? null : _pickBillPhoto,
                      ),
                    IconButton(
                      icon: const Icon(
                        CupertinoIcons.arrow_up_circle_fill,
                        color: GraphiteTheme.platinumLight,
                      ),
                      onPressed: () => _submit(_controller.text),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _suggestions
                  .map(
                    (s) => GestureDetector(
                      onTap: () {
                        _controller.text = s;
                        _submit(s);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: GraphiteTheme.platinum.withValues(
                              alpha: 0.45,
                            ),
                          ),
                        ),
                        child: Text(
                          s,
                          style: const TextStyle(
                            color: GraphiteTheme.platinumLight,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            if (_thinking) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  const CupertinoActivityIndicator(),
                  const SizedBox(width: 10),
                  Text(
                    _billReading ? 'Reading the bill…' : 'Thinking…',
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ],
            // v2.7.133: a failed bill read names the real failure
            // and offers a retry from the kept photo — no retake
            // needed while this sheet is open.
            if (_billError != null && !_thinking) ...[
              const SizedBox(height: 16),
              Text(
                _billError!,
                style: const TextStyle(
                  color: GraphiteTheme.danger,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              if (_billPhotoBytes != null) ...[
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _readBillPhoto,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: GraphiteTheme.platinum),
                    foregroundColor: GraphiteTheme.platinumLight,
                  ),
                  child: const Text('Retry reading the photo'),
                ),
              ],
            ],
            if (_answer != null) ...[
              const SizedBox(height: 16),
              if (_entry != null)
                _EntryCard(
                  answer: _answer!,
                  entry: _entry!,
                  editing: _editingEntry,
                  editMethod: _editMethod,
                  amountController: _amountController,
                  confirming: _confirming,
                  done: _entryDone,
                  error: _entryError,
                  onMethodPicked: (m) => setState(() => _editMethod = m),
                  onStartEdit: _startEditEntry,
                  onApplyEdit: _applyEditEntry,
                  onCancelEdit: () => setState(() {
                    _editingEntry = false;
                    _entryError = null;
                  }),
                  onConfirm: _confirmEntry,
                  onCancel: () => Navigator.pop(context),
                  onDone: () => Navigator.pop(context),
                  payChannel: _payChannel,
                  payOnlineMethod: _payOnlineMethod,
                  onPayChannelPicked: _pickPayChannel,
                  onPayOnlineMethodPicked: _pickPayOnlineMethod,
                  onSaleItemPicked: _pickSaleItem,
                  billChecked: _billChecked,
                  onBillCheckedChanged: () => setState(
                    () => _billChecked = !_billChecked,
                  ),
                  onBillVendorPicked: _pickBillVendor,
                  onBillNewVendor: _addBillNewVendor,
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: GraphiteTheme.cardSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: GraphiteTheme.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildMoneyRichText(
                        _answer!.text,
                        style: const TextStyle(
                          color: GraphiteTheme.ink,
                          fontSize: 14.5,
                          height: 1.45,
                        ),
                      ),
                      // Search by words (v2.7.137): the found
                      // records, most recent first — a tap closes
                      // this sheet and opens the record's own
                      // screen. The list is never a dead end: every
                      // row carries where it opens.
                      if (_answer!.searchResults.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        ..._answer!.searchResults.map(
                          (r) => _SearchResultRow(
                            result: r,
                            onTap: widget.onOpenSearchResult == null
                                ? null
                                : () async {
                                    // v2.7.141: the sheet snaps shut first;
                                    // the record opens only after the
                                    // dismiss finishes.
                                    await dismissSheetPromptly(context);
                                    widget.onOpenSearchResult!(r);
                                  },
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        _answer!.viaNvidia
                            ? 'Answered by NVIDIA'
                            : _answer!.viaGemini
                                ? 'Answered by Gemini'
                                : 'Answered by your assistant',
                        style: const TextStyle(
                          color: GraphiteTheme.slateDim,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Your assistant answers from the shop\'s figures. It never moves money — entries still need your confirm.',
              style: TextStyle(
                color: GraphiteTheme.slateDim,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The understood-entry card (v2.7.110): what the brain heard, in
/// plain words, with its reasoning and the due before/after — and
/// nothing is written until Confirm. Change edits the amount and the
/// method; Cancel throws it away. Confirm disables after the first
/// tap, so a double-tap cannot write twice.
/// (v2.7.120) A wasool also asks Cash or Online on the card itself,
/// like the khata dialog: unpicked until tapped, Confirm blocked
/// until picked, with the online-channel picker under Online. A
/// channel the words named arrives pre-picked.
class _EntryCard extends StatelessWidget {
  final BrainAnswer answer;
  final ParsedCommand entry;
  final bool editing;
  final String? editMethod;
  final TextEditingController amountController;
  final bool confirming;
  final bool done;
  final String? error;
  final ValueChanged<String> onMethodPicked;
  final VoidCallback onStartEdit;
  final VoidCallback onApplyEdit;
  final VoidCallback onCancelEdit;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  /// The payment ask picked on the card ('cash' | 'online'),
  /// null until picked. Only meaningful for wasool and sale entries.
  final String? payChannel;

  /// The picked online channel for a wasool or sale (Bank Transfer /
  /// JazzCash / EasyPaisa / Card). Defaults to Bank Transfer.
  final String payOnlineMethod;

  final ValueChanged<String> onPayChannelPicked;
  final ValueChanged<String> onPayOnlineMethodPicked;

  /// A tap on a candidate item for an ambiguous sale (v2.7.122):
  /// the sale takes the picked product. Only meaningful for sales.
  final ValueChanged<ProductEntry> onSaleItemPicked;

  /// Bill photo (v2.7.133): whether the shopkeeper tapped
  /// "Checked" on the "?" figures, and the taps for picking a
  /// vendor from the candidates or confirming the read name as a
  /// new vendor. Only meaningful for a photographed bill.
  final bool billChecked;
  final VoidCallback onBillCheckedChanged;
  final ValueChanged<NameEntry> onBillVendorPicked;
  final VoidCallback onBillNewVendor;

  const _EntryCard({
    required this.answer,
    required this.entry,
    required this.editing,
    required this.editMethod,
    required this.amountController,
    required this.confirming,
    required this.done,
    required this.error,
    required this.onMethodPicked,
    required this.onStartEdit,
    required this.onApplyEdit,
    required this.onCancelEdit,
    required this.onConfirm,
    required this.onCancel,
    required this.onDone,
    this.payChannel,
    this.payOnlineMethod = 'Bank Transfer',
    required this.onPayChannelPicked,
    required this.onPayOnlineMethodPicked,
    required this.onSaleItemPicked,
    this.billChecked = false,
    required this.onBillCheckedChanged,
    required this.onBillVendorPicked,
    required this.onBillNewVendor,
  });

  @override
  Widget build(BuildContext context) {
    final sentence = brainEntrySentence(
      entry,
      dueBefore: answer.entryDueBefore,
    );
    // v2.7.120: a wasool with no channel picked cannot confirm —
    // the ask above must be answered first. v2.7.122: a sale is
    // the same, and an ambiguous item must be picked first —
    // never guessed into the wrong product.
    final needsChannel =
        (entry.action == CommandAction.khataWasool ||
                entry.action == CommandAction.sale) &&
            entry.method == null;
    final needsItemPick = entry.action == CommandAction.sale &&
        entry.saleItems.any((item) => item.ambiguous);
    final isKhataSale = entry.action == CommandAction.sale &&
        entry.method != null &&
        isKhataPaymentMethod(entry.method!);
    // v2.7.133: a photographed bill cannot confirm until its
    // vendor is resolved (matched, picked, or confirmed as new)
    // and its "?" figures are checked — never guessed into the
    // wrong vendor or an unread figure.
    final isBillPhoto = entry.billLines.isNotEmpty;
    final needsBillVendor = isBillPhoto &&
        entry.entityId == null &&
        !entry.billVendorIsNew;
    final needsBillCheck =
        isBillPhoto && entry.billUncertain && !billChecked;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GraphiteTheme.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          buildMoneyRichText(
            sentence.sentence,
            style: const TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.4,
            ),
          ),
          if (sentence.reasoning != null) ...[
            const SizedBox(height: 6),
            buildMoneyRichText(
              sentence.reasoning!,
              style: const TextStyle(
                color: GraphiteTheme.slate,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
          // v2.7.139: the duplicate guard — when the entry looks
          // like one already recorded today, the card warns in
          // amber and names the existing record (who, what,
          // amount, when). A warning, never a block: Confirm still
          // saves it as a second entry, Cancel throws it away.
          if (answer.entryDuplicate != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _brainAmber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _brainAmber.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    color: _brainAmber,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This looks like the one you already entered: '
                      '${answer.entryDuplicate!.describe()} '
                      'Tap Confirm to save it anyway, or Cancel to throw it away.',
                      style: const TextStyle(
                        color: _brainAmber,
                        fontSize: 13,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (answer.entryDueBefore != null &&
              sentence.dueAfter != null) ...[
            const SizedBox(height: 8),
            Text(
              'Owed before: ${AppDateUtils.formatCurrency(answer.entryDueBefore!)}'
              ' → after: ${AppDateUtils.formatCurrency(sentence.dueAfter!)}',
              style: const TextStyle(
                color: GraphiteTheme.slate,
                fontSize: 12.5,
              ),
            ),
          ],
          // v2.7.122: the sale line — what, how many, at what price,
          // and where the price came from. An ambiguous item shows
          // every close match as a pick, never guessed; a stock
          // warning names the shelf count.
          if (entry.action == CommandAction.sale &&
              entry.saleItems.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SaleItemLine(item: entry.saleItems.first),
            if (needsItemPick) ...[
              const SizedBox(height: 10),
              const Text(
                'Which one did you mean?',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final candidate in [
                    ProductEntry(
                      entry.saleItems.first.productId,
                      entry.saleItems.first.productName,
                      entry.saleItems.first.unitPrice,
                      entry.saleItems.first.stock,
                    ),
                    ...entry.saleItems.first.candidates,
                  ])
                    _PayAskChip(
                      label:
                          '${candidate.name} — ${AppDateUtils.formatCurrency(candidate.price)}',
                      selected: candidate.id ==
                          entry.saleItems.first.productId,
                      onTap: () => onSaleItemPicked(candidate),
                    ),
                ],
              ),
            ],
          ],
          // v2.7.133: the photographed bill's lines — what the
          // photo gave up, line by line. A line whose amount could
          // not be read shows "amount not read" in amber and is
          // not added; an unsure line carries a "?". The lines are
          // added up next to the bill's own total, and a mismatch
          // is named in red — the total written is the bill's read
          // total, never the lines silently adjusted.
          if (isBillPhoto) ...[
            const SizedBox(height: 10),
            ...entry.billLines.map((line) {
              final amountText = line.amount == null
                  ? 'amount not read'
                  : AppDateUtils.formatCurrency(line.amount!);
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${line.name} × ${line.quantity}',
                        style: const TextStyle(
                          color: GraphiteTheme.ink,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    Text(
                      amountText,
                      style: TextStyle(
                        color: line.amount == null
                            ? _brainAmber
                            : GraphiteTheme.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (line.uncertain) ...[
                      const SizedBox(width: 6),
                      const Text(
                        '?',
                        style: TextStyle(
                          color: _brainAmber,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
            const SizedBox(height: 4),
            Builder(
              builder: (context) {
                final linesTotal = entry.billLines.fold<double>(
                    0, (sum, line) => sum + (line.amount ?? 0));
                final total = entry.amount;
                final mismatch = total != null &&
                    (total - linesTotal).abs() > 1;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lines add to ${AppDateUtils.formatCurrency(linesTotal)}'
                      '${total == null ? '' : ' · Bill total ${AppDateUtils.formatCurrency(total)}'}',
                      style: const TextStyle(
                        color: GraphiteTheme.slate,
                        fontSize: 12.5,
                      ),
                    ),
                    if (mismatch)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'The lines and the bill total disagree — check before confirming. The bill total is what gets saved.',
                          style: TextStyle(
                            color: GraphiteTheme.danger,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (entry.billTotalFromLines)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Bill total not read — added from the lines.',
                          style: TextStyle(
                            color: _brainAmber,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (entry.billVendorCandidates.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'Which vendor is this bill from?',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final candidate in entry.billVendorCandidates)
                    _PayAskChip(
                      label: candidate.name,
                      selected: false,
                      onTap: () => onBillVendorPicked(candidate),
                    ),
                  if (entry.entityName != null &&
                      entry.entityName!.isNotEmpty)
                    _PayAskChip(
                      label: 'New vendor: ${entry.entityName}',
                      selected: false,
                      onTap: onBillNewVendor,
                    ),
                ],
              ),
            ] else if (needsBillVendor &&
                (entry.entityName == null ||
                    entry.entityName!.isEmpty)) ...[
              const SizedBox(height: 10),
              const Text(
                'The vendor could not be read from the photo — retake it or type the bill instead.',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (needsBillVendor &&
                entry.entityName != null &&
                entry.entityName!.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'No vendor on the books matches this name.',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _PayAskChip(
                    label: 'Add as new vendor: ${entry.entityName}',
                    selected: false,
                    onTap: onBillNewVendor,
                  ),
                ],
              ),
            ],
            if (entry.billUncertain) ...[
              const SizedBox(height: 10),
              GestureDetector(
                onTap: onBillCheckedChanged,
                behavior: HitTestBehavior.opaque,
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: billChecked
                            ? GraphiteTheme.success.withValues(alpha: 0.2)
                            : Colors.transparent,
                        border: Border.all(
                          color: billChecked
                              ? GraphiteTheme.success
                              : _brainAmber,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: billChecked
                          ? const Icon(
                              CupertinoIcons.check_mark,
                              color: GraphiteTheme.success,
                              size: 14,
                            )
                          : const Text(
                              '?',
                              style: TextStyle(
                                color: _brainAmber,
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Checked — the ? figures are right',
                        style: TextStyle(
                          color: GraphiteTheme.slate,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
          if (editing) ...[
            const SizedBox(height: 12),
            TextField(
              controller: amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(
                color: GraphiteTheme.ink,
                fontSize: 15,
              ),
              decoration: const InputDecoration(
                labelText: 'Amount',
                labelStyle: TextStyle(color: GraphiteTheme.slateDim),
                filled: true,
                fillColor: GraphiteTheme.screenBase,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(10)),
                  borderSide: BorderSide(color: GraphiteTheme.cardBorder),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _BrainAskSheetState._methodsFor(entry.action)
                  .map(
                    (m) => GestureDetector(
                      onTap: () => onMethodPicked(m),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: editMethod == m
                              ? GraphiteTheme.platinum.withValues(alpha: 0.2)
                              : Colors.transparent,
                          border: Border.all(
                            color: editMethod == m
                                ? GraphiteTheme.platinum
                                : GraphiteTheme.cardBorder,
                          ),
                        ),
                        child: Text(
                          m,
                          style: TextStyle(
                            color: editMethod == m
                                ? GraphiteTheme.platinumLight
                                : GraphiteTheme.slate,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: onApplyEdit,
                    style: FilledButton.styleFrom(
                      backgroundColor: GraphiteTheme.platinum,
                      foregroundColor: Colors.black,
                    ),
                    child: const Text('Update'),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: onCancelEdit,
                  child: const Text(
                    'Back',
                    style: TextStyle(color: GraphiteTheme.slate),
                  ),
                ),
              ],
            ),
          ] else if (done) ...[
            const SizedBox(height: 12),
            const Row(
              children: [
                Icon(
                  CupertinoIcons.check_mark_circled_solid,
                  color: GraphiteTheme.success,
                  size: 18,
                ),
                SizedBox(width: 8),
                Text(
                  'Done — the entry is saved.',
                  style: TextStyle(
                    color: GraphiteTheme.success,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onDone,
                style: FilledButton.styleFrom(
                  backgroundColor: GraphiteTheme.platinum,
                  foregroundColor: Colors.black,
                ),
                child: const Text('Done'),
              ),
            ),
          ] else ...[
            // v2.7.120: the wasool channel ask — Cash or Online,
            // unpicked until tapped, with the online-channel picker
            // under Online. A channel the words named arrives
            // pre-picked here. v2.7.122: a sale asks the same, with
            // the same chips — a khata sale never shows it, its
            // method is the credit side, not a channel.
            if (entry.action == CommandAction.khataWasool ||
                (entry.action == CommandAction.sale &&
                    !isKhataSale)) ...[
              const SizedBox(height: 12),
              Text(
                entry.action == CommandAction.sale
                    ? 'Paid as'
                    : 'Wasool received as',
                style: const TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _PayAskChip(
                    label: 'Cash',
                    selected: payChannel == 'cash',
                    onTap: () => onPayChannelPicked('cash'),
                  ),
                  _PayAskChip(
                    label: 'Online',
                    selected: payChannel == 'online',
                    onTap: () => onPayChannelPicked('online'),
                  ),
                ],
              ),
              if (payChannel == 'online') ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in const [
                      'Bank Transfer',
                      'JazzCash',
                      'EasyPaisa',
                      'Card',
                    ])
                      _PayAskChip(
                        label: m,
                        selected: payOnlineMethod == m,
                        onTap: () => onPayOnlineMethodPicked(m),
                      ),
                  ],
                ),
              ],
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: (confirming ||
                            needsChannel ||
                            needsItemPick ||
                            needsBillVendor ||
                            needsBillCheck ||
                            (isBillPhoto && entry.amount == null))
                        ? null
                        : onConfirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: GraphiteTheme.success,
                      foregroundColor: Colors.white,
                    ),
                    child: confirming
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CupertinoActivityIndicator(
                              color: Colors.white,
                            ),
                          )
                        : const Text('Confirm'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: confirming ? null : onStartEdit,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: GraphiteTheme.platinum),
                      foregroundColor: GraphiteTheme.platinumLight,
                    ),
                    child: const Text('Change'),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: confirming ? null : onCancel,
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: GraphiteTheme.slate),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (needsBillVendor)
              Text(
                (entry.entityName == null || entry.entityName!.isEmpty)
                    ? 'The vendor could not be read — retake the photo or type the bill instead.'
                    : 'Pick which vendor this bill is from above first.',
                style: const TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else if (needsBillCheck)
              const Text(
                'Check the ? figures above first, then tap "Checked".',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else if (isBillPhoto && entry.amount == null)
              const Text(
                'The bill total could not be read — retake the photo or type the bill instead.',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else if (needsItemPick)
              const Text(
                'Pick which item you mean above first.',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else if (needsChannel)
              const Text(
                'Choose Cash or Online above first.',
                style: TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else
              const Text(
                'Nothing is written until you tap Confirm.',
                style: TextStyle(
                  color: GraphiteTheme.slateDim,
                  fontSize: 11.5,
                ),
              ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(
              error!,
              style: const TextStyle(
                color: GraphiteTheme.danger,
                fontSize: 12.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The sale line on the understood-entry card (v2.7.122): what,
/// how many, at what price, and where the price came from — "as
/// you said" when the words named the total, "catalog price" when
/// they did not. A stock warning names the shelf count; the sale
/// still confirms — the shopkeeper may sell what is left.
class _SaleItemLine extends StatelessWidget {
  final ParsedSaleItem item;

  const _SaleItemLine({required this.item});

  @override
  Widget build(BuildContext context) {
    final priceSource =
        item.priceFromWords ? 'as you said' : 'catalog price';
    final lowStock = item.stock < item.quantity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${item.quantity} × ${item.productName} — '
          '${AppDateUtils.formatCurrency(item.unitPrice)} each ($priceSource)',
          style: const TextStyle(
            color: GraphiteTheme.ink,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          lowStock
              ? 'Stock: ${item.stock} — selling ${item.quantity} takes it below zero. Check the shelf.'
              : 'Stock: ${item.stock}',
          style: TextStyle(
            color: lowStock ? GraphiteTheme.danger : GraphiteTheme.slate,
            fontSize: 12.5,
          ),
        ),
      ],
    );
  }
}

/// One toggle chip of the payment ask (v2.7.120 wasool, v2.7.122
/// sale): Cash / Online, the online channels under Online, and the
/// candidate items of an ambiguous sale. Same look as the Change
/// step's method chips — platinum when picked, plain otherwise.
/// Unpicked until tapped.
class _PayAskChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PayAskChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: selected
              ? GraphiteTheme.platinum.withValues(alpha: 0.2)
              : Colors.transparent,
          border: Border.all(
            color: selected
                ? GraphiteTheme.platinum
                : GraphiteTheme.cardBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected
                ? GraphiteTheme.platinumLight
                : GraphiteTheme.slate,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}



/// The "count the pile" dialog: one number, the pile the shopkeeper
/// counted by hand. Returns the amount, or null on cancel / an
/// unreadable or negative entry.
Future<double?> showCountPileDialog(
  BuildContext context, {
  required double appPile,
  double? currentCounted,
}) async {
  final controller = TextEditingController(
    text: currentCounted == null
        ? ''
        : AppDateUtils.formatAmount(currentCounted),
  );
  final result = await showDialog<double>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: GraphiteTheme.graphiteCard,
      title: const Text(
        'Count the saved pile',
        style: TextStyle(
          color: GraphiteTheme.ink,
          fontWeight: FontWeight.w700,
          fontSize: 17,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The app says the pile is ${AppDateUtils.formatCurrency(appPile)}. How much did you count by hand?',
            style: const TextStyle(
              color: GraphiteTheme.slate,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            autofocus: true,
            style: const TextStyle(
              color: GraphiteTheme.ink,
              fontSize: 16,
            ),
            decoration: const InputDecoration(
              hintText: 'Counted pile, e.g. 6000',
              hintStyle: TextStyle(color: GraphiteTheme.slateDim),
              filled: true,
              fillColor: GraphiteTheme.cardSurface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(10)),
                borderSide: BorderSide(color: GraphiteTheme.cardBorder),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            'Cancel',
            style: TextStyle(color: GraphiteTheme.slate),
          ),
        ),
        TextButton(
          onPressed: () {
            final v = double.tryParse(
              controller.text.replaceAll(',', '').trim(),
            );
            Navigator.pop(context, (v == null || v < 0) ? null : v);
          },
          child: const Text(
            'Save',
            style: TextStyle(
              color: GraphiteTheme.platinumLight,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

/// One found record (v2.7.137, search by words): the kind, the
/// title, the date and the amount — a tap opens the record's own
/// screen. The sheet closes itself before the opener runs, so the
/// new screen replaces it instead of stacking on top of it.
class _SearchResultRow extends StatelessWidget {
  final BrainSearchResult result;
  final VoidCallback? onTap;

  const _SearchResultRow({required this.result, this.onTap});

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: GraphiteTheme.cardSurface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: GraphiteTheme.cardBorder),
            ),
            child: Text(
              result.kindLabel,
              style: const TextStyle(
                color: GraphiteTheme.platinumLight,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.title,
                  style: const TextStyle(
                    color: GraphiteTheme.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                buildMoneyRichText(
                  result.detail,
                  style: const TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 12.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            CupertinoIcons.chevron_right,
            size: 16,
            color: GraphiteTheme.slateDim,
          ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: row,
    );
  }
}

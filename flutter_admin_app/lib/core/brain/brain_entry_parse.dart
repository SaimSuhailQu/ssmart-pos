/// Parse an entry command with the brain's corrections memory
/// applied — the same lookup the Ask bar uses, shared with Quick
/// Entry (v2.7.121, step 3 of the deep-AI program).
///
/// The order, exactly as the Ask path has done it since v2.7.110:
/// stored name aliases rewrite the text first; the rule parser runs
/// next; when the parse is not confident, a stored phrase correction
/// for these words overrides by synthesising the corrected command
/// (canonical name + action keyword + the amount as typed) and
/// re-parsing it through the same fuzzy matcher, so the correction
/// can never mis-resolve.
///
/// The one store is the corrections memory (secure storage key
/// `brain_corrections_v1`) — both paths read and write the same
/// store, so a correction taught on one path applies on the other.
///
/// Pure except for the corrections-store reads; it never writes.
/// Nothing here executes — the caller still shows the preview and
/// gets an explicit confirm before writing, and records the
/// correction on Confirm.
library;

import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

/// The rule parse of [text] with the corrections memory applied.
/// Returns the parse even when it is not confident — the caller
/// decides the fallback (the cloud interpreter, or the AI button).
Future<ParsedCommand> parseEntryWithCorrections({
  required CommandParser parser,
  required String text,
  required List<NameEntry> customers,
  required List<NameEntry> vendors,
  required BrainCorrections corrections,
  CommandAction? actionHint,
}) async {
  final aliases = await corrections.aliases();
  final aliased = brainApplyAliases(text, aliases);
  var parsed = parser.parse(
    aliased,
    customers: customers,
    vendors: vendors,
    actionHint: actionHint,
  );
  if (!parsed.confident) {
    final stored = await corrections.phraseFor(aliased);
    final amount = brainCorrectionExtractAmount(aliased);
    if (stored != null && amount != null) {
      final synth =
          '${stored.entityName} ${commandKeywordForAction(stored.action)} $amount';
      final reparsed = parser.parse(
        synth,
        customers: customers,
        vendors: vendors,
        actionHint: actionHint,
      );
      if (reparsed.confident) parsed = reparsed;
    }
  }
  return parsed;
}

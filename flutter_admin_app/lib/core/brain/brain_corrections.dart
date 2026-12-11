/// What the brain learned from being corrected (v2.7.110, the alive
/// brain): the memory that keeps expanding. When the shopkeeper
/// corrects an entry the brain understood — a name, an amount, an
/// interpretation — the correction is stored on-device in secure
/// storage, so it survives restarts and works with no internet, and
/// applied the next time the same words come in. The brain learns
/// from its mistakes instead of repeating them.
///
/// Two things are stored, both keyed by normalised text so a new
/// amount never blocks a learned correction:
/// - a phrase correction: the words (amount stripped) -> the action,
///   entity and method the shopkeeper confirmed.
/// - a name alias: a name the brain got wrong -> the entity the
///   shopkeeper picked instead.
///
/// Nothing here writes money. It only remembers how words map to
/// intent; the Confirm screen still gates every write.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

/// One learned interpretation: what the shopkeeper confirmed for
/// these words last time.
class BrainCorrection {
  final CommandAction action;
  final String entityId;
  final String entityName;
  final String? method;

  /// The khata customer a corrected SALE was owed to (v2.7.122):
  /// without it, a phrase correction for "sold 2 atta udhaar to
  /// Jamshad" would re-parse as a cash sale — the credit side
  /// would be lost. Null for every other action.
  final String? saleCustomerId;
  final String? saleCustomerName;

  const BrainCorrection({
    required this.action,
    required this.entityId,
    required this.entityName,
    this.method,
    this.saleCustomerId,
    this.saleCustomerName,
  });

  Map<String, dynamic> toJson() => {
        'action': action.name,
        'entityId': entityId,
        'entityName': entityName,
        if (method != null) 'method': method,
        if (saleCustomerId != null) 'saleCustomerId': saleCustomerId,
        if (saleCustomerName != null)
          'saleCustomerName': saleCustomerName,
      };

  static BrainCorrection? fromJson(Map<String, dynamic> json) {
    final actionName = json['action'] as String?;
    final action = CommandAction.values
        .where((a) => a.name == actionName)
        .firstOrNull;
    final entityId = json['entityId'] as String?;
    final entityName = json['entityName'] as String?;
    if (action == null || entityId == null || entityName == null) {
      return null;
    }
    return BrainCorrection(
      action: action,
      entityId: entityId,
      entityName: entityName,
      method: json['method'] as String?,
      saleCustomerId: json['saleCustomerId'] as String?,
      saleCustomerName: json['saleCustomerName'] as String?,
    );
  }
}

/// The storage key. Versioned so a future shape change can migrate
/// instead of misreading old corrections.
const String brainCorrectionsStorageKey = 'brain_corrections_v1';

/// Proven relationship/nickname aliases, seeded in code (v2.7.161,
/// multi-person khata photo): "mamu" is the user's own word for his
/// maternal uncle Jamshad Mamu. Seed ONLY what is proven — never
/// invent an alias for a name with no record ("chachu" has none, so
/// it is deliberately NOT here: the first time it appears the card
/// asks him to pick the person, and that pick is recorded as the
/// alias for next time). Stored aliases override these on key
/// collision. Merged into [BrainCorrections.aliases], so the Ask bar
/// and Quick Entry get the seed through the same lookup they already
/// use — one matcher, never two that can drift apart.
const Map<String, String> khataSeedAliases = {
  'mamu': 'Jamshad Mamu',
};

/// The phrase key for [text]: lowercased, punctuation and amount
/// words stripped, digits stripped — so "Falak got 5000" and
/// "Falak got 6000" are the same correction. Pure — unit-tested.
String brainCorrectionPhraseKey(String text) {
  var t = text.toLowerCase();
  t = t.replaceAll(RegExp(r'\d[\d,]*(\.\d{1,2})?'), ' ');
  t = t.replaceAll(RegExp(r'\b(k|rs|rps|/-|rupees|rupee)\b'), ' ');
  t = t.replaceAll(RegExp(r'[^a-z ]'), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t;
}

/// The amount in [text] — the last number, with a `k` suffix meaning
/// thousands — or null when there is none. Pure — unit-tested. Only
/// used when the rule parser could not read the text at all and a
/// stored correction already knows the action and entity.
double? brainCorrectionExtractAmount(String text) {
  final matches = RegExp(r'(\d[\d,]*(\.\d{1,2})?)\s*(k)?',
          caseSensitive: false)
      .allMatches(text)
      .toList();
  if (matches.isEmpty) return null;
  final m = matches.last;
  final v = double.tryParse(m.group(1)!.replaceAll(',', ''));
  if (v == null || v <= 0) return null;
  return m.group(3)?.toLowerCase() == 'k' ? v * 1000 : v;
}

/// Rewrite [text] with every stored name alias applied: a name the
/// brain got wrong is replaced by the canonical name the shopkeeper
/// picked, on word boundaries, so the parser matches the right
/// record. Pure — unit-tested. [aliases] maps a normalised wrong
/// name to the canonical name.
String brainApplyAliases(
  String text,
  Map<String, String> aliases,
) {
  var out = text;
  for (final entry in aliases.entries) {
    final wrong = entry.key.trim();
    if (wrong.isEmpty) continue;
    out = out.replaceAll(
      RegExp(r'\b' + RegExp.escape(wrong) + r'\b', caseSensitive: false),
      entry.value,
    );
  }
  return out;
}

/// The action keyword the rule parser understands, for synthesising
/// a re-parseable command from a learned correction or an AI result.
/// Shared with Quick Entry's AI path — the same words, one place.
String commandKeywordForAction(CommandAction action) {
  return switch (action) {
    CommandAction.khataLoan => 'loan',
    CommandAction.khataWasool => 'wasool',
    CommandAction.vendorOrder => 'order',
    CommandAction.vendorPayment => 'pay',
    CommandAction.vendorBill => 'bill',
    CommandAction.expense => 'kharcha',
    CommandAction.sale => 'sold',
    CommandAction.unknown => '',
  };
}

/// The on-device corrections store. Storage is injected so tests can
/// use an in-memory map; production uses secure storage.
class BrainCorrections {
  static const _storage = FlutterSecureStorage();

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;

  BrainCorrections({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
  })  : _read = read ?? ((String key) => _storage.read(key: key)),
        // FlutterSecureStorage takes its key/value as NAMED parameters,
        // so a bare tear-off does not match the positional function
        // types above — the wrappers adapt them (v2.7.110 CI fix).
        _write = write ??
            ((String key, String value) =>
                _storage.write(key: key, value: value));

  Future<Map<String, dynamic>> _load() async {
    try {
      final raw = await _read(brainCorrectionsStorageKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _save(Map<String, dynamic> data) async {
    try {
      await _write(brainCorrectionsStorageKey, jsonEncode(data));
    } catch (_) {
      // Corrections are a convenience, never a blocker: a failed
      // write means the brain simply does not learn this time.
    }
  }

  /// The stored correction for these words, if the shopkeeper
  /// corrected them before. Amount-insensitive by key.
  Future<BrainCorrection?> phraseFor(String text) async {
    final data = await _load();
    final phrases = data['phrases'] as Map<String, dynamic>?;
    final raw = phrases?[brainCorrectionPhraseKey(text)];
    if (raw is Map<String, dynamic>) {
      return BrainCorrection.fromJson(raw);
    }
    return null;
  }

  /// All stored name aliases: normalised wrong name -> canonical name.
  /// The seeded aliases ride along (stored ones win on collision),
  /// so a proven nickname works from the first use, before any
  /// correction is ever recorded.
  Future<Map<String, String>> aliases() async {
    final data = await _load();
    final raw = data['aliases'] as Map<String, dynamic>?;
    final stored = <String, String>{
      if (raw != null)
        for (final e in raw.entries)
          if (e.value is String) e.key: e.value as String,
    };
    return {...khataSeedAliases, ...stored};
  }

  /// Remember what the shopkeeper confirmed for these words: the
  /// action, entity and method of the final entry. The amount is
  /// deliberately not stored — it changes every time.
  Future<void> recordPhrase({
    required String typedText,
    required ParsedCommand finalParsed,
  }) async {
    if (finalParsed.action == CommandAction.unknown ||
        finalParsed.entityId == null ||
        finalParsed.entityId!.isEmpty) {
      return;
    }
    final data = await _load();
    final phrases =
        (data['phrases'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    phrases[brainCorrectionPhraseKey(typedText)] = BrainCorrection(
      action: finalParsed.action,
      entityId: finalParsed.entityId!,
      entityName: finalParsed.entityName ?? '',
      method: finalParsed.method,
      saleCustomerId: finalParsed.saleCustomerId,
      saleCustomerName: finalParsed.saleCustomerName,
    ).toJson();
    data['phrases'] = phrases;
    await _save(data);
  }

  /// Remember that [wrongName] means the entity the shopkeeper
  /// picked instead. Keyed by the normalised wrong name.
  Future<void> recordAlias({
    required String wrongName,
    required String entityId,
    required String entityName,
  }) async {
    final key = wrongName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (key.isEmpty || entityId.isEmpty || entityName.isEmpty) return;
    final data = await _load();
    final aliases =
        (data['aliases'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    aliases[key] = entityName;
    data['aliases'] = aliases;
    await _save(data);
  }
}

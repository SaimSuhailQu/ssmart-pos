import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'command_parser.dart';

/// AI fallback for Quick Entry commands the rule parser can't handle.
///
/// Hybrid design: [CommandParser] runs first (instant, offline, free). Only
/// when it is NOT confident AND the user has saved a Gemini API key does this
/// run. Uses the Gemini free tier via REST — no SDK, no extra cost to try.
///
/// Privacy: the command text plus your customer/vendor NAME lists are sent to
/// Google's Gemini API for interpretation. Amounts and names only — no other
/// shop data. Disable by clearing the key in settings.
///
/// SAFETY: output always goes through the same fuzzy name-matcher and the
/// same Confirm screen as rule-based parses. The AI never writes anything.
class AiCommandInterpreter {
  static const _storageKey = 'gemini_api_key';
  static const _storage = FlutterSecureStorage();
  static const _model = 'gemini-2.0-flash';
  static const _timeout = Duration(seconds: 12);

  /// The saved API key, or null if the user hasn't set one.
  static Future<String?> getApiKey() => _storage.read(key: _storageKey);

  static Future<void> saveApiKey(String key) =>
      _storage.write(key: _storageKey, value: key.trim());

  static Future<void> clearApiKey() => _storage.delete(key: _storageKey);

  static Future<bool> get isEnabled async {
    final k = await getApiKey();
    return k != null && k.isNotEmpty;
  }

  /// Ask Gemini to interpret [text]. Returns the extracted action/name/amount,
  /// or null when AI is unavailable, fails, or can't make sense of it.
  static Future<AiInterpretation?> interpret(
    String text, {
    List<NameEntry> customers = const [],
    List<NameEntry> vendors = const [],
  }) async {
    final apiKey = await getApiKey();
    if (apiKey == null || apiKey.isEmpty) return null;

    final prompt = _buildPrompt(text, customers, vendors);
    try {
      final res = await http
          .post(
            Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent?key=$apiKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt}
                  ]
                }
              ],
              'generationConfig': {
                'temperature': 0.1,
                'maxOutputTokens': 200,
              },
            }),
          )
          .timeout(_timeout);

      if (res.statusCode == 401 || res.statusCode == 403) {
        throw AiAuthException();
      }
      if (res.statusCode != 200) return null;

      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final parts = (body['candidates'] as List?)?.firstOrNull
          ?['content']?['parts'] as List?;
      final raw = (parts?.firstOrNull?['text'] as String?) ?? '';
      return _parseResponse(raw);
    } on AiAuthException {
      rethrow;
    } catch (_) {
      return null; // offline, timeout, bad JSON — caller falls back to rules
    }
  }

  /// Ask Gemini a free-form question about today's figures (the Ask
  /// bar's fallback when the on-device brain has no intent for it).
  /// Read-only: the prompt carries the day snapshot only, and the
  /// model is told to answer from it and never to suggest moving
  /// money. Returns the plain-words answer, or null when there is no
  /// key, the call fails, or the reply is empty. Auth errors rethrow
  /// ([AiAuthException]) so the caller can say the key was rejected.
  static Future<String?> answerQuestion(
    String question,
    String daySnapshot,
  ) async {
    String? apiKey;
    try {
      apiKey = await getApiKey();
    } catch (_) {
      return null; // secure storage unavailable in this context
    }
    if (apiKey == null || apiKey.isEmpty) return null;

    final prompt = '''
You answer the shopkeeper's questions about today's shop figures, in plain words (English or Roman Urdu, matching the question). Use ONLY the figures in the snapshot below — never invent a figure. If the snapshot does not contain the answer, say so plainly. Never suggest moving money or making an entry. Keep the answer to 2–3 short sentences.

Snapshot:
$daySnapshot

Question: "$question"''';
    try {
      final res = await http
          .post(
            Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent?key=$apiKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt}
                  ]
                }
              ],
              'generationConfig': {
                'temperature': 0.2,
                'maxOutputTokens': 300,
              },
            }),
          )
          .timeout(_timeout);

      if (res.statusCode == 401 || res.statusCode == 403) {
        throw AiAuthException();
      }
      if (res.statusCode != 200) return null;

      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final parts = (body['candidates'] as List?)?.firstOrNull
          ?['content']?['parts'] as List?;
      final raw = (parts?.firstOrNull?['text'] as String?) ?? '';
      final text = raw.trim();
      return text.isEmpty ? null : text;
    } on AiAuthException {
      rethrow;
    } catch (_) {
      return null; // offline, timeout, bad JSON — caller falls back
    }
  }

  static String _buildPrompt(
      String text, List<NameEntry> customers, List<NameEntry> vendors) {
    final custNames = customers.map((e) => e.name).take(80).join(', ');
    final vendNames = vendors.map((e) => e.name).take(80).join(', ');
    final now = DateTime.now();
    final todayIso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return '''
You interpret short shop-accounting commands (English / Roman Urdu mix).
Return JSON ONLY, no other text, no markdown, exactly this shape:
{"action":"loan|wasool|order|vendorPayment|vendorBill|expense","name":"<person or vendor or expense label>","amount":123.45,"method":"<payment method or empty>","date":"<YYYY-MM-DD or empty>"}

Actions:
- "loan": udhaar diya — customer takes goods on credit (they owe MORE). Keywords: loan, udhaar, udhar, qarza.
- "wasool": payment RECEIVED from customer (they owe LESS). Keywords: wasool, received, jama.
- "order": purchase order TO a vendor (shop owes vendor). Keywords: order, maal.
- "vendorPayment": payment made TO a vendor (shop owes vendor LESS). Keywords: pay, paid, ada. "method" is one of Cash, Cash (Previous Day), Bank Transfer, JazzCash, EasyPaisa, Cheque — default Cash when the command names none.
- "vendorBill": a bill/delivery FROM a vendor, added to what the shop owes. Keywords: bill, invoice — only when the name matches a known vendor below.
- "expense": shop kharcha (rent, bills, salary, chai). A "bill" for something that is NOT a known vendor is an expense, not a vendorBill.

Rules:
- amount is a number, no commas, no currency words.
- name: use the exact spelling from the known lists below when it matches someone; otherwise copy what the user wrote.
- date: only when the command mentions a past date ("yesterday" = the day before today, $todayIso) or an explicit date; otherwise empty. Never a future date.
- If the command is nonsense, return {"action":"unknown","name":"","amount":0,"method":"","date":""}.

Known customers: $custNames
Known vendors: $vendNames

Command: "$text"''';
  }

  static AiInterpretation? _parseResponse(String raw) {
    final m = RegExp(r'\{[^}]*\}').firstMatch(raw);
    if (m == null) return null;
    try {
      final j = jsonDecode(m.group(0)!) as Map<String, dynamic>;
      final actionKey =
          (j['action'] as String?)?.toLowerCase().replaceAll(RegExp(r'[_\-\s]'), '');
      final action = switch (actionKey) {
        'loan' => CommandAction.khataLoan,
        'wasool' => CommandAction.khataWasool,
        'order' => CommandAction.vendorOrder,
        'vendorpayment' => CommandAction.vendorPayment,
        'vendorbill' => CommandAction.vendorBill,
        'expense' => CommandAction.expense,
        _ => CommandAction.unknown,
      };
      if (action == CommandAction.unknown) return null;
      final amount = (j['amount'] as num?)?.toDouble();
      if (amount == null || amount <= 0) return null;
      return AiInterpretation(
        action: action,
        rawName: (j['name'] as String? ?? '').trim(),
        amount: amount,
        method: _canonicalMethod(j['method'] as String?),
        entryDate: _parsePastDate(j['date'] as String?),
      );
    } catch (_) {
      return null;
    }
  }

  /// Canonicalises a model-returned method string to one of the six
  /// Pay-dialog values; null when absent or unrecognised (caller
  /// defaults to Cash).
  static String? _canonicalMethod(String? raw) {
    if (raw == null) return null;
    final norm = raw.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    for (final m in vendorPaymentMethods) {
      if (m.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') == norm) {
        return m;
      }
    }
    return null;
  }

  /// Parses a YYYY-MM-DD date, accepting only today or earlier; null
  /// for anything absent, malformed, or in the future.
  static DateTime? _parsePastDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final dt = DateTime.tryParse(raw.trim());
    if (dt == null) return null;
    final day = DateTime(dt.year, dt.month, dt.day);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (day.isAfter(today)) return null;
    return day;
  }
}

class AiInterpretation {
  final CommandAction action;
  final String rawName;
  final double amount;

  /// Canonical vendor payment method, vendorPayment only.
  final String? method;

  /// Book date, date-only local, today or earlier; null means today.
  final DateTime? entryDate;

  const AiInterpretation({
    required this.action,
    required this.rawName,
    required this.amount,
    this.method,
    this.entryDate,
  });
}

class AiAuthException implements Exception {}

import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'package:ssmart_pos_admin/core/brain/brain_bill_photo.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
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
  static const _nvidiaStorageKey = 'nvidia_api_key';
  static const _storage = FlutterSecureStorage();

  /// Gemini model for the Ask bar and Quick Entry AI fallback.
  /// gemini-2.0-flash was shut down by Google on 2026-06-01 and
  /// gemini-2.5-flash was deprecated too; gemini-3.6-flash is the
  /// documented replacement. Pinned in a test — change it deliberately.
  static const geminiModel = 'gemini-3.6-flash';

  /// NVIDIA NIM reasoning model for the fallback when Gemini fails.
  /// Hello-probed 2026-11-17 (~1.5s). Do NOT use any other model id —
  /// untested ids are forbidden. Pinned in a test.
  static const nvidiaModel =
      'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning';
  static const _nvidiaUrl =
      'https://integrate.api.nvidia.com/v1/chat/completions';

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

  /// The saved NVIDIA NIM API key (`nvapi-…`), or null if not set.
  static Future<String?> getNvidiaApiKey() =>
      _storage.read(key: _nvidiaStorageKey);

  static Future<void> saveNvidiaApiKey(String key) =>
      _storage.write(key: _nvidiaStorageKey, value: key.trim());

  static Future<void> clearNvidiaApiKey() =>
      _storage.delete(key: _nvidiaStorageKey);

  static Future<bool> get isNvidiaEnabled async {
    final k = await getNvidiaApiKey();
    return k != null && k.isNotEmpty;
  }

  /// Questions the on-device brain can answer, named in the Ask-bar
  /// fallback when Gemini fails. Keep in sync with brainAnswerQuestion.
  static const onDeviceQuestions =
      'how was today, who owes me the most, is the cash right, how much '
      'wasool came back, what did we pay, and how big is the pile.';

  /// Ask-bar line for a Gemini/NVIDIA failure: the real error, then the
  /// on-device questions. Pure — unit-tested in ai_brain_test.dart.
  static String askBarMessage(Object error) {
    if (error is AiAuthException) {
      return 'The ${error.provider} key was rejected — check it in Settings → '
          'AI Settings (${error.provider} key).';
    }
    if (error is GeminiFailure) {
      return '${error.message} Or ask one of these: $onDeviceQuestions.';
    }
    return "I couldn't reach Gemini just now — try again, or ask one of "
        'these: $onDeviceQuestions.';
  }

  /// Classify a Gemini/NVIDIA HTTP response. Returns [AiAuthException]
  /// for a rejected key — 401/403, or a 400 whose body carries
  /// API_KEY_INVALID (Google returns 400, not 401, for an invalid key)
  /// — and a [GeminiFailure] carrying the real status + the provider's
  /// message otherwise. Pure — unit-tested.
  static Object failureForResponse(int statusCode, String body,
      {String provider = 'Gemini'}) {
    String? detail;
    String? errorReason;
    try {
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final error = decoded['error'] as Map<String, dynamic>?;
      detail = error?['message'] as String?;
      final details = error?['details'] as List?;
      for (final d in details ?? const <Object?>[]) {
        final reason = (d as Map?)?['reason'] as String?;
        if (reason != null && reason.isNotEmpty) {
          errorReason = reason;
          break;
        }
      }
    } catch (_) {
      // Body isn't JSON — detail stays null.
    }
    if (statusCode == 401 ||
        statusCode == 403 ||
        errorReason == 'API_KEY_INVALID') {
      return AiAuthException(provider);
    }
    final d = (detail ?? '').trim();
    return GeminiFailure(
      statusCode: statusCode,
      reason: 'http',
      provider: provider,
      detail: d.isEmpty ? null : (d.length > 200 ? d.substring(0, 200) : d),
    );
  }

  /// Classify a thrown error from the HTTP call: timeout (12s),
  /// offline, or a reply the app couldn't read. Pure — unit-tested.
  static GeminiFailure failureForError(Object error,
      {String provider = 'Gemini'}) {
    if (error is TimeoutException) {
      return GeminiFailure(reason: 'timeout', provider: provider);
    }
    if (error is SocketException || error is http.ClientException) {
      return GeminiFailure(reason: 'offline', provider: provider);
    }
    if (error is FormatException) {
      return GeminiFailure(reason: 'bad_response', provider: provider);
    }
    final detail = error.toString();
    return GeminiFailure(
      reason: 'unknown',
      provider: provider,
      detail: detail.length > 200 ? detail.substring(0, 200) : detail,
    );
  }

  /// POST via an injected client in tests, else the shared http client.
  static Future<http.Response> _post(
    http.Client? client,
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) {
    if (client != null) return client.post(url, headers: headers, body: body);
    return http.post(url, headers: headers, body: body);
  }

  /// One POST to Gemini's generateContent. Returns the decoded body on
  /// 200; throws [AiAuthException] for a rejected key and
  /// [GeminiFailure] carrying the real failure otherwise. Request,
  /// model, timeout and prompt are unchanged. [imageBytes] attaches
  /// a JPEG photo as inline data (v2.7.133, bill photo) — the model
  /// reads the image; [timeout] stretches past the 12s text
  /// default for the slower vision call.
  static Future<Map<String, dynamic>> _postToGemini({
    required String apiKey,
    required String prompt,
    required double temperature,
    required int maxOutputTokens,
    http.Client? client,
    List<int>? imageBytes,
    Duration? timeout,
  }) async {
    final http.Response res;
    final parts = <Map<String, dynamic>>[
      {'text': prompt},
    ];
    if (imageBytes != null) {
      parts.add({
        'inline_data': {
          'mime_type': 'image/jpeg',
          'data': base64Encode(imageBytes),
        },
      });
    }
    try {
      // v2.7.199: the key used to ride in the URL query string
      // (`?key=…`), where it can land in logs, proxies and crash
      // reports. Google accepts the same key as the `x-goog-api-key`
      // header, so it travels there now and never in the URL.
      res = await _post(
        client,
        Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$geminiModel:generateContent'),
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': apiKey,
        },
        body: jsonEncode({
          'contents': [
            {
              'parts': parts,
            }
          ],
          'generationConfig': {
            'temperature': temperature,
            'maxOutputTokens': maxOutputTokens,
          },
        }),
      ).timeout(timeout ?? _timeout);
    } catch (e) {
      throw failureForError(e);
    }
    if (res.statusCode != 200) {
      throw failureForResponse(res.statusCode, res.body);
    }
    return _decodeBody(res.body);
  }

  /// One POST to NVIDIA NIM's OpenAI-compatible chat completions.
  /// Same failure contract as [_postToGemini], with provider 'NVIDIA'.
  /// The model is a reasoning model: generous max tokens, and an empty
  /// `content` (thinking only in `reasoning_content`) counts as a
  /// failed call — the caller checks that.
  static Future<Map<String, dynamic>> _postToNvidia({
    required String apiKey,
    required String prompt,
    required double temperature,
    required int maxOutputTokens,
    http.Client? client,
    List<int>? imageBytes,
    Duration? timeout,
  }) async {
    final http.Response res;
    // A photo rides as an OpenAI-style image_url part (v2.7.133,
    // bill photo); a text call keeps the plain string content.
    final Object content;
    if (imageBytes != null) {
      content = [
        {'type': 'text', 'text': prompt},
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:image/jpeg;base64,${base64Encode(imageBytes)}',
          },
        },
      ];
    } else {
      content = prompt;
    }
    try {
      res = await _post(
        client,
        Uri.parse(_nvidiaUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $apiKey',
        },
        body: jsonEncode({
          'model': nvidiaModel,
          'messages': [
            {'role': 'user', 'content': content}
          ],
          'temperature': temperature,
          'max_tokens': maxOutputTokens,
        }),
      ).timeout(timeout ?? _timeout);
    } catch (e) {
      throw failureForError(e, provider: 'NVIDIA');
    }
    if (res.statusCode != 200) {
      throw failureForResponse(res.statusCode, res.body, provider: 'NVIDIA');
    }
    return _decodeBody(res.body, provider: 'NVIDIA');
  }

  /// Decode a 200 body as a JSON object; a non-object or unparsable
  /// body is a bad reply from that provider.
  static Map<String, dynamic> _decodeBody(String body,
      {String provider = 'Gemini'}) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw GeminiFailure(reason: 'bad_response', provider: provider);
      }
      return decoded;
    } on GeminiFailure {
      rethrow;
    } catch (_) {
      throw GeminiFailure(reason: 'bad_response', provider: provider);
    }
  }

  /// Plain text of a Gemini reply, or '' when there is none.
  static String _geminiText(Map<String, dynamic> body) {
    final parts = (body['candidates'] as List?)?.firstOrNull
        ?['content']?['parts'] as List?;
    return (parts?.firstOrNull?['text'] as String?) ?? '';
  }

  /// Plain text of a NVIDIA reply, or null when the model answered
  /// with thinking only (empty content) — that counts as a failed call.
  static String? _nvidiaContent(Map<String, dynamic> body) {
    final choices = body['choices'] as List?;
    final message = choices?.firstOrNull?['message'] as Map<String, dynamic>?;
    final content = message?['content'] as String?;
    final text = (content ?? '').trim();
    return text.isEmpty ? null : text;
  }

  /// Read one saved key; secure storage throwing (e.g. in tests)
  /// means no key.
  static Future<String?> _readKey(
      Future<String?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  /// Ask Gemini to interpret [text]. Returns the extracted action/name/amount,
  /// or null when there is no key or the reply can't be parsed.
  /// Order: Gemini, then NVIDIA NIM when a key is saved. Throws
  /// [AiAuthException] for a rejected key and [GeminiFailure] carrying
  /// the real failure otherwise — the caller falls back to the rule
  /// parser (Quick Entry shows the failure's message).
  static Future<AiInterpretation?> interpret(
    String text, {
    List<NameEntry> customers = const [],
    List<NameEntry> vendors = const [],
    http.Client? client,
    String? geminiKeyOverride,
    String? nvidiaKeyOverride,
  }) async {
    final geminiKey = geminiKeyOverride ?? await _readKey(getApiKey);
    final nvidiaKey = nvidiaKeyOverride ?? await _readKey(getNvidiaApiKey);
    final hasGemini = geminiKey != null && geminiKey.isNotEmpty;
    final hasNvidia = nvidiaKey != null && nvidiaKey.isNotEmpty;
    if (!hasGemini && !hasNvidia) return null;

    final prompt = _buildPrompt(text, customers, vendors);
    Object? geminiFailure;
    if (hasGemini) {
      try {
        final body = await _postToGemini(
          apiKey: geminiKey!,
          prompt: prompt,
          temperature: 0.1,
          maxOutputTokens: 200,
          client: client,
        );
        return _parseResponse(_geminiText(body));
      } on Object catch (e) {
        geminiFailure = e;
      }
    }
    if (!hasNvidia) {
      if (geminiFailure != null) throw geminiFailure;
      return null; // Unreachable: both keys missing handled above.
    }
    // Gemini unavailable or failed — NVIDIA NIM fallback.
    final body = await _postToNvidia(
      apiKey: nvidiaKey!,
      prompt: prompt,
      temperature: 0.1,
      maxOutputTokens: 1024,
      client: client,
    );
    final content = _nvidiaContent(body);
    if (content == null) {
      throw const GeminiFailure(reason: 'empty', provider: 'NVIDIA');
    }
    return _parseResponse(content);
  }

  /// Prompt-echo markers (v2.7.119): when the cloud model answers
  /// with meta text instead of an answer — it restates the prompt
  /// ("Evaluate Question against Snapshot", "Question:", "Snapshot:")
  /// or echoes the instruction ("Use ONLY the figures", "never
  /// invent a figure") — the reply is unusable and must never reach
  /// the Ask sheet verbatim. The screenshot of 2026-12-09 15:09 PKT
  /// showed exactly that: the answer card read "Evaluate Question
  /// against Snapshot:** * Question:" instead of a figure, for "much
  /// cash should i have right now?". The caller treats an echo like
  /// an empty reply, so the other provider is tried (or the "said
  /// nothing" line shows) instead of the leaked prompt.
  static bool _looksLikePromptEcho(String text) {
    final lower = text.toLowerCase();
    const markers = [
      'evaluate question',
      'against snapshot',
      'snapshot:',
      'you answer the shopkeeper',
      'use only the figures',
      'never invent a figure',
    ];
    if (markers.any(lower.contains)) return true;
    return lower.trimLeft().startsWith('question:');
  }

  /// Ask the cloud fallback a free-form question about today's figures
  /// (the Ask bar's fallback when the on-device brain has no intent for
  /// it). Order: Gemini, then NVIDIA NIM when a key is saved.
  /// Read-only: the prompt carries the day snapshot only, and the
  /// model is told to answer from it and never to suggest moving
  /// money. Returns the answer with its source, or null when no key
  /// is saved at all. Throws [AiAuthException] for a rejected key and
  /// [GeminiFailure] carrying the real failure otherwise, so the Ask
  /// bar can name it instead of "couldn't reach Gemini".
  static Future<AiAnswer?> answerQuestion(
    String question,
    String daySnapshot, {
    http.Client? client,
    String? geminiKeyOverride,
    String? nvidiaKeyOverride,
  }) async {
    final geminiKey = geminiKeyOverride ?? await _readKey(getApiKey);
    final nvidiaKey = nvidiaKeyOverride ?? await _readKey(getNvidiaApiKey);
    final hasGemini = geminiKey != null && geminiKey.isNotEmpty;
    final hasNvidia = nvidiaKey != null && nvidiaKey.isNotEmpty;
    if (!hasGemini && !hasNvidia) return null;

    final prompt = '''
You answer the shopkeeper's questions about today's shop figures, in plain words (English or Roman Urdu, matching the question). Use ONLY the figures in the snapshot below — never invent a figure. If the snapshot does not contain the answer, say so plainly. Never suggest moving money or making an entry. Keep the answer to 2–3 short sentences. Answer directly in plain words. Do not restate the question, do not evaluate it, and do not write headings.

Snapshot:
$daySnapshot

Question: "$question"''';
    Object? geminiFailure;
    if (hasGemini) {
      try {
        final body = await _postToGemini(
          apiKey: geminiKey!,
          prompt: prompt,
          temperature: 0.2,
          maxOutputTokens: 300,
          client: client,
        );
        final text = _geminiText(body).trim();
        if (text.isEmpty || _looksLikePromptEcho(text)) {
          throw const GeminiFailure(reason: 'empty');
        }
        return AiAnswer(text, AiAnswerSource.gemini);
      } on Object catch (e) {
        geminiFailure = e;
      }
    }
    if (!hasNvidia) {
      if (geminiFailure != null) throw geminiFailure;
      return null; // Unreachable: both keys missing handled above.
    }
    // Gemini unavailable or failed — NVIDIA NIM fallback.
    final body = await _postToNvidia(
      apiKey: nvidiaKey!,
      prompt: prompt,
      temperature: 0.2,
      maxOutputTokens: 1024,
      client: client,
    );
    final text = _nvidiaContent(body);
    if (text == null || _looksLikePromptEcho(text)) {
      throw const GeminiFailure(reason: 'empty', provider: 'NVIDIA');
    }
    return AiAnswer(text, AiAnswerSource.nvidia);
  }

  /// Read a photographed vendor bill (v2.7.133, step 10 of the
  /// deep-AI program): the photo goes to Gemini first, then NVIDIA
  /// NIM when Gemini fails — the same provider order as the text
  /// fallback. Returns the parsed read, or null when no key is
  /// saved at all (the caller then says so plainly). Throws
  /// [AiAuthException] for a rejected key and [GeminiFailure]
  /// carrying the real failure otherwise, so the Ask sheet can name
  /// it and offer a retry from the kept photo bytes. A reply with
  /// no JSON object is a bad reply from that provider, never an
  /// empty bill. Vision calls get 30s, not the 12s text timeout —
  /// reading a photo takes longer.
  static const _visionTimeout = Duration(seconds: 30);

  static const _billPhotoPrompt = '''
You read a photographed vendor bill / invoice for a small shop in Pakistan.
Return JSON ONLY, no other text, no markdown, exactly this shape:
{"vendor":"<shop or supplier name on the bill>","vendorConfidence":"certain|unsure","date":"<YYYY-MM-DD or empty>","lines":[{"name":"<item>","quantity":1,"amount":123.45,"confidence":"certain|unsure"}],"total":123.45,"totalConfidence":"certain|unsure"}

Rules:
- amounts are numbers, no commas, no currency words; "amount" is the LINE total, not the unit price.
- "total" is the bill's own total as printed; leave it null when the bill shows no total.
- "date" is the bill date when printed, else empty. Never a future date.
- Mark a field "unsure" when the photo is blurry, cut off, or the figure is hard to read — never guess a figure. A line whose amount cannot be read keeps "amount": null and "confidence": "unsure".
- If this is not a bill at all, return {"vendor":"","vendorConfidence":"unsure","date":"","lines":[],"total":null,"totalConfidence":"unsure"}.''';

  static Future<BillPhotoRead?> readBillPhoto(
    List<int> imageBytes, {
    http.Client? client,
    String? geminiKeyOverride,
    String? nvidiaKeyOverride,
  }) async {
    final geminiKey = geminiKeyOverride ?? await _readKey(getApiKey);
    final nvidiaKey = nvidiaKeyOverride ?? await _readKey(getNvidiaApiKey);
    final hasGemini = geminiKey != null && geminiKey.isNotEmpty;
    final hasNvidia = nvidiaKey != null && nvidiaKey.isNotEmpty;
    if (!hasGemini && !hasNvidia) return null;

    BillPhotoRead readFromText(String text, {required String provider}) {
      if (text.isEmpty || _looksLikePromptEcho(text)) {
        throw GeminiFailure(reason: 'empty', provider: provider);
      }
      final read = parseBillPhotoText(text);
      if (read == null) {
        throw GeminiFailure(reason: 'bad_response', provider: provider);
      }
      return read;
    }

    Object? geminiFailure;
    if (hasGemini) {
      try {
        final body = await _postToGemini(
          apiKey: geminiKey!,
          prompt: _billPhotoPrompt,
          temperature: 0.1,
          maxOutputTokens: 1024,
          client: client,
          imageBytes: imageBytes,
          timeout: _visionTimeout,
        );
        return readFromText(_geminiText(body).trim(), provider: 'Gemini');
      } on Object catch (e) {
        geminiFailure = e;
      }
    }
    if (!hasNvidia) {
      if (geminiFailure != null) throw geminiFailure;
      return null; // Unreachable: both keys missing handled above.
    }
    // Gemini unavailable or failed — NVIDIA NIM fallback. The
    // reasoning model spends tokens thinking, so it gets 2048.
    final body = await _postToNvidia(
      apiKey: nvidiaKey!,
      prompt: _billPhotoPrompt,
      temperature: 0.1,
      maxOutputTokens: 2048,
      client: client,
      imageBytes: imageBytes,
      timeout: _visionTimeout,
    );
    final text = _nvidiaContent(body);
    if (text == null) {
      throw const GeminiFailure(reason: 'empty', provider: 'NVIDIA');
    }
    return readFromText(text.trim(), provider: 'NVIDIA');
  }

  /// Read a photographed paper khata page (v2.7.155): the photo goes
  /// to Gemini first, then NVIDIA NIM when Gemini fails — the same
  /// provider order and the same failure contract as [readBillPhoto].
  /// Returns the parsed read, or null when no key is saved at all
  /// (the caller then says so plainly). Throws [AiAuthException] for
  /// a rejected key and [GeminiFailure] carrying the real failure
  /// otherwise, so the caller can name it and offer a retry from the
  /// kept photo bytes. A reply with no JSON object is a bad reply
  /// from that provider, never an empty page. Handwriting is harder
  /// than print: the prompt demands "unsure" over a guess, and the
  /// parse marks every unsure figure so the confirm card can ask
  /// the shopkeeper to check it.
  static String _khataPhotoPrompt() {
    final now = DateTime.now();
    final todayIso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return '''
You read a photographed paper khata (credit ledger) page for a small shop in Pakistan. Today is $todayIso.
Return JSON ONLY, no other text, no markdown, exactly this shape:
{"people":[{"person":"<name written on the page>","personConfidence":"certain|unsure","entries":[{"date":"<YYYY-MM-DD or empty>","amount":123.45,"type":"loan|payment","note":"<item words or empty>","confidence":"certain|unsure"}]}]}

Rules:
- A page can carry more than one person's khata: a new name heading starts a new person. Split the page by person — each person's entries go under their own "person". A page with one person returns one entry in "people". Entries written before any name heading, or on a page with no readable name at all, go under one group with "person": "".
- "person" is the name EXACTLY as written — a nickname, a first name, a relationship word (mamu, chachu) — copy it verbatim, never expand it to a full name and never guess who it is. The shopkeeper matches names afterwards.
- Each line of the page is one entry. "type" is "loan" when the customer took goods or money on credit (udhaar — the amount they owe grows) and "payment" when the customer paid money back (wasool — the amount they owe shrinks). The words on the page (udhaar / wasool / jama / diya) say which; when the words do not say, use the columns: the udhaar column is a loan, the wasool/received column is a payment.
- "date" is the entry's date as written, normalised to YYYY-MM-DD (a date like 10-12-26 is 2026-12-10; "10 Dec" is $todayIso's year, 2026-12-10). Leave it empty when the entry carries no readable date — never invent one.
- "amount" is a number, no commas, no currency words. Leave it null when the figure cannot be read.
- "note" is the item or words written next to the amount, else empty.
- Mark a field "unsure" when the handwriting is hard to read, the photo is blurry or cut off — never guess a figure, a date, or a name. A line whose amount cannot be read keeps "amount": null and "confidence": "unsure".
- If this is not a khata page at all, return {"people":[]}.''';
  }

  static Future<KhataPhotoRead?> readKhataPhoto(
    List<int> imageBytes, {
    http.Client? client,
    String? geminiKeyOverride,
    String? nvidiaKeyOverride,
  }) async {
    final geminiKey = geminiKeyOverride ?? await _readKey(getApiKey);
    final nvidiaKey = nvidiaKeyOverride ?? await _readKey(getNvidiaApiKey);
    final hasGemini = geminiKey != null && geminiKey.isNotEmpty;
    final hasNvidia = nvidiaKey != null && nvidiaKey.isNotEmpty;
    if (!hasGemini && !hasNvidia) return null;

    KhataPhotoRead readFromText(String text, {required String provider}) {
      if (text.isEmpty || _looksLikePromptEcho(text)) {
        throw GeminiFailure(reason: 'empty', provider: provider);
      }
      final read = parseKhataPhotoText(text);
      if (read == null) {
        throw GeminiFailure(reason: 'bad_response', provider: provider);
      }
      return read;
    }

    Object? geminiFailure;
    if (hasGemini) {
      try {
        final body = await _postToGemini(
          apiKey: geminiKey,
          prompt: _khataPhotoPrompt(),
          temperature: 0.1,
          // A multi-person page carries more lines than a bill, so
          // Gemini gets the same 4096 as the NVIDIA fallback below.
          maxOutputTokens: 4096,
          client: client,
          imageBytes: imageBytes,
          timeout: _visionTimeout,
        );
        return readFromText(_geminiText(body).trim(), provider: 'Gemini');
      } on Object catch (e) {
        geminiFailure = e;
      }
    }
    if (!hasNvidia) {
      if (geminiFailure != null) throw geminiFailure;
      return null; // Unreachable: both keys missing handled above.
    }
    // Gemini unavailable or failed — NVIDIA NIM fallback. The
    // reasoning model spends tokens thinking, so it gets 4096: a
    // page carries more lines than a bill.
    final body = await _postToNvidia(
      apiKey: nvidiaKey,
      prompt: _khataPhotoPrompt(),
      temperature: 0.1,
      maxOutputTokens: 4096,
      client: client,
      imageBytes: imageBytes,
      timeout: _visionTimeout,
    );
    final text = _nvidiaContent(body);
    if (text == null) {
      throw const GeminiFailure(reason: 'empty', provider: 'NVIDIA');
    }
    return readFromText(text.trim(), provider: 'NVIDIA');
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
- "vendorPayment": payment made TO a vendor (shop owes vendor LESS). Keywords: pay, paid, ada. "got" counts too when the name is a vendor ("Falak got 5000" = paid to Falak); a customer who "got" something took it on credit (loan), not a payment. "method" is one of Cash, Cash (Previous Day), Bank Transfer, JazzCash, EasyPaisa, Cheque — default Cash when the command names none. For a wasool, leave "method" empty when the command names no channel — the card asks Cash or Online; never default a wasool to Cash.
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

/// A Gemini/NVIDIA call failed for a reason the user can act on. Thrown by
/// [AiCommandInterpreter.answerQuestion] and [AiCommandInterpreter.interpret]
/// instead of the old silent `null`, so the caller can show the real
/// failure instead of "couldn't reach Gemini". A bad key is NOT this
/// failure — it throws [AiAuthException].
class GeminiFailure implements Exception {
  /// HTTP status when the provider answered, null when no response arrived.
  final int? statusCode;

  /// 'timeout' | 'offline' | 'bad_response' | 'empty' | 'http' | 'unknown'.
  final String reason;

  /// The provider's error message from the response body, when there is one.
  final String? detail;

  /// 'Gemini' or 'NVIDIA' — which provider failed.
  final String provider;

  const GeminiFailure({
    this.statusCode,
    required this.reason,
    this.detail,
    this.provider = 'Gemini',
  });

  /// Plain-words line naming the real failure. Never contains the key.
  String get message {
    switch (reason) {
      case 'timeout':
        return '$provider timed out after 12 seconds — try again.';
      case 'offline':
        return "The phone looks offline — $provider needs internet. Try again when you're back online.";
      case 'bad_response':
        return "$provider sent a reply the app couldn't read — try again.";
      case 'empty':
        return '$provider answered but said nothing — try again.';
      case 'http':
        final d = (detail ?? '').trim();
        if (statusCode != null && d.isNotEmpty) {
          return '$provider failed ($statusCode): $d';
        }
        if (statusCode != null) {
          return '$provider failed ($statusCode) — try again.';
        }
        return '$provider failed — try again.';
      default:
        return '$provider failed — try again.';
    }
  }

  /// String form is the plain-words message, so any `$failure`
  /// interpolation (khata photo, bill photo) names the real reason
  /// instead of leaking `Instance of 'GeminiFailure'`.
  @override
  String toString() => message;
}

/// A provider rejected the saved key (401/403, or Google's 400 with
/// API_KEY_INVALID). [provider] is 'Gemini' or 'NVIDIA'.
class AiAuthException implements Exception {
  final String provider;
  const AiAuthException([this.provider = 'Gemini']);

  /// Plain-words line naming the provider and where to fix the key.
  String get message =>
      'The $provider key was rejected — check it in Settings → '
      'AI Settings ($provider key).';

  /// String form is the plain-words message, so any `$failure`
  /// interpolation names the real reason instead of leaking
  /// `Instance of 'AiAuthException'`.
  @override
  String toString() => message;
}

/// Where an Ask-bar answer came from: Gemini first, NVIDIA NIM fallback.
enum AiAnswerSource { gemini, nvidia }

/// One Ask-bar answer from the cloud fallback, with its source so the
/// sheet can say who answered.
class AiAnswer {
  final String text;
  final AiAnswerSource source;
  const AiAnswer(this.text, this.source);
}

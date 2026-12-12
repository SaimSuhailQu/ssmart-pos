import 'dart:convert';

import 'package:http/http.dart' as http;

/// Server-truth reads of RTDB nodes through the Realtime Database REST
/// API (v2.7.165).
///
/// Why REST, not the SDK: with disk persistence on, the RTDB SDK applies
/// latency compensation — reads reflect pending local writes. So an SDK
/// `ref.get()` can return an entry the server never got, and a "landed"
/// verdict built on it is false. Proven 2026-12-11: a fresh wasool
/// (Sahib Khan, Rs. 330 Cash, Today's credit, ~21:16 PKT, new key, not
/// a retry) showed "Khata entry saved" while the server had nothing —
/// the entry `set()` had resolved from the local queue and the verify's
/// SDK `get()` read the same pending copy back as "landed". The balance
/// `update()` from the same save DID land (21:17:23), so the server
/// held a 0 balance against a 330 ledger. v2.7.164 had fixed only the
/// alreadyWritten skip; the fresh-entry path had the same hole, because
/// the verify itself was still an SDK read.
///
/// A REST GET is a separate HTTPS call: it never goes through the SDK,
/// never touches the SDK's local cache, and the server has no knowledge
/// of the phone's pending writes. So a 200 response holding the node
/// proves the server has it, and a 200 holding `null` proves it does
/// not. Anything else — no token, no URL, network failure, timeout,
/// non-200 — is unreadable: the caller must treat it as unknown, never
/// as absent and never as present.
///
/// The token is fetched fresh on every read (a cached non-expired token
/// is returned as-is; an expired one is refreshed by FirebaseAuth). A
/// missing signed-in user means no token, hence unknown — the verify
/// fails closed, never success.
class RtdbRestReader {
  RtdbRestReader({
    required Future<String?> Function() getIdToken,
    required String? databaseUrl,
    http.Client? client,
  })  : _getIdToken = getIdToken,
        _databaseUrl = databaseUrl,
        _client = client ?? http.Client();

  final Future<String?> Function() _getIdToken;
  final String? _databaseUrl;
  final http.Client _client;

  /// Read [path] (SDK path form, e.g. `customer_khata/<id>/<key>`, no
  /// leading slash, no `.json`) from the server. Returns a record:
  /// `ok` false when the server could not be read at all — no token,
  /// no URL, network failure, timeout, non-200; `value` is the decoded
  /// JSON, null when the server holds nothing at the path. A node
  /// holding a scalar (`false`, `0`, `""`) decodes to that scalar, not
  /// null — presence is `value != null`, never truthiness.
  ///
  /// One retry (v2.7.199, API audit): a verify read is read-only and
  /// idempotent, so a single retry on a RETRYABLE failure costs
  /// nothing and saves the user a false "could not verify" when the
  /// network blips mid-save. Retryable is a 429/5xx answer or a
  /// thrown network/timeout error; a 400/401/403/404 answer is final
  /// (retrying a refused read cannot make it succeed) and is never
  /// retried. The token fetch is NOT retried — a token failure is an
  /// auth problem, and the read fails closed either way.
  static const _maxAttempts = 2;
  static const _retryDelay = Duration(milliseconds: 500);

  static bool _isRetryableStatus(int status) =>
      status == 429 || (status >= 500 && status < 600);

  Future<({bool ok, dynamic value})> readJson(
    String path, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      final token =
          await _getIdToken().timeout(const Duration(seconds: 3));
      final base = _databaseUrl;
      if (token == null || token.isEmpty || base == null || base.isEmpty) {
        return (ok: false, value: null);
      }
      final segments =
          path.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty) return (ok: false, value: null);
      segments[segments.length - 1] = '${segments.last}.json';
      final uri = Uri.parse(base).replace(
        pathSegments: segments,
        queryParameters: {'auth': token},
      );
      for (var attempt = 1;; attempt++) {
        try {
          final response = await _client.get(uri).timeout(timeout);
          if (response.statusCode == 200) {
            final body = response.body.trim();
            if (body.isEmpty || body == 'null') {
              return (ok: true, value: null);
            }
            return (ok: true, value: jsonDecode(body));
          }
          if (_isRetryableStatus(response.statusCode) &&
              attempt < _maxAttempts) {
            await Future.delayed(_retryDelay);
            continue;
          }
          return (ok: false, value: null);
        } catch (_) {
          if (attempt < _maxAttempts) {
            await Future.delayed(_retryDelay);
            continue;
          }
          return (ok: false, value: null);
        }
      }
    } catch (_) {
      return (ok: false, value: null);
    }
  }
}

/// Normalize a decoded REST body into the Map shape the SDK's
/// `DataSnapshot.value` would have had for a node: RTDB's REST API
/// returns a JSON array when a node's keys are a 0-based integer
/// sequence, while the SDK returns a Map — callers that index by key
/// must see a Map either way. A null body stays null (absent node); a
/// scalar body is not a node and yields null.
Map<String, dynamic>? restBodyAsMap(dynamic value) {
  if (value == null) return null;
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is List) {
    final out = <String, dynamic>{};
    for (var i = 0; i < value.length; i++) {
      if (value[i] != null) out[i.toString()] = value[i];
    }
    return out;
  }
  return null;
}

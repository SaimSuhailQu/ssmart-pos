import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ssmart_pos_admin/core/utils/rtdb_rest_read.dart';
import 'package:ssmart_pos_admin/core/utils/write_guard.dart';

/// Server-truth verification (v2.7.165).
///
/// The incident, 2026-12-11 ~21:16 PKT: the user re-entered a wasool
/// FRESH (Sahib Khan, Rs. 330 Cash, Today's credit — a new idempotency
/// key, not a retry) and the app showed "Khata entry saved". Live data
/// minutes later: Sahib Khan's ledger still had exactly 6 entries,
/// balance still 330; zero entries landed anywhere after 21:00 PKT; no
/// tombstone; not under any other customer. The fresh entry never
/// reached the server — yet the verify had claimed "landed". The same
/// save's balance write DID land (21:17:23), so the server held a 0
/// stored balance against a 330 ledger.
///
/// The mechanism: with disk persistence on, the RTDB SDK applies
/// latency compensation — reads reflect pending local writes. The entry
/// `set()` resolved from the local queue and the verify's SDK `get()`
/// read the same pending copy back as "landed". v2.7.164 had fixed only
/// the alreadyWritten skip; the fresh-entry path had the same hole,
/// because the verify itself was still an SDK read.
///
/// These tests pin the replacement: the verify reads through the RTDB
/// REST API, which never touches the SDK cache — a 200 holding the node
/// proves the server has it, a 200 holding `null` proves it does not,
/// and anything unreadable is unknown, never success. The regression
/// test is the server-null case: the SDK cache would say "present"
/// (the pending local copy), the REST read says absent, and the
/// decision must be notLanded — the cache must never flip it.
void main() {
  const dbUrl = 'https://ssmart-c6e43-default-rtdb.firebaseio.com';
  const entryPath = 'customer_khata/quick_34061d6a166e5e94/khata_test_1';

  RtdbRestReader readerWith(MockClient client, {String? token = 'tok123'}) {
    return RtdbRestReader(
      getIdToken: () async => token,
      databaseUrl: dbUrl,
      client: client,
    );
  }

  group('RtdbRestReader.readJson', () {
    test('server holds the node: ok, decoded value', () async {
      final reader = readerWith(MockClient((request) async {
        return http.Response(
          '{"id":"khata_test_1","amount":330}',
          200,
        );
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isTrue);
      expect(read.value, isA<Map>());
      expect(read.value['amount'], 330);
    });

    test('server holds null: ok, value null — the Dec 11 regression', () async {
      // The phone's SDK cache holds the pending local copy of this
      // entry (the 21:16 fresh wasool), so an SDK get() would say
      // "present". The REST read asks the server, which has nothing.
      final reader = readerWith(MockClient((request) async {
        return http.Response('null', 200);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isTrue);
      expect(read.value, isNull);
    });

    test('server 403: unreadable, never absent', () async {
      final reader = readerWith(MockClient((request) async {
        return http.Response('Permission denied', 403);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
      expect(read.value, isNull);
    });

    test('server 500: unreadable, never absent', () async {
      final reader = readerWith(MockClient((request) async {
        return http.Response('error', 500);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
    });

    test('network failure: unreadable, never absent', () async {
      final reader = readerWith(MockClient((request) async {
        throw const SocketException('no route to host');
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
    });

    test('client exception: unreadable, never absent', () async {
      final reader = readerWith(MockClient((request) async {
        throw http.ClientException('connection closed');
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
    });

    test('no signed-in user (no token): unreadable, no HTTP call', () async {
      var called = false;
      final reader = readerWith(
        MockClient((request) async {
          called = true;
          return http.Response('null', 200);
        }),
        token: null,
      );
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
      expect(called, isFalse);
    });

    test('no database URL: unreadable, no HTTP call', () async {
      var called = false;
      final reader = RtdbRestReader(
        getIdToken: () async => 'tok123',
        databaseUrl: null,
        client: MockClient((request) async {
          called = true;
          return http.Response('null', 200);
        }),
      );
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
      expect(called, isFalse);
    });

    test('request hits the node path with the auth token', () async {
      Uri? seen;
      final reader = readerWith(MockClient((request) async {
        seen = request.url;
        return http.Response('null', 200);
      }));
      await reader.readJson(entryPath);
      expect(seen, isNotNull);
      expect(seen!.host, 'ssmart-c6e43-default-rtdb.firebaseio.com');
      expect(seen!.path, '/customer_khata/quick_34061d6a166e5e94/khata_test_1.json');
      expect(seen!.queryParameters['auth'], 'tok123');
    });

    test('path segments are percent-encoded', () async {
      Uri? seen;
      final reader = readerWith(MockClient((request) async {
        seen = request.url;
        return http.Response('null', 200);
      }));
      await reader.readJson('customer_khata/a b/khata_1');
      expect(seen!.path, contains('a%20b'));
    });

    test('a node holding scalar false decodes to false, not null', () async {
      // Presence is `value != null`, never truthiness: a node holding
      // `false` is present on the server.
      final reader = readerWith(MockClient((request) async {
        return http.Response('false', 200);
      }));
      final read = await reader.readJson('some/flag');
      expect(read.ok, isTrue);
      expect(read.value, isFalse);
    });

    test('a node holding 0 decodes to 0, not null', () async {
      final reader = readerWith(MockClient((request) async {
        return http.Response('0', 200);
      }));
      final read = await reader.readJson('some/count');
      expect(read.ok, isTrue);
      expect(read.value, 0);
    });

    test('500 then 200: one retry, read succeeds', () async {
      // A transient 5xx mid-save must not report "could not verify"
      // when the server answers on the retry (v2.7.199 API audit).
      var calls = 0;
      final reader = readerWith(MockClient((request) async {
        calls++;
        if (calls == 1) return http.Response('error', 500);
        return http.Response('{"amount":330}', 200);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isTrue);
      expect(read.value['amount'], 330);
      expect(calls, 2);
    });

    test('500 twice: retried once, still unreadable', () async {
      var calls = 0;
      final reader = readerWith(MockClient((request) async {
        calls++;
        return http.Response('error', 500);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
      expect(calls, 2);
    });

    test('403 is final: never retried', () async {
      var calls = 0;
      final reader = readerWith(MockClient((request) async {
        calls++;
        return http.Response('Permission denied', 403);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isFalse);
      expect(calls, 1);
    });

    test('network failure then 200: one retry, read succeeds', () async {
      var calls = 0;
      final reader = readerWith(MockClient((request) async {
        calls++;
        if (calls == 1) throw const SocketException('no route to host');
        return http.Response('{"amount":330}', 200);
      }));
      final read = await reader.readJson(entryPath);
      expect(read.ok, isTrue);
      expect(read.value['amount'], 330);
      expect(calls, 2);
    });
  });

  group('REST verify decision', () {
    test('REST says the server holds it: landed', () {
      expect(
        writeVerifyOutcome(online: true, present: true),
        WriteVerifyOutcome.landed,
      );
    });

    test(
        'REST says the server holds null: notLanded even though the '
        'phone cache holds the pending copy', () {
      // This is the 2026-12-11 fresh-entry regression: the SDK cache
      // would report the entry present (pending local write), the REST
      // read reports absent, and the decision must be notLanded. The
      // cache must never flip a REST absent into a landing.
      expect(
        writeVerifyOutcome(online: true, present: false),
        WriteVerifyOutcome.notLanded,
      );
    });

    test('REST unreadable: unknown, never success or failure', () {
      expect(
        writeVerifyOutcome(online: true, present: null),
        WriteVerifyOutcome.unknown,
      );
    });
  });

  group('restBodyAsMap', () {
    test('a Map body passes through', () {
      expect(
        restBodyAsMap({'a': 1, 'b': 2}),
        {'a': 1, 'b': 2},
      );
    });

    test('a List body becomes an index-keyed Map', () {
      // RTDB REST returns a JSON array when a node's keys are a 0-based
      // integer sequence; the SDK returns a Map. Callers index by key.
      expect(
        restBodyAsMap(['x', null, 'z']),
        {'0': 'x', '2': 'z'},
      );
    });

    test('null stays null (absent node)', () {
      expect(restBodyAsMap(null), isNull);
    });

    test('a scalar body is not a node', () {
      expect(restBodyAsMap(42), isNull);
      expect(restBodyAsMap('text'), isNull);
    });

    test('a decoded JSON object round-trips through jsonDecode', () {
      final decoded = jsonDecode(
        '{"quick_1":{"balance":330},"5":{"balance":6903}}',
      );
      final map = restBodyAsMap(decoded);
      expect(map?['quick_1']['balance'], 330);
      expect(map?['5']['balance'], 6903);
    });
  });
}

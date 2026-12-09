import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_bill_photo.dart';
import 'package:ssmart_pos_admin/core/commands/ai_interpreter.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

void main() {
  group('parseBillPhotoJson', () {
    test('a full certain read parses vendor, date, lines and total', () {
      final read = parseBillPhotoJson({
        'vendor': 'Falak Naz',
        'vendorConfidence': 'certain',
        'date': '2026-12-09',
        'lines': [
          {
            'name': 'Coca-Cola 1.5L',
            'quantity': 12,
            'amount': 8520,
            'confidence': 'certain',
          },
          {
            'name': 'Sprite 1L',
            'quantity': 6,
            'amount': 1980,
            'confidence': 'certain',
          },
        ],
        'total': 10500,
        'totalConfidence': 'certain',
      });
      expect(read.vendorName, 'Falak Naz');
      expect(read.vendorUncertain, isFalse);
      expect(read.billDate, DateTime(2026, 12, 9));
      expect(read.lines.length, 2);
      expect(read.lines.first.name, 'Coca-Cola 1.5L');
      expect(read.lines.first.quantity, 12);
      expect(read.lines.first.amount, 8520);
      expect(read.total, 10500);
      expect(read.totalFromLines, isFalse);
      expect(read.totalMismatch, isFalse);
      expect(read.uncertain, isFalse);
      expect(read.linesTotal, 10500);
    });

    test('an unsure field stays unsure, never silently certain', () {
      final read = parseBillPhotoJson({
        'vendor': 'Falak Naz',
        'vendorConfidence': 'unsure',
        'date': '',
        'lines': [
          {
            'name': 'Coca-Cola 1.5L',
            'quantity': 12,
            'amount': 8520,
            'confidence': 'unsure',
          },
        ],
        'total': 8520,
        'totalConfidence': 'certain',
      });
      expect(read.vendorUncertain, isTrue);
      expect(read.billDate, isNull);
      expect(read.lines.first.uncertain, isTrue);
      expect(read.uncertain, isTrue);
    });

    test('a line whose amount cannot be read keeps a null amount', () {
      final read = parseBillPhotoJson({
        'vendor': 'Falak Naz',
        'vendorConfidence': 'certain',
        'date': '',
        'lines': [
          {'name': 'Coca-Cola 1.5L', 'quantity': 12, 'amount': 8520, 'confidence': 'certain'},
          {'name': 'Fanta 1L', 'quantity': 6, 'amount': null, 'confidence': 'unsure'},
        ],
        'total': 8520,
        'totalConfidence': 'certain',
      });
      expect(read.lines.last.amount, isNull);
      expect(read.lines.last.uncertain, isTrue);
      expect(read.unreadLines.map((line) => line.name), ['Fanta 1L']);
      // The unread line counts as nothing in the sum — never a zero.
      expect(read.linesTotal, 8520);
    });

    test('no total read means the total is the lines added up', () {
      final read = parseBillPhotoJson({
        'vendor': 'Falak Naz',
        'vendorConfidence': 'certain',
        'date': '',
        'lines': [
          {'name': 'Coca-Cola 1.5L', 'quantity': 12, 'amount': 8520, 'confidence': 'certain'},
        ],
        'total': null,
        'totalConfidence': 'unsure',
      });
      expect(read.total, 8520);
      expect(read.totalFromLines, isTrue);
      expect(read.totalMismatch, isFalse);
    });

    test('nothing read at all keeps a null total, never a silent zero', () {
      final read = parseBillPhotoJson({
        'vendor': '',
        'vendorConfidence': 'unsure',
        'date': '',
        'lines': [],
        'total': null,
        'totalConfidence': 'unsure',
      });
      expect(read.total, isNull);
      expect(read.vendorName, isEmpty);
      expect(read.vendorUncertain, isTrue);
    });

    test('lines disagreeing with the bill total by more than a rupee flag a mismatch', () {
      final read = parseBillPhotoJson({
        'vendor': 'Falak Naz',
        'vendorConfidence': 'certain',
        'date': '',
        'lines': [
          {'name': 'Coca-Cola 1.5L', 'quantity': 12, 'amount': 9500, 'confidence': 'certain'},
        ],
        'total': 10000,
        'totalConfidence': 'certain',
      });
      expect(read.totalMismatch, isTrue);
      // The total written stays the bill's read total.
      expect(read.total, 10000);
    });

    test('a one-rupee rounding difference is not a mismatch', () {
      final read = parseBillPhotoJson({
        'vendor': 'Falak Naz',
        'vendorConfidence': 'certain',
        'date': '',
        'lines': [
          {'name': 'Coca-Cola 1.5L', 'quantity': 12, 'amount': 9999, 'confidence': 'certain'},
        ],
        'total': 10000,
        'totalConfidence': 'certain',
      });
      expect(read.totalMismatch, isFalse);
    });

    test('dates parse in yyyy-MM-dd and dd-MM-yyyy; a bad date is null', () {
      expect(
        parseBillPhotoJson({'vendor': 'X', 'lines': [], 'total': 1, 'date': '2026-12-09'}).billDate,
        DateTime(2026, 12, 9),
      );
      expect(
        parseBillPhotoJson({'vendor': 'X', 'lines': [], 'total': 1, 'date': '09-12-2026'}).billDate,
        DateTime(2026, 12, 9),
      );
      expect(
        parseBillPhotoJson({'vendor': 'X', 'lines': [], 'total': 1, 'date': 'not a date'}).billDate,
        isNull,
      );
    });
  });

  group('parseBillPhotoText', () {
    test('fenced JSON is extracted; no JSON object returns null', () {
      const fenced = '```json\n{"vendor":"Falak Naz","vendorConfidence":"certain","date":"","lines":[],"total":5000,"totalConfidence":"certain"}\n```';
      final read = parseBillPhotoText(fenced);
      expect(read, isNotNull);
      expect(read!.vendorName, 'Falak Naz');
      expect(read.total, 5000);
      expect(parseBillPhotoText('not a bill at all'), isNull);
    });
  });

  group('matchBillVendor', () {
    const vendors = [
      NameEntry('v1', 'Falak Naz'),
      NameEntry('v2', 'Falak Traders'),
      NameEntry('v3', 'Laal Traders'),
    ];

    test('exact and substring names match clearly', () {
      expect(matchBillVendor('Falak Naz', vendors).vendor?.id, 'v1');
      expect(matchBillVendor('Falak N', vendors).vendor?.id, 'v1');
    });

    test('two close vendors are ambiguous, never guessed', () {
      final match = matchBillVendor('Falak', [
        const NameEntry('v1', 'Falak Naz'),
        const NameEntry('v2', 'Falak Traders'),
      ]);
      expect(match.vendor, isNull);
      expect(match.ambiguous, isTrue);
      expect(match.candidates.map((c) => c.id), ['v1', 'v2']);
    });

    test('a weak best match is ambiguous even with no rival', () {
      // 'Falak Nz' scores ~0.56 against 'Falak Naz' — above the
      // 0.55 bar, below the 0.75 clear bar — so it is ambiguous,
      // never silently matched.
      final match = matchBillVendor('Falak Nz', vendors);
      expect(match.vendor, isNull);
      expect(match.ambiguous, isTrue);
    });

    test('nothing close is no match', () {
      final match = matchBillVendor('Zia Eggs', vendors);
      expect(match.noMatch, isTrue);
      expect(match.vendor, isNull);
      expect(match.candidates, isEmpty);
    });

    test('an empty read name matches nothing', () {
      expect(matchBillVendor('', vendors).noMatch, isTrue);
    });
  });

  group('billPhotoToParsedCommand', () {
    const vendors = [NameEntry('v1', 'Falak Naz')];

    BillPhotoRead readOf({double? total = 10500, String vendor = 'Falak Naz'}) =>
        BillPhotoRead(
          vendorName: vendor,
          vendorUncertain: false,
          billDate: DateTime(2026, 12, 9),
          lines: const [
            BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 8520),
            BillPhotoLine(name: 'Sprite 1L', quantity: 6, amount: 1980),
          ],
          total: total,
          totalUncertain: false,
          totalFromLines: false,
        );

    test('a matched vendor and a total make a confident vendor order', () {
      final cmd = billPhotoToParsedCommand(
        readOf(),
        vendors,
        photoDataUrl: 'data:image/jpeg;base64,AAA',
      );
      expect(cmd.action, CommandAction.vendorOrder);
      expect(cmd.entityName, 'Falak Naz');
      expect(cmd.entityId, 'v1');
      expect(cmd.amount, 10500);
      expect(cmd.confident, isTrue);
      expect(cmd.billLines.length, 2);
      expect(cmd.entryDate, DateTime(2026, 12, 9));
      expect(cmd.billPhotoDataUrl, 'data:image/jpeg;base64,AAA');
      expect(cmd.billVendorCandidates, isEmpty);
    });

    test('an ambiguous vendor reaches the card for picking', () {
      // The read name is 'Falak' — a substring of both vendors at
      // 0.85 — so neither wins and the card must ask. (An exact
      // 'Falak Naz' read is a clear 1.0 match, not ambiguous.)
      final cmd = billPhotoToParsedCommand(
        readOf(vendor: 'Falak'),
        const [NameEntry('v1', 'Falak Naz'), NameEntry('v2', 'Falak Traders')],
        photoDataUrl: 'data:image/jpeg;base64,AAA',
      );
      expect(cmd.entityId, isNull);
      expect(cmd.billVendorCandidates.map((c) => c.id), ['v1', 'v2']);
      expect(cmd.confident, isTrue);
    });

    test('no total read means not confident', () {
      final cmd = billPhotoToParsedCommand(
        readOf(total: null),
        vendors,
        photoDataUrl: 'data:image/jpeg;base64,AAA',
      );
      expect(cmd.amount, isNull);
      expect(cmd.confident, isFalse);
    });
  });

  group('billPhotoNeedsReview', () {
    ParsedCommand billCmd({
      double? amount = 10500,
      String? entityId = 'v1',
      bool billVendorIsNew = false,
      bool billUncertain = false,
    }) =>
        ParsedCommand(
          action: CommandAction.vendorOrder,
          entityName: 'Falak Naz',
          entityId: entityId,
          amount: amount,
          preview: 'Add a bill.',
          confident: amount != null,
          billLines: const [
            BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 8520),
          ],
          billUncertain: billUncertain,
          billVendorIsNew: billVendorIsNew,
        );

    test('a non-bill entry needs no review', () {
      const cmd = ParsedCommand(
        action: CommandAction.vendorOrder,
        entityName: 'Falak Naz',
        amount: 5000,
        preview: 'Order.',
        confident: true,
      );
      expect(billPhotoNeedsReview(cmd, checked: false), isNull);
    });

    test('no total blocks Confirm', () {
      expect(
        billPhotoNeedsReview(billCmd(amount: null), checked: true),
        contains('total could not be read'),
      );
    });

    test('an unresolved vendor blocks Confirm', () {
      expect(
        billPhotoNeedsReview(billCmd(entityId: null), checked: true),
        contains('Pick which vendor'),
      );
    });

    test('an unreadable vendor name says to retake or type it', () {
      const cmd = ParsedCommand(
        action: CommandAction.vendorOrder,
        amount: 10500,
        preview: 'Add a bill.',
        confident: true,
        billLines: [
          BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 8520),
        ],
      );
      expect(
        billPhotoNeedsReview(cmd, checked: true),
        contains('vendor could not be read'),
      );
    });

    test('an unsure read blocks Confirm until checked', () {
      expect(
        billPhotoNeedsReview(billCmd(billUncertain: true), checked: false),
        contains('Check the ? figures'),
      );
      expect(
        billPhotoNeedsReview(billCmd(billUncertain: true), checked: true),
        isNull,
      );
    });

    test('a vendor confirmed as new passes the review', () {
      expect(
        billPhotoNeedsReview(
          billCmd(entityId: null, billVendorIsNew: true),
          checked: true,
        ),
        isNull,
      );
    });

    test('a resolved, checked bill passes', () {
      expect(billPhotoNeedsReview(billCmd(), checked: false), isNull);
    });
  });

  group('billLinesToPoItems', () {
    test('lines map to product_name/qty/cost_price; unread lines are skipped', () {
      final items = billLinesToPoItems(const [
        BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 8520),
        BillPhotoLine(name: 'Fanta 1L', quantity: 6, amount: null, uncertain: true),
        BillPhotoLine(name: 'Sprite 1L', quantity: 3, amount: 1000),
      ]);
      expect(items.length, 2);
      expect(items.first['product_name'], 'Coca-Cola 1.5L');
      expect(items.first['qty'], 12);
      expect(items.first['cost_price'], 710.0);
      expect(items.last['cost_price'], 333.33);
    });
  });

  group('brainEntrySentence for a photographed bill', () {
    test('the sentence names the lines; the reasoning carries the mismatch and the unread lines', () {
      const cmd = ParsedCommand(
        action: CommandAction.vendorOrder,
        entityName: 'Falak Naz',
        entityId: 'v1',
        amount: 10000,
        preview: 'Add a bill.',
        confident: true,
        billLines: [
          BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 9500),
          BillPhotoLine(name: 'Fanta 1L', quantity: 6, amount: null, uncertain: true),
        ],
      );
      final sentence = brainEntrySentence(cmd);
      expect(sentence.sentence, contains('Add a bill of Rs. 10,000 from Falak Naz'));
      expect(sentence.sentence, contains('2 lines from the photo'));
      expect(sentence.reasoning, contains('lines add to Rs. 9,500'));
      expect(sentence.reasoning, contains('Could not read: Fanta 1L'));
    });

    test('a total from the lines says so', () {
      const cmd = ParsedCommand(
        action: CommandAction.vendorOrder,
        entityName: 'Falak Naz',
        entityId: 'v1',
        amount: 8520,
        preview: 'Add a bill.',
        confident: true,
        billLines: [
          BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 8520),
        ],
        billTotalFromLines: true,
      );
      final sentence = brainEntrySentence(cmd);
      expect(sentence.reasoning, contains('total is the lines added up'));
    });
  });

  group('AiCommandInterpreter.readBillPhoto', () {
    const geminiBillBody =
        '{"candidates": [{"content": {"parts": [{"text": "{\\"vendor\\":\\"Falak Naz\\",\\"vendorConfidence\\":\\"certain\\",\\"date\\":\\"2026-12-09\\",\\"lines\\":[{\\"name\\":\\"Coca-Cola 1.5L\\",\\"quantity\\":12,\\"amount\\":8520,\\"confidence\\":\\"certain\\"}],\\"total\\":8520,\\"totalConfidence\\":\\"certain\\"}"}]}}]}';
    const nvidiaBillBody =
        '{"choices": [{"message": {"role": "assistant", "content": "{\\"vendor\\":\\"Falak Naz\\",\\"vendorConfidence\\":\\"certain\\",\\"date\\":\\"2026-12-09\\",\\"lines\\":[{\\"name\\":\\"Coca-Cola 1.5L\\",\\"quantity\\":12,\\"amount\\":8520,\\"confidence\\":\\"certain\\"}],\\"total\\":8520,\\"totalConfidence\\":\\"certain\\"}"}}]}';

    test('Gemini reads the bill; the photo rides as inline data', () async {
      http.Request? geminiCall;
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          geminiCall = request as http.Request;
          return http.Response(geminiBillBody, 200);
        }
        return http.Response('{}', 404);
      });
      final read = await AiCommandInterpreter.readBillPhoto(
        [1, 2, 3],
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(read, isNotNull);
      expect(read!.vendorName, 'Falak Naz');
      expect(read.total, 8520);
      expect(read.lines.length, 1);
      final body = jsonDecode(geminiCall!.body) as Map<String, dynamic>;
      final parts =
          (body['contents'] as List).first['parts'] as List;
      expect(
        parts.any((p) => (p as Map).containsKey('inline_data')),
        isTrue,
      );
    });

    test('Gemini fails → NVIDIA reads the bill from an image_url', () async {
      http.Request? nvidiaCall;
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 404, "message": "models/gemini-3.6-flash is not found.", "status": "NOT_FOUND"}}',
            404,
          );
        }
        nvidiaCall = request as http.Request;
        return http.Response(nvidiaBillBody, 200);
      });
      final read = await AiCommandInterpreter.readBillPhoto(
        [1, 2, 3],
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(read, isNotNull);
      expect(read!.vendorName, 'Falak Naz');
      expect(nvidiaCall, isNotNull);
      expect(nvidiaCall!.body, contains('image_url'));
      expect(nvidiaCall!.body, contains('data:image/jpeg;base64,'));
      expect(nvidiaCall!.body,
          contains('nemotron-3-nano-omni-30b-a3b-reasoning'));
    });

    test('no keys saved returns null', () async {
      final client = MockClient((request) async => http.Response('{}', 200));
      final read = await AiCommandInterpreter.readBillPhoto(
        [1, 2, 3],
        client: client,
      );
      expect(read, isNull);
    });

    test('a rejected Gemini key throws AiAuthException', () async {
      final client = MockClient((request) async => http.Response(
            '{"error": {"code": 400, "message": "API key not valid.", "status": "INVALID_ARGUMENT", "details": [{"reason": "API_KEY_INVALID"}]}}',
            400,
          ));
      Object? thrown;
      try {
        await AiCommandInterpreter.readBillPhoto(
          [1, 2, 3],
          client: client,
          geminiKeyOverride: 'bad-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<AiAuthException>());
    });

    test('a reply with no JSON is a bad reply, not an empty bill', () async {
      final client = MockClient((request) async => http.Response(
            '{"candidates": [{"content": {"parts": [{"text": "I cannot read this."}]}}]}',
            200,
          ));
      Object? thrown;
      try {
        await AiCommandInterpreter.readBillPhoto(
          [1, 2, 3],
          client: client,
          geminiKeyOverride: 'gemini-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GeminiFailure>());
      expect((thrown as GeminiFailure).reason, 'bad_response');
    });
  });
}

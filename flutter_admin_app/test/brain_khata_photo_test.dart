import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';

/// Pure tests for the khata photo read + confirm gate (v2.7.155):
/// photograph a paper khata page, read the udhaar, confirm before
/// adding. The fixtures are the JSON the vision model returns for a
/// handwritten page — dates as written on paper (dd-MM-yyyy, the
/// two-digit-year form, "10 Dec" already normalised by the model),
/// amounts as numbers or comma'd strings, loan/payment directions,
/// and the unsure marks handwriting earns.
void main() {
  Map<String, dynamic> page({
    String person = 'Jamshad Mamu',
    String personConfidence = 'certain',
    List<Map<String, dynamic>> entries = const [],
  }) {
    return {
      'person': person,
      'personConfidence': personConfidence,
      'entries': entries,
    };
  }

  Map<String, dynamic> entry({
    String? date = '10-12-2026',
    Object? amount = 5000,
    String type = 'loan',
    String note = 'atta',
    String confidence = 'certain',
  }) {
    return {
      'date': date,
      'amount': amount,
      'type': type,
      'note': note,
      'confidence': confidence,
    };
  }

  group('parseKhataPhotoJson', () {
    test('loan and payment lines parse with dates and notes', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(),
        entry(
          date: '09-12-2026',
          amount: 2000,
          type: 'payment',
          note: 'wasool',
        ),
      ]));
      expect(read.personName, 'Jamshad Mamu');
      expect(read.lines.length, 2);
      expect(read.lines[0].type, 'LOAN');
      expect(read.lines[0].amount, 5000.0);
      expect(read.lines[0].date, DateTime(2026, 12, 10));
      expect(read.lines[0].note, 'atta');
      expect(read.lines[0].writable, isTrue);
      expect(read.lines[1].type, 'PAYMENT');
      expect(read.lines[1].date, DateTime(2026, 12, 9));
      expect(read.loanTotal, 5000.0);
      expect(read.paymentTotal, 2000.0);
    });

    test('two-digit-year paper dates parse to 20yy', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(date: '10-12-26'),
        entry(date: '9/12/26', amount: 100, type: 'payment'),
      ]));
      expect(read.lines[0].date, DateTime(2026, 12, 10));
      expect(read.lines[1].date, DateTime(2026, 12, 9));
    });

    test('already-normalised yyyy-MM-dd dates parse unchanged', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(date: '2026-12-10'),
      ]));
      expect(read.lines[0].date, DateTime(2026, 12, 10));
    });

    test('amounts as comma strings parse; unreadable amount is not added', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(amount: '5,000'),
        entry(amount: null, note: 'cheeni', confidence: 'unsure'),
      ]));
      expect(read.lines[0].amount, 5000.0);
      expect(read.lines[1].amount, isNull);
      expect(read.lines[1].writable, isFalse);
      expect(read.writableLines.length, 1);
      expect(read.unreadLines.length, 1);
    });

    test('unreadable direction is not added, even with a readable amount', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(type: '???'),
      ]));
      expect(read.lines[0].type, isNull);
      expect(read.lines[0].writable, isFalse);
      expect(read.writableLines, isEmpty);
    });

    test('type words: udhaar/wasool/jama map to loan/payment', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(type: 'udhaar'),
        entry(type: 'wasool', amount: 100),
        entry(type: 'jama', amount: 200),
      ]));
      expect(read.lines.map((l) => l.type),
          ['LOAN', 'PAYMENT', 'PAYMENT']);
    });

    test('missing date books today and is unsure', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(date: null),
      ]));
      final line = read.lines[0];
      expect(line.date, isNull);
      expect(line.uncertain, isTrue);
      final now = DateTime.now();
      expect(line.bookDate, DateTime(now.year, now.month, now.day));
    });

    test('unsure confidence marks the line unsure', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(confidence: 'unsure'),
      ]));
      expect(read.lines[0].uncertain, isTrue);
      expect(read.uncertain, isTrue);
    });

    test('a line with no note and no amount is noise, not an entry', () {
      final read = parseKhataPhotoJson(page(entries: [
        entry(amount: null, note: ''),
      ]));
      expect(read.lines, isEmpty);
    });

    test('not a khata page: empty person, no entries', () {
      final read = parseKhataPhotoJson(page(
        person: '',
        personConfidence: 'unsure',
        entries: const [],
      ));
      expect(read.personName, isEmpty);
      expect(read.lines, isEmpty);
      expect(read.writableLines, isEmpty);
    });
  });

  group('parseKhataPhotoText', () {
    test('JSON in fences parses; no JSON returns null', () {
      final read = parseKhataPhotoText(
          '```json\n${'{"person":"Jamshad","personConfidence":"certain","entries":[{"date":"10-12-2026","amount":500,"type":"loan","note":"atta","confidence":"certain"}]}'}\n```');
      expect(read, isNotNull);
      expect(read!.lines.length, 1);
      expect(parseKhataPhotoText('no json here'), isNull);
      expect(parseKhataPhotoText(''), isNull);
    });
  });

  group('khataPhotoPersonConsistent', () {
    test('exact and substring names are consistent', () {
      expect(khataPhotoPersonConsistent('Jamshad Mamu', 'Jamshad Mamu'),
          isTrue);
      expect(khataPhotoPersonConsistent('Jamshad', 'Jamshad Mamu'), isTrue);
      expect(khataPhotoPersonConsistent('Jamshad Mamu', 'Jamshad'), isTrue);
    });

    test('a different person is a mismatch; an unread name is not', () {
      expect(khataPhotoPersonConsistent('MQ', 'Jamshad Mamu'), isFalse);
      expect(khataPhotoPersonConsistent('Falak Naz', 'Jamshad Mamu'), isFalse);
      expect(khataPhotoPersonConsistent('', 'Jamshad Mamu'), isTrue);
    });
  });

  group('khataPhotoNeedsReview', () {
    KhataPhotoRead readWithLines(List<KhataPhotoLine> lines) =>
        KhataPhotoRead(
            personName: 'Jamshad Mamu',
            personUncertain: false,
            lines: lines);

    test('blocked with no writable lines', () {
      final read = readWithLines([
        const KhataPhotoLine(amount: null, type: 'LOAN', note: 'atta'),
      ]);
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [KhataPhotoLineReview(read.lines[0])], nameMismatchAcknowledged: true),
        contains('Nothing readable'),
      );
    });

    test('blocked while an unsure line is unchecked; passes once checked', () {
      final line = KhataPhotoLine(
        date: DateTime(2026, 12, 10),
        amount: 5000,
        type: 'LOAN',
        note: 'atta',
        uncertain: true,
      );
      final read = readWithLines([line]);
      final review = KhataPhotoLineReview(line);
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        contains('Check the ? figures'),
      );
      review.checked = true;
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        isNull,
      );
    });

    test('wasool line blocked until channel and age are both picked', () {
      final line = KhataPhotoLine(
        date: DateTime(2026, 12, 10),
        amount: 2000,
        type: 'PAYMENT',
        note: 'wasool',
      );
      final read = readWithLines([line]);
      final review = KhataPhotoLineReview(line);
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        contains('Cash or Online'),
      );
      review.channel = 'cash';
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        contains('today\'s or older'),
      );
      review.wasoolFor = 'older';
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        isNull,
      );
    });

    test('online wasool blocked until the online method is picked', () {
      final line = KhataPhotoLine(
        date: DateTime(2026, 12, 10),
        amount: 2000,
        type: 'PAYMENT',
      );
      final read = readWithLines([line]);
      final review = KhataPhotoLineReview(line)
        ..channel = 'online'
        ..wasoolFor = 'today';
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        contains('online method'),
      );
      review.onlineMethod = 'JazzCash';
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        isNull,
      );
    });

    test('name mismatch blocks until acknowledged', () {
      final line = KhataPhotoLine(
        date: DateTime(2026, 12, 10),
        amount: 5000,
        type: 'LOAN',
      );
      final read = readWithLines([line]);
      final review = KhataPhotoLineReview(line);
      expect(
        khataPhotoNeedsReview(
            read: read,
            reviews: [review],
            nameMismatchAcknowledged: false),
        contains('does not match this ledger'),
      );
      expect(
        khataPhotoNeedsReview(
            read: read, reviews: [review], nameMismatchAcknowledged: true),
        isNull,
      );
    });

    test('a certain loan line with no mismatch passes at once', () {
      final line = KhataPhotoLine(
        date: DateTime(2026, 12, 10),
        amount: 5000,
        type: 'LOAN',
        note: 'atta',
      );
      final read = readWithLines([line]);
      expect(
        khataPhotoNeedsReview(
            read: read,
            reviews: [KhataPhotoLineReview(line)],
            nameMismatchAcknowledged: true),
        isNull,
      );
    });
  });

  group('duplicate guard on photo lines', () {
    // The ledger already holds the Rs. 5,000 udhaar from 10 Dec (the
    // first photo of the page) and a Rs. 2,000 wasool from 9 Dec.
    final ledger = [
      {
        'type': 'LOAN',
        'amount': 5000,
        'timestamp': '2026-12-10T12:00:00.000',
      },
      {
        'type': 'PAYMENT',
        'amount': 2000,
        'timestamp': '2026-12-09T12:00:00.000',
      },
    ];

    test('photographing the same page twice warns on every line', () {
      final loan = findKhataDuplicate(
        entries: ledger,
        amount: 5000,
        date: DateTime(2026, 12, 10),
        type: 'LOAN',
      );
      expect(loan, isNotNull);
      expect(loan!.kind, 'khata');
      final wasool = findKhataDuplicate(
        entries: ledger,
        amount: 2000,
        date: DateTime(2026, 12, 9),
        type: 'PAYMENT',
      );
      expect(wasool, isNotNull);
    });

    test('a different day, amount or direction is no duplicate', () {
      expect(
        findKhataDuplicate(
          entries: ledger,
          amount: 5000,
          date: DateTime(2026, 12, 11),
          type: 'LOAN',
        ),
        isNull,
      );
      expect(
        findKhataDuplicate(
          entries: ledger,
          amount: 6000,
          date: DateTime(2026, 12, 10),
          type: 'LOAN',
        ),
        isNull,
      );
      expect(
        findKhataDuplicate(
          entries: ledger,
          amount: 5000,
          date: DateTime(2026, 12, 10),
          type: 'PAYMENT',
        ),
        isNull,
      );
    });
  });
}

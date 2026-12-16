import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/utils/khata_batch_paste.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/models/customer.dart';

/// Pure tests for batch khata paste (v2.7.204): paste
/// comma-separated lines (Name, Amount[, Date[, Note]]) to add
/// many khata entries at once. Positive = udhaar given, negative
/// = wasool received, date optional (omitted = today, never
/// future), a third field that is not a date is the note. Names
/// resolve through the photo flow's matcher over full customers
/// AND quick ledgers; unknown names never guess; duplicates warn
/// and stay included; wasool lines demand the Cash/Online and
/// today's/older picks before Confirm.
void main() {
  // Pin "today" so date cases never rot: Wednesday 16 Dec 2026.
  final now = DateTime(2026, 12, 16, 21, 30);
  final today = DateTime(2026, 12, 16);

  CustomerModel customer(String id, String name, {double balance = 0}) =>
      CustomerModel(
        id: id,
        name: name,
        phone: '',
        email: '',
        points: 0,
        balance: balance,
      );

  // The merged people list the sheet resolves against: full
  // customers plus quick ledgers as synthetic rows.
  final people = QuickKhata.mergeRows(
    customers: [
      customer('7', 'Jamshad Mamu', balance: 28020),
      customer('8', 'Shoaib Ries', balance: 28870),
      customer('5', 'MQ', balance: 6903),
    ],
    ledgers: [
      QuickKhataLedger(
        key: QuickKhata.keyForName('Sahib Khan'),
        displayName: 'Sahib Khan',
        balance: 0,
        entryCount: 7,
        lastTimestamp: '2026-12-11T22:07:18',
      ),
      QuickKhataLedger(
        key: QuickKhata.keyForName('Umer'),
        displayName: 'Umer',
        balance: 360,
        entryCount: 3,
        lastTimestamp: '2026-12-11T22:00:00',
      ),
    ],
  );

  const aliases = {'mamu': 'Jamshad Mamu'};

  /// Parse + resolve exactly as the sheet's Preview does.
  List<KhataBatchRowReview> preview(String text) {
    final parsed = parseKhataBatchText(text, now: now);
    final reviews = [
      for (final row in parsed.rows) KhataBatchRowReview(row),
    ];
    for (final review in reviews) {
      if (!review.row.isValid) continue;
      final match = resolveKhataPhotoPerson(
        writtenName: review.row.name,
        aliases: aliases,
        customers: people,
      );
      review.customer = match.customer;
      review.candidates = match.candidates;
    }
    return reviews;
  }

  group('parseKhataBatchText — format', () {
    test('udhaar and wasool lines parse with direction from the sign', () {
      final result = parseKhataBatchText(
        'Shoaib, 500\nMQ, -200',
        now: now,
      );
      expect(result.rows.length, 2);
      expect(result.rows[0].isValid, isTrue);
      expect(result.rows[0].name, 'Shoaib');
      expect(result.rows[0].amount, 500);
      expect(result.rows[0].isWasool, isFalse);
      expect(result.rows[0].type, 'LOAN');
      expect(result.rows[1].amount, -200);
      expect(result.rows[1].isWasool, isTrue);
      expect(result.rows[1].type, 'PAYMENT');
      expect(result.rows[1].absAmount, 200);
    });

    test('omitted date books today and is not backdated', () {
      final row = parseKhataBatchText('Mamu, 160', now: now).rows.single;
      expect(row.date, isNull);
      expect(row.bookDate(today), today);
      expect(row.isBackdated(today), isFalse);
    });

    test('date in DD-MM-YYYY and YYYY-MM-DD both parse', () {
      final result = parseKhataBatchText(
        'Shoaib, 500, 11-12-2026\nMQ, 170, 2026-12-11',
        now: now,
      );
      expect(result.rows[0].date, DateTime(2026, 12, 11));
      expect(result.rows[1].date, DateTime(2026, 12, 11));
      expect(result.rows[0].isBackdated(today), isTrue);
    });

    test('single-digit day and month are accepted', () {
      final row =
          parseKhataBatchText('Shoaib, 500, 1-12-2026', now: now).rows.single;
      expect(row.isValid, isTrue);
      expect(row.date, DateTime(2026, 12, 1));
    });

    test('date plus note: fourth field is the note', () {
      final row = parseKhataBatchText(
        'Shoaib, 500, 11-12-2026, atta',
        now: now,
      ).rows.single;
      expect(row.date, DateTime(2026, 12, 11));
      expect(row.note, 'atta');
    });

    test('third field that is not a date is the note, dated today', () {
      final row = parseKhataBatchText(
        'MQ, -200, paid at counter',
        now: now,
      ).rows.single;
      expect(row.isValid, isTrue);
      expect(row.date, isNull);
      expect(row.note, 'paid at counter');
      expect(row.isWasool, isTrue);
    });

    test('empty third field with a note fourth still parses', () {
      final row =
          parseKhataBatchText('Shoaib, 500, , atta', now: now).rows.single;
      expect(row.isValid, isTrue);
      expect(row.date, isNull);
      expect(row.note, 'atta');
    });

    test('blank lines are ignored but line numbers still count them', () {
      final result = parseKhataBatchText(
        'Shoaib, 500\n\n\nMQ, abc',
        now: now,
      );
      expect(result.rows.length, 2);
      expect(result.rows[0].lineNumber, 1);
      expect(result.rows[1].lineNumber, 4);
      expect(result.rows[1].isValid, isFalse);
    });

    test('CRLF line endings are tolerated', () {
      final result = parseKhataBatchText(
        'Shoaib, 500\r\nMQ, -200\r\n',
        now: now,
      );
      expect(result.rows.length, 2);
      expect(result.hasErrors, isFalse);
    });

    test('decimal amounts parse', () {
      final row =
          parseKhataBatchText('Shoaib, 500.50', now: now).rows.single;
      expect(row.amount, 500.50);
    });
  });

  group('parseKhataBatchText — bad lines named by number', () {
    test('future date is rejected', () {
      final row = parseKhataBatchText(
        'Shoaib, 500, 17-12-2026',
        now: now,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('future'));
    });

    test('impossible date is rejected, never treated as a note', () {
      final row = parseKhataBatchText(
        'Shoaib, 500, 32-13-2026',
        now: now,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('DD-MM-YYYY'));
      expect(row.note, isEmpty);
    });

    test('slash date is rejected by line, not silently defaulted', () {
      final row = parseKhataBatchText(
        'Shoaib, 500, 11/12/2026',
        now: now,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('DD-MM-YYYY'));
    });

    test('thousand separator is rejected with the fix spelled out', () {
      final row =
          parseKhataBatchText('Shoaib, 1,000', now: now).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('1000'));
    });

    test('thousand separator with a date after it is still rejected', () {
      final row = parseKhataBatchText(
        'Shoaib, 12,500, 11-12-2026',
        now: now,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('12500'));
    });

    test('zero and non-numeric amounts are rejected', () {
      final result = parseKhataBatchText(
        'Shoaib, 0\nMQ, abc\nMamu, Rs 160',
        now: now,
      );
      expect(result.rows.every((r) => !r.isValid), isTrue);
      expect(result.errorRows.length, 3);
    });

    test('missing name and single-column lines are rejected', () {
      final result = parseKhataBatchText(', 500\nShoaib', now: now);
      expect(result.rows[0].error, contains('Name is missing'));
      expect(result.rows[1].error, contains('Name, Amount'));
    });

    test('too many commas are rejected', () {
      final row = parseKhataBatchText(
        'Shoaib, 500, 11-12-2026, atta, extra',
        now: now,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('Too many commas'));
    });

    test('note before date shape is rejected with the format named', () {
      final row = parseKhataBatchText(
        'MQ, -200, paid, counter',
        now: now,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('Name, Amount, Date, Note'));
    });

    test('good lines survive beside bad ones', () {
      final result = parseKhataBatchText(
        'Shoaib, 500\nMQ, abc\nMamu, 160',
        now: now,
      );
      expect(result.rows.where((r) => r.isValid).length, 2);
      expect(result.errorRows.single.lineNumber, 2);
    });
  });

  group('name resolution over full customers + quick ledgers', () {
    test('alias: "mamu" resolves to Jamshad Mamu', () {
      final review = preview('mamu, 160').single;
      expect(review.resolved, isTrue);
      expect(review.customer!.name, 'Jamshad Mamu');
      expect(review.ledgerKey, '7');
    });

    test('fuzzy: "Shoaib" resolves to Shoaib Ries', () {
      final review = preview('Shoaib, 500').single;
      expect(review.customer!.name, 'Shoaib Ries');
    });

    test('quick ledger name resolves to its quick key', () {
      final review = preview('Umer, 360').single;
      expect(review.resolved, isTrue);
      expect(review.ledgerKey, QuickKhata.keyForName('Umer'));
      expect(QuickKhata.isQuickKey(review.ledgerKey), isTrue);
    });

    test('unknown "chachu" is unresolved and never guessed', () {
      final review = preview('chachu, 370').single;
      expect(review.resolved, isFalse);
      expect(review.customer, isNull);
      // The quick key it WOULD get if he chooses a new quick khata.
      expect(review.ledgerKey, QuickKhata.keyForName('chachu'));
    });
  });

  group('duplicate flag', () {
    test('ledger duplicate compares against the entry date', () {
      // Existing entry on 11 Dec; the pasted line is backdated to
      // 11 Dec — same customer, date, amount, direction: flag.
      final entries = <Map<String, dynamic>>[
        {
          'type': 'LOAN',
          'amount': 500,
          'timestamp': '2026-12-11T12:00:00',
        },
      ];
      final row = parseKhataBatchText(
        'Shoaib, 500, 11-12-2026',
        now: now,
      ).rows.single;
      final hit = findKhataDuplicate(
        entries: entries,
        amount: row.absAmount,
        date: row.bookDate(today),
        type: row.type,
      );
      expect(hit, isNotNull);
      expect(hit!.date, DateTime(2026, 12, 11));
    });

    test('same amount on a different date does not flag', () {
      final entries = <Map<String, dynamic>>[
        {
          'type': 'LOAN',
          'amount': 500,
          'timestamp': '2026-12-11T12:00:00',
        },
      ];
      final row = parseKhataBatchText('Shoaib, 500', now: now).rows.single;
      final hit = findKhataDuplicate(
        entries: entries,
        amount: row.absAmount,
        date: row.bookDate(today),
        type: row.type,
      );
      expect(hit, isNull);
    });

    test('opposite direction does not flag', () {
      final entries = <Map<String, dynamic>>[
        {
          'type': 'LOAN',
          'amount': 500,
          'timestamp': '2026-12-16T10:00:00',
        },
      ];
      final row = parseKhataBatchText('Shoaib, -500', now: now).rows.single;
      final hit = findKhataDuplicate(
        entries: entries,
        amount: row.absAmount,
        date: row.bookDate(today),
        type: row.type,
      );
      expect(hit, isNull);
    });

    test('a repeated line inside the same paste flags the later one', () {
      final reviews = preview('Shoaib, 500\nShoaib, 500');
      expect(
        khataBatchRepeatsEarlierLine(
            reviews: reviews, index: 0, today: today),
        isFalse,
      );
      expect(
        khataBatchRepeatsEarlierLine(
            reviews: reviews, index: 1, today: today),
        isTrue,
      );
    });

    test('removing the earlier line unflags the later one', () {
      final reviews = preview('Shoaib, 500\nShoaib, 500');
      reviews[0].included = false;
      expect(
        khataBatchRepeatsEarlierLine(
            reviews: reviews, index: 1, today: today),
        isFalse,
      );
    });

    test('same person and amount on different dates is not a repeat', () {
      final reviews =
          preview('Shoaib, 500, 11-12-2026\nShoaib, 500');
      expect(
        khataBatchRepeatsEarlierLine(
            reviews: reviews, index: 1, today: today),
        isFalse,
      );
    });
  });

  group('khataBatchNeedsReview — Confirm gate', () {
    String? gate(
      List<KhataBatchRowReview> reviews, {
      bool peopleReady = true,
      String? channel,
      String? onlineMethod,
      String? wasoolFor,
    }) =>
        khataBatchNeedsReview(
          reviews: reviews,
          peopleReady: peopleReady,
          wasoolChannel: channel,
          wasoolOnlineMethod: onlineMethod,
          wasoolFor: wasoolFor,
        );

    test('all-udhaar batch needs no wasool selector', () {
      final reviews = preview('Shoaib, 500\nMamu, 160');
      expect(gate(reviews), isNull);
    });

    test('unresolved name blocks and names the person', () {
      final reviews = preview('chachu, 370');
      expect(gate(reviews), contains('chachu'));
    });

    test('removing the unresolved row unblocks', () {
      final reviews = preview('Shoaib, 500\nchachu, 370');
      reviews[1].included = false;
      expect(gate(reviews), isNull);
    });

    test('choosing a new quick khata resolves the row', () {
      final reviews = preview('chachu, 370');
      reviews.single.customer = QuickKhata.asCustomer(
        key: QuickKhata.keyForName('chachu'),
        displayName: 'Chachu',
      );
      reviews.single.createQuick = true;
      expect(gate(reviews), isNull);
    });

    test('wasool without Cash/Online pick blocks', () {
      final reviews = preview('MQ, -200');
      expect(gate(reviews), contains('Cash or Online'));
    });

    test('online wasool without a method blocks', () {
      final reviews = preview('MQ, -200');
      expect(
        gate(reviews, channel: 'online', wasoolFor: 'older'),
        contains('online method'),
      );
    });

    test('wasool without today/older pick blocks', () {
      final reviews = preview('MQ, -200');
      expect(
        gate(reviews, channel: 'cash'),
        contains('older credit'),
      );
    });

    test('backdated wasool with both picks passes', () {
      // "Today's credit" for a backdated wasool means credit given
      // on the entry's own date; the gate only demands the pick.
      final reviews = preview('MQ, -200, 11-12-2026');
      expect(
        gate(reviews, channel: 'cash', wasoolFor: 'today'),
        isNull,
      );
      expect(
        gate(reviews, channel: 'online',
            onlineMethod: 'JazzCash', wasoolFor: 'older'),
        isNull,
      );
    });

    test('error rows never block the good rows', () {
      final reviews = preview('Shoaib, 500\nMQ, abc');
      expect(gate(reviews), isNull);
    });

    test('nothing included blocks with a plain message', () {
      final reviews = preview('MQ, abc');
      expect(gate(reviews), contains('Nothing to add'));
      expect(gate(const []), contains('Paste at least one line'));
    });

    test('ledgers still loading blocks', () {
      final reviews = preview('Shoaib, 500');
      expect(gate(reviews, peopleReady: false), contains('Matching names'));
    });
  });

  group('khataBatchTotals', () {
    test('totals count included valid rows only', () {
      final reviews = preview(
        'Shoaib, 500\nShoaib, 300\nMQ, -200\nMamu, 160\nMQ, abc',
      );
      reviews[3].included = false; // Mamu removed by hand.
      final totals = khataBatchTotals(reviews);
      expect(totals.udhaarTotal, 800);
      expect(totals.wasoolTotal, 200);
      expect(totals.entryCount, 3);
      expect(totals.peopleCount, 2);
    });
  });
}

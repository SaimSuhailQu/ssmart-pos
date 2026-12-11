import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/models/customer.dart';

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
        KhataPhotoRead.single(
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

  group('multi-person parse (v2.7.161)', () {
    Map<String, dynamic> multiPage() {
      return {
        'people': [
          {
            'person': 'Jamshad Mamu',
            'personConfidence': 'certain',
            'entries': [
              entry(amount: 5000, note: 'atta'),
              entry(
                date: '09-12-2026',
                amount: 2000,
                type: 'payment',
                note: 'wasool',
              ),
            ],
          },
          {
            'person': 'Shoaib',
            'personConfidence': 'certain',
            'entries': [
              entry(amount: 3800, note: 'atta', date: '10-12-2026'),
            ],
          },
          {
            'person': 'chachu',
            'personConfidence': 'unsure',
            'entries': [
              entry(amount: 1500, note: 'cheeni', date: '08-12-2026'),
            ],
          },
        ],
      };
    }

    test('three people on one page parse into three groups', () {
      final read = parseKhataPhotoJson(multiPage());
      expect(read.groups.length, 3);
      expect(read.groups[0].personName, 'Jamshad Mamu');
      expect(read.groups[0].lines.length, 2);
      expect(read.groups[0].loanTotal, 5000.0);
      expect(read.groups[0].paymentTotal, 2000.0);
      expect(read.groups[1].personName, 'Shoaib');
      expect(read.groups[1].lines.length, 1);
      expect(read.groups[1].loanTotal, 3800.0);
      expect(read.groups[2].personName, 'chachu');
      expect(read.groups[2].personUncertain, isTrue);
      expect(read.groups[2].loanTotal, 1500.0);
      // Aggregates still hold across groups.
      expect(read.loanTotal, 10300.0);
      expect(read.paymentTotal, 2000.0);
      expect(read.lines.length, 4);
    });

    test('old single-person shape still parses to exactly one group', () {
      final read = parseKhataPhotoJson(page(entries: [entry()]));
      expect(read.groups.length, 1);
      expect(read.groups[0].personName, 'Jamshad Mamu');
      expect(read.personName, 'Jamshad Mamu');
    });

    test('a group with no lines is skipped', () {
      final read = parseKhataPhotoJson({
        'people': [
          {
            'person': 'Jamshad Mamu',
            'personConfidence': 'certain',
            'entries': [entry()],
          },
          {
            'person': 'Nobody',
            'personConfidence': 'certain',
            'entries': const [],
          },
        ],
      });
      expect(read.groups.length, 1);
      expect(read.groups[0].personName, 'Jamshad Mamu');
    });

    test('a nameless group parses with an empty person name', () {
      final read = parseKhataPhotoJson({
        'people': [
          {
            'person': '',
            'personConfidence': 'unsure',
            'entries': [entry()],
          },
        ],
      });
      expect(read.groups.length, 1);
      expect(read.groups[0].personName, isEmpty);
      expect(read.groups[0].personUncertain, isTrue);
    });

    test('an empty people list falls back to one empty group', () {
      final read = parseKhataPhotoJson({'people': []});
      expect(read.groups.length, 1);
      expect(read.writableLines, isEmpty);
    });
  });

  group('resolveKhataPhotoPerson — AI name matching (v2.7.161)', () {
    CustomerModel customer(String id, String name) => CustomerModel(
          id: id,
          name: name,
          phone: '',
          email: '',
          points: 0,
          balance: 0,
        );

    final customers = [
      customer('7', 'Jamshad Mamu'),
      customer('8', 'Shoaib Ries'),
      customer('5', 'MQ'),
      customer('9', 'Rashid Uncle'),
    ];

    test('seeded alias: "mamu" resolves to Jamshad Mamu', () {
      final match = resolveKhataPhotoPerson(
        writtenName: 'mamu',
        aliases: {'mamu': 'Jamshad Mamu'},
        customers: customers,
      );
      expect(match.resolved, isTrue);
      expect(match.customer!.name, 'Jamshad Mamu');
    });

    test('"Shoaib" resolves to Shoaib Ries by substring, no alias needed',
        () {
      final match = resolveKhataPhotoPerson(
        writtenName: 'Shoaib',
        aliases: const {},
        customers: customers,
      );
      expect(match.resolved, isTrue);
      expect(match.customer!.name, 'Shoaib Ries');
    });

    test('an exact written name resolves at 1.0', () {
      final match = resolveKhataPhotoPerson(
        writtenName: 'Rashid Uncle',
        aliases: const {},
        customers: customers,
      );
      expect(match.customer!.name, 'Rashid Uncle');
    });

    test('"chachu" with no record is unresolved and never guessed', () {
      final match = resolveKhataPhotoPerson(
        writtenName: 'chachu',
        aliases: const {},
        customers: customers,
      );
      expect(match.resolved, isFalse);
      expect(match.customer, isNull);
      expect(match.candidates, isEmpty);
    });

    test('a learned alias resolves "chachu" next time', () {
      // The pick on the card is recorded as the alias; the next
      // photo with "chachu" resolves automatically.
      final match = resolveKhataPhotoPerson(
        writtenName: 'chachu',
        aliases: {'chachu': 'MQ'},
        customers: customers,
      );
      expect(match.resolved, isTrue);
      expect(match.customer!.name, 'MQ');
    });

    test('two close rivals stay ambiguous with both as picks', () {
      final rivals = [
        customer('8', 'Shoaib Ries'),
        customer('10', 'Shoaib Ahmed'),
      ];
      final match = resolveKhataPhotoPerson(
        writtenName: 'Shoaib',
        aliases: const {},
        customers: rivals,
      );
      expect(match.resolved, isFalse);
      expect(match.ambiguous, isTrue);
      expect(
        match.candidates.map((c) => c.name),
        containsAll(['Shoaib Ries', 'Shoaib Ahmed']),
      );
    });

    test('an alias to a customer that no longer exists falls through', () {
      final match = resolveKhataPhotoPerson(
        writtenName: 'boss',
        aliases: {'boss': 'Nobody Here'},
        customers: customers,
      );
      expect(match.resolved, isFalse);
    });

    test('an empty written name is unresolved', () {
      final match = resolveKhataPhotoPerson(
        writtenName: '',
        aliases: const {},
        customers: customers,
      );
      expect(match.resolved, isFalse);
      expect(match.candidates, isEmpty);
    });
  });

  group('khataPhotoGroupsNeedReview', () {
    CustomerModel customer(String id, String name) => CustomerModel(
          id: id,
          name: name,
          phone: '',
          email: '',
          points: 0,
          balance: 0,
        );

    KhataPhotoGroupReview groupWith({
      required String person,
      required List<KhataPhotoLine> lines,
      CustomerModel? resolvedTo,
      bool ledgerLoaded = true,
    }) {
      final review = KhataPhotoGroupReview(
        group: KhataPhotoPersonGroup(
          personName: person,
          personUncertain: false,
          lines: lines,
        ),
        customer: resolvedTo,
      );
      review.ledgerLoaded = ledgerLoaded;
      review.balance = resolvedTo?.balance ?? 0;
      return review;
    }

    KhataPhotoLine loanLine({double amount = 5000}) => KhataPhotoLine(
          date: DateTime(2026, 12, 10),
          amount: amount,
          type: 'LOAN',
          note: 'atta',
        );

    test('blocked while a group person is unresolved', () {
      final groups = [
        groupWith(person: 'chachu', lines: [loanLine()]),
      ];
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        contains('Pick who "chachu" is'),
      );
      groups[0].customer = customer('5', 'MQ');
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        isNull,
      );
    });

    test('blocked while ledgers are still loading', () {
      final groups = [
        groupWith(
          person: 'Jamshad Mamu',
          lines: [loanLine()],
          resolvedTo: customer('7', 'Jamshad Mamu'),
          ledgerLoaded: false,
        ),
      ];
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: false),
        contains('Matching names'),
      );
    });

    test('blocked while an unsure line is unchecked, per group', () {
      final groups = [
        groupWith(
          person: 'Jamshad Mamu',
          lines: [
            const KhataPhotoLine(
              amount: 5000,
              type: 'LOAN',
              note: 'atta',
              uncertain: true,
            ),
          ],
          resolvedTo: customer('7', 'Jamshad Mamu'),
        ),
      ];
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        contains('Check the ? figures'),
      );
      groups[0].lineReviews[0].checked = true;
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        isNull,
      );
    });

    test('a wasool line blocks until channel and age are picked', () {
      final groups = [
        groupWith(
          person: 'Shoaib',
          lines: [
            const KhataPhotoLine(
              amount: 2000,
              type: 'PAYMENT',
              note: 'wasool',
            ),
          ],
          resolvedTo: customer('8', 'Shoaib Ries'),
        ),
      ];
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        contains('Cash or Online'),
      );
      groups[0].lineReviews[0].channel = 'cash';
      groups[0].lineReviews[0].wasoolFor = 'older';
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        isNull,
      );
    });

    test('a group with nothing writable needs no person', () {
      final groups = [
        groupWith(
          person: 'chachu',
          lines: [
            const KhataPhotoLine(amount: null, type: 'LOAN', note: 'atta'),
          ],
        ),
      ];
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        contains('Nothing readable'),
      );
    });

    test('two resolved groups pass together', () {
      final groups = [
        groupWith(
          person: 'Jamshad Mamu',
          lines: [loanLine()],
          resolvedTo: customer('7', 'Jamshad Mamu'),
        ),
        groupWith(
          person: 'Shoaib',
          lines: [loanLine(amount: 3800)],
          resolvedTo: customer('8', 'Shoaib Ries'),
        ),
      ];
      expect(
        khataPhotoGroupsNeedReview(groups: groups, ledgersReady: true),
        isNull,
      );
    });
  });
}

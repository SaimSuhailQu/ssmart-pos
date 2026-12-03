import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_bulk_import_parser.dart';

// Fixed "today" so future-date tests are deterministic.
final _today = DateTime(2026, 12, 2);

void main() {
  group('parseBulkImportText: valid rows', () {
    test('parses a bill row, method ignored', () {
      final result = parseBulkImportText(
        '2026-10-28, bill, 5800, , Book delivery',
        now: _today,
      );
      expect(result.rows, hasLength(1));
      final row = result.rows.single;
      expect(row.isValid, isTrue);
      expect(row.kind, BulkImportKind.bill);
      expect(row.date, DateTime(2026, 10, 28));
      expect(row.amount, 5800);
      expect(row.method, isNull);
      expect(row.note, 'Book delivery');
    });

    test('parses a payment row with canonical method', () {
      final result = parseBulkImportText(
        '2026-10-26, payment, 2000, Cash, October payment',
        now: _today,
      );
      final row = result.rows.single;
      expect(row.isValid, isTrue);
      expect(row.kind, BulkImportKind.payment);
      expect(row.method, 'Cash');
      expect(row.note, 'October payment');
    });

    test('accepts DD-MM-YYYY dates', () {
      final result = parseBulkImportText(
        '26-10-2026, payment, 2000, Cash,',
        now: _today,
      );
      expect(result.rows.single.date, DateTime(2026, 10, 26));
      expect(result.rows.single.isValid, isTrue);
    });

    test('accepts decimal amounts and missing note column', () {
      final result = parseBulkImportText(
        '2026-11-10, payment, 3000.50, JazzCash',
        now: _today,
      );
      final row = result.rows.single;
      expect(row.isValid, isTrue);
      expect(row.amount, 3000.50);
      expect(row.note, '');
    });

    test('method match is case-insensitive and normalises', () {
      final result = parseBulkImportText(
        '2026-12-02, payment, 3000, cash (tomorrow),',
        now: _today,
      );
      final row = result.rows.single;
      expect(row.isValid, isTrue);
      // Legacy spelling canonicalises to the renamed label.
      expect(row.method, 'Cash (Previous Day)');
    });

    test('new previous-day spelling is accepted', () {
      final result = parseBulkImportText(
        '2026-12-02, payment, 3000, Cash (Previous Day),',
        now: _today,
      );
      expect(result.rows.single.isValid, isTrue);
      expect(result.rows.single.method, 'Cash (Previous Day)');
    });

    test("today's date is allowed", () {
      final result = parseBulkImportText(
        '2026-12-02, bill, 8520, ,',
        now: _today,
      );
      expect(result.rows.single.isValid, isTrue);
    });

    test('bill rows ignore a garbage method column', () {
      final result = parseBulkImportText(
        '2026-10-28, bill, 5800, nonsense,',
        now: _today,
      );
      expect(result.rows.single.isValid, isTrue);
    });
  });

  group('parseBulkImportText: row errors', () {
    test('rejects impossible dates', () {
      for (final text in [
        '2026-02-30, bill, 100, ,',
        '31-04-2026, bill, 100, ,',
        '2026-13-01, bill, 100, ,',
        '2026-00-10, bill, 100, ,',
      ]) {
        final row = parseBulkImportText(text, now: _today).rows.single;
        expect(row.isValid, isFalse, reason: text);
        expect(row.error, contains('Date'));
      }
    });

    test('rejects wrong date formats', () {
      for (final text in [
        '10/26/2026, bill, 100, ,',
        '26 Oct 2026, bill, 100, ,',
        '2026/10/28, bill, 100, ,',
        '28-10-26, bill, 100, ,',
      ]) {
        final row = parseBulkImportText(text, now: _today).rows.single;
        expect(row.isValid, isFalse, reason: text);
      }
    });

    test('rejects future dates', () {
      final row = parseBulkImportText(
        '2026-12-03, bill, 100, ,',
        now: _today,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('future'));
    });

    test('rejects bad, zero, and negative amounts', () {
      for (final text in [
        '2026-10-28, bill, 0, ,',
        '2026-10-28, bill, -500, ,',
        '2026-10-28, bill, Rs 500, ,',
        '2026-10-28, bill, five hundred, ,',
        '2026-10-28, bill, , ,',
        '2026-10-28, bill, 1.2.3, ,',
      ]) {
        final row = parseBulkImportText(text, now: _today).rows.single;
        expect(row.isValid, isFalse, reason: text);
        expect(row.error, contains('Amount'));
      }
    });

    test('rejects thousand separators', () {
      // 1,000 splits into an extra column, so the row fails.
      final row = parseBulkImportText(
        '2026-10-28, bill, 1,000, ,',
        now: _today,
      ).rows.single;
      expect(row.isValid, isFalse);
    });

    test('rejects unknown kind', () {
      final row = parseBulkImportText(
        '2026-10-28, refund, 100, Cash,',
        now: _today,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('bill'));
    });

    test('rejects unknown method on payment rows', () {
      final row = parseBulkImportText(
        '2026-10-28, payment, 100, Card,',
        now: _today,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('Method'));
    });

    test('rejects missing method on payment rows', () {
      final row = parseBulkImportText(
        '2026-10-28, payment, 100, ,',
        now: _today,
      ).rows.single;
      expect(row.isValid, isFalse);
      expect(row.error, contains('method'));
    });

    test('rejects too few and too many columns', () {
      final few = parseBulkImportText(
        '2026-10-28, bill, 100',
        now: _today,
      ).rows.single;
      expect(few.isValid, isFalse);

      final many = parseBulkImportText(
        '2026-10-28, bill, 100, , note, with comma',
        now: _today,
      ).rows.single;
      expect(many.isValid, isFalse);
      expect(many.error, contains('commas'));
    });

    test('one bad row does not poison the others', () {
      final result = parseBulkImportText(
        '2026-10-28, bill, 5800, ,\n'
        'not a row\n'
        '2026-10-26, payment, 2000, Cash,',
        now: _today,
      );
      expect(result.rows, hasLength(3));
      expect(result.rows[0].isValid, isTrue);
      expect(result.rows[1].isValid, isFalse);
      expect(result.rows[2].isValid, isTrue);
      expect(result.hasErrors, isTrue);
    });

    test('line numbers count blank lines', () {
      final result = parseBulkImportText(
        '\n2026-10-28, bill, 100, ,\n\nbad row',
        now: _today,
      );
      expect(result.rows.map((r) => r.lineNumber), [2, 4]);
    });
  });

  group('parseBulkImportText: line handling', () {
    test('ignores empty lines and tolerates CRLF', () {
      final result = parseBulkImportText(
        '2026-10-28, bill, 5800, ,\r\n\r\n2026-10-26, payment, 2000, Cash,\r\n',
        now: _today,
      );
      expect(result.rows, hasLength(2));
      expect(result.rows.every((r) => r.isValid), isTrue);
    });

    test('empty input parses to no rows', () {
      expect(parseBulkImportText('', now: _today).rows, isEmpty);
      expect(parseBulkImportText('  \n\n ', now: _today).rows, isEmpty);
    });

    test('trims spaces around columns', () {
      final row = parseBulkImportText(
        '  2026-10-28  ,  BILL  ,  5800  ,  ,  spaced note  ',
        now: _today,
      ).rows.single;
      expect(row.isValid, isTrue);
      expect(row.kind, BulkImportKind.bill);
      expect(row.note, 'spaced note');
    });
  });

  group('bulkRowMatchesExisting', () {
    final existingEntries = [
      {
        'amount': 5800,
        'timestamp': '2026-10-28T12:00:00.000',
        'notes': 'Book delivery',
      },
      {
        'amount': 100,
        'timestamp': '2026-10-28 09:30:00',
        'notes': 'Space-stamped',
      },
    ];
    final existingPayments = [
      {
        'amount': 2000,
        'payment_method': 'Cash',
        'timestamp': '2026-10-26T12:00:00.000',
      },
    ];

    BulkImportRow row(String line) =>
        parseBulkImportText(line, now: _today).rows.single;

    test('flags an exact bill match', () {
      expect(
        bulkRowMatchesExisting(
          row: row('2026-10-28, bill, 5800, ,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isTrue,
      );
    });

    test('flags a bill match with a space-separated timestamp', () {
      expect(
        bulkRowMatchesExisting(
          row: row('28-10-2026, bill, 100, ,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isTrue,
      );
    });

    test('flags an exact payment match, method case-insensitive', () {
      expect(
        bulkRowMatchesExisting(
          row: row('2026-10-26, payment, 2000, cash,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isTrue,
      );
    });

    test('no match on different amount, date, or method', () {
      expect(
        bulkRowMatchesExisting(
          row: row('2026-10-28, bill, 5801, ,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isFalse,
      );
      expect(
        bulkRowMatchesExisting(
          row: row('2026-10-27, bill, 5800, ,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isFalse,
      );
      expect(
        bulkRowMatchesExisting(
          row: row('2026-10-26, payment, 2000, JazzCash,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isFalse,
      );
    });

    test('invalid rows never match', () {
      expect(
        bulkRowMatchesExisting(
          row: row('2026-13-40, bill, 5800, ,'),
          existingEntries: existingEntries,
          existingPayments: existingPayments,
        ),
        isFalse,
      );
    });
  });

  group('bulkImportProjection', () {
    test('adds bills, subtracts payments, clamps due at zero', () {
      final rows = parseBulkImportText(
        '2026-10-28, bill, 5800, ,\n'
        '2026-10-26, payment, 2000, Cash,\n'
        '2026-11-16, payment, 3000, Cash,',
        now: _today,
      ).rows;
      final projection = bulkImportProjection(
        totalCost: 68171,
        paidAmount: 55171,
        includedRows: rows,
      );
      expect(projection.billsTotal, 5800);
      expect(projection.paymentsTotal, 5000);
      // 68,171 + 5,800 billed − 55,171 − 5,000 paid = 13,800 due.
      expect(projection.dueAfter, 13800);
    });

    test('due clamps at zero when payments overpay', () {
      final rows = parseBulkImportText(
        '2026-12-02, payment, 999999, Cash,',
        now: _today,
      ).rows;
      final projection = bulkImportProjection(
        totalCost: 1000,
        paidAmount: 0,
        includedRows: rows,
      );
      expect(projection.dueAfter, 0);
    });

    test('error rows are excluded from the projection', () {
      final rows = parseBulkImportText(
        '2026-10-28, bill, 5800, ,\n'
        'bad row',
        now: _today,
      ).rows;
      final projection = bulkImportProjection(
        totalCost: 1000,
        paidAmount: 0,
        includedRows: rows,
      );
      expect(projection.billsTotal, 5800);
    });
  });
}

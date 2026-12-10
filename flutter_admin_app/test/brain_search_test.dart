import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_search.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// Search by words (v2.7.136, step 12): the brain finds any record
/// from words. Fixture day is Wednesday 2026-12-09, so the most
/// recent Tuesday is Dec 8 and "last week" is Dec 3–9. The locked
/// Dec 7 / Dec 8 figures are not touched by a search — it only
/// reads the records, never moves a figure.

final _day = DateTime(2026, 12, 9);

Sale _sale({
  required String id,
  required double total,
  String paymentMethod = 'Cash',
  String timestamp = '2026-12-07T10:00:00',
  List<SaleItem>? items,
  String? customerName,
}) {
  return Sale(
    id: id,
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    customerName: customerName,
    items: items,
  );
}

KhataCashEntry _khata({
  required String customerId,
  required String type,
  required double amount,
  String key = 'k1',
  String timestamp = '2026-12-07T12:00:00',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: 'Cash',
    timestamp: timestamp,
  );
}

PurchaseOrderModel _po({
  required int id,
  required String vendorName,
  double totalCost = 0,
  double paidAmount = 0,
  List<dynamic> items = const [],
  List<dynamic> payments = const [],
  String timestamp = '2026-12-08T09:00:00',
}) {
  return PurchaseOrderModel(
    id: id,
    vendorId: 1,
    vendorName: vendorName,
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'PENDING',
    totalCost: totalCost,
    paidAmount: paidAmount,
    paymentStatus: '',
    timestamp: timestamp,
    items: items,
    payments: payments,
    orderEntries: const [],
  );
}

BrainSearchInput _input({
  List<Sale>? sales,
  List<KhataCashEntry>? khata,
  List<PurchaseOrderModel>? orders,
  List<ExpenseModel>? expenses,
  List<CashMovement>? movements,
  List<DailyCashAdjustment>? adjustments,
}) {
  return BrainSearchInput(
    day: _day,
    sales: sales ?? const [],
    khata: khata ?? const [],
    customerNames: const {'1': 'Jamshad Mamu', '2': 'Shoaib Ries'},
    orders: orders ?? const [],
    expenses: expenses ?? const [],
    movements: movements ?? const [],
    adjustments: adjustments ?? const [],
  );
}

List<BrainSearchResult> _find(String question, BrainSearchInput input) {
  final parsed = brainSearchParse(question, _day);
  expect(parsed, isNotNull, reason: '"$question" should parse as a search');
  return brainSearch(input, parsed!);
}

void main() {
  group('search by words — the brief examples', () {
    test('find the Lays bill from last week returns that sale', () {
      final input = _input(sales: [
        _sale(
          id: 'lays-sale-1',
          total: 500,
          timestamp: '2026-12-07T10:00:00',
          items: [
            SaleItem(
              productId: 1,
              productName: 'Lays Classic',
              quantity: 2,
              price: 250,
            ),
          ],
        ),
        _sale(
          id: 'atta-sale-1',
          total: 5000,
          timestamp: '2026-12-08T10:00:00',
          items: [
            SaleItem(
              productId: 2,
              productName: 'Atta 5kg',
              quantity: 1,
              price: 5000,
            ),
          ],
        ),
      ]);
      final results = _find('find the Lays bill from last week', input);
      expect(results.length, 1);
      expect(results.first.kind, BrainSearchKind.sale);
      expect(results.first.title, 'Lays Classic');
      expect(results.first.detail, contains('7 Dec'));
      expect(results.first.detail, contains('Rs. 500'));
      expect(results.first.target.kind, BrainSearchTargetKind.sale);
      expect(results.first.target.searchText, 'lays-sale-1');
    });

    test("find Jamshad's payments returns his wasool, most recent first", () {
      final input = _input(khata: [
        _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 5000,
          key: 'w1',
          timestamp: '2026-12-08T12:00:00',
        ),
        _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 3000,
          key: 'w2',
          timestamp: '2026-12-06T12:00:00',
        ),
        _khata(
          customerId: '1',
          type: 'LOAN',
          amount: 6000,
          key: 'l1',
          timestamp: '2026-12-08T12:00:00',
        ),
        _khata(
          customerId: '2',
          type: 'PAYMENT',
          amount: 2000,
          key: 'w3',
          timestamp: '2026-12-08T12:00:00',
        ),
      ]);
      final results = _find("find Jamshad's payments", input);
      expect(results.length, 2);
      expect(
        results.map((r) => r.kind).toSet(),
        {BrainSearchKind.khataPayment},
      );
      // Most recent first: Dec 8 before Dec 6.
      expect(results[0].detail, contains('8 Dec'));
      expect(results[0].detail, contains('Rs. 5,000'));
      expect(results[1].detail, contains('6 Dec'));
      // No loan, no other customer's payment.
      expect(
        results.any((r) => r.detail.contains('Rs. 6,000')),
        isFalse,
      );
      expect(
        results.any((r) => r.detail.contains('Rs. 2,000')),
        isFalse,
      );
      expect(results[0].target.kind, BrainSearchTargetKind.khata);
      expect(results[0].target.searchText, 'Jamshad Mamu');
    });

    test('find the 5000 sale on Tuesday returns that sale only', () {
      final input = _input(
        sales: [
          _sale(
            id: 'atta-sale-1',
            total: 5000,
            timestamp: '2026-12-08T10:00:00',
            items: [
              SaleItem(
                productId: 2,
                productName: 'Atta 5kg',
                quantity: 1,
                price: 5000,
              ),
            ],
          ),
          _sale(
            id: 'lays-sale-1',
            total: 500,
            timestamp: '2026-12-07T10:00:00',
            items: [
              SaleItem(
                productId: 1,
                productName: 'Lays Classic',
                quantity: 2,
                price: 250,
              ),
            ],
          ),
        ],
        khata: [
          // Same amount, same day — but a wasool, not a sale. The
          // type word 'sale' keeps it out.
          _khata(
            customerId: '1',
            type: 'PAYMENT',
            amount: 5000,
            key: 'w1',
            timestamp: '2026-12-08T12:00:00',
          ),
        ],
      );
      final results = _find('find the 5000 sale on Tuesday', input);
      expect(results.length, 1);
      expect(results.first.kind, BrainSearchKind.sale);
      expect(results.first.title, 'Atta 5kg');
      expect(results.first.detail, contains('8 Dec'));
    });

    test('where is the Falak order returns that vendor bill', () {
      final input = _input(orders: [
        _po(
          id: 1796484625697,
          vendorName: 'Falak Naz',
          totalCost: 21020,
          paidAmount: 15220,
          items: [
            {'productName': 'Coca-Cola', 'quantity': 10},
          ],
          payments: [
            {
              'amount': 15220,
              'payment_method': 'Cash',
              'timestamp': '2026-12-08T11:00:00',
            },
          ],
        ),
      ]);
      final results = _find('where is the Falak order?', input);
      expect(results.length, 1);
      expect(results.first.kind, BrainSearchKind.vendorOrder);
      expect(results.first.title, 'Falak Naz');
      expect(results.first.detail, contains('8 Dec'));
      expect(results.first.detail, contains('Rs. 21,020'));
      expect(results.first.detail, contains('Rs. 5,800'));
      expect(results.first.target.kind, BrainSearchTargetKind.vendorOrder);
      expect(results.first.target.searchText, '1796484625697');
    });

    test("find Falak's payments returns the vendor payment row", () {
      final input = _input(orders: [
        _po(
          id: 1796484625697,
          vendorName: 'Falak Naz',
          totalCost: 21020,
          paidAmount: 15220,
          payments: [
            {
              'amount': 15220,
              'payment_method': 'Cash',
              'timestamp': '2026-12-08T11:00:00',
            },
          ],
        ),
      ]);
      final results = _find("find Falak's payments", input);
      expect(results.length, 1);
      expect(results.first.kind, BrainSearchKind.vendorPayment);
      expect(results.first.title, 'Falak Naz');
      expect(results.first.detail, contains('Rs. 15,220'));
    });
  });

  group('search by words — the other record kinds', () {
    test('an expense, a payout and a correction are found by name', () {
      final input = _input(
        expenses: [
          ExpenseModel(
            id: 1,
            key: 'e1',
            amount: 7060,
            description: 'Lays Distribution',
            category: 'Vendor',
            loggedBy: '',
            timestamp: '2026-12-05T10:00:00',
            paymentMethod: 'Cash',
          ),
        ],
        movements: [
          CashMovement(
            id: 'm1',
            kind: CashMovementKind.ownerDraw,
            sourcePool: 'cash',
            amount: 200,
            note: 'Mama 10 10 wala',
            timestamp: '2026-12-07T12:00:00',
            cashSource: 'saved',
          ),
        ],
        adjustments: [
          DailyCashAdjustment(
            id: 'a1',
            amount: -3000,
            reason: 'Correction',
            timestamp: '2026-12-05T12:00:00',
          ),
        ],
      );
      final expenses = _find('find the Lays expense', input);
      expect(expenses.length, 1);
      expect(expenses.first.kind, BrainSearchKind.expense);
      expect(expenses.first.detail, contains('Rs. 7,060'));
      expect(expenses.first.target.kind, BrainSearchTargetKind.dailyCash);
      expect(expenses.first.target.day, DateTime(2026, 12, 5));

      final payouts = _find('find the Mama payout', input);
      expect(payouts.length, 1);
      expect(payouts.first.kind, BrainSearchKind.movementPayout);
      expect(payouts.first.detail, contains('Rs. 200'));

      final corrections = _find('find correction', input);
      expect(corrections.length, 1);
      expect(corrections.first.kind, BrainSearchKind.correction);
      expect(corrections.first.detail, contains('-Rs. 3,000'));
    });

    test('a cash sale is found only among cash sales', () {
      final input = _input(sales: [
        _sale(
          id: 'cash-sale',
          total: 500,
          paymentMethod: 'Cash',
          timestamp: '2026-12-09T10:00:00',
          items: [
            SaleItem(
              productId: 1,
              productName: 'Lays Classic',
              quantity: 1,
              price: 500,
            ),
          ],
        ),
        _sale(
          id: 'online-sale',
          total: 500,
          paymentMethod: 'JazzCash',
          timestamp: '2026-12-09T11:00:00',
          items: [
            SaleItem(
              productId: 1,
              productName: 'Lays Classic',
              quantity: 1,
              price: 500,
            ),
          ],
        ),
      ]);
      final results = _find('find the cash Lays sale', input);
      expect(results.length, 1);
      expect(results.first.target.searchText, 'cash-sale');
    });

    test('a PO id is an id, not an amount', () {
      final input = _input(orders: [
        _po(
          id: 1796484625697,
          vendorName: 'Falak Naz',
          totalCost: 21020,
          paidAmount: 0,
        ),
      ]);
      final results = _find('find PO 1796484625697', input);
      expect(results.length, 1);
      expect(results.first.kind, BrainSearchKind.vendorOrder);
    });

    test('an amount with a comma reads as one amount', () {
      final input = _input(sales: [
        _sale(
          id: 'atta-sale-1',
          total: 5000,
          timestamp: '2026-12-08T10:00:00',
          items: [
            SaleItem(
              productId: 2,
              productName: 'Atta 5kg',
              quantity: 1,
              price: 5000,
            ),
          ],
        ),
      ]);
      final results = _find('find the 5,000 sale', input);
      expect(results.length, 1);
      expect(results.first.target.searchText, 'atta-sale-1');
    });
  });

  group('search by words — limits and honesty', () {
    test('at most 5 results, most recent first', () {
      final input = _input(khata: [
        for (var i = 0; i < 6; i++)
          _khata(
            customerId: '1',
            type: 'PAYMENT',
            amount: 1000 + i * 100,
            key: 'w$i',
            timestamp: '2026-12-0${i + 1}T12:00:00',
          ),
      ]);
      final results = _find("find Jamshad's payments", input);
      expect(results.length, 5);
      // Most recent first: Dec 6 (Rs. 1,500) before Dec 5.
      expect(results.first.detail, contains('6 Dec'));
      expect(results.first.detail, contains('Rs. 1,500'));
    });

    test('no match says so plainly, with an empty list', () {
      final input = _input(sales: [
        _sale(
          id: 'lays-sale-1',
          total: 500,
          timestamp: '2026-12-07T10:00:00',
          items: [
            SaleItem(
              productId: 1,
              productName: 'Lays Classic',
              quantity: 2,
              price: 250,
            ),
          ],
        ),
      ]);
      final parsed = brainSearchParse('find the Pepsi bill', _day);
      expect(parsed, isNotNull);
      final results = brainSearch(input, parsed!);
      expect(results, isEmpty);
      expect(
        brainSearchAnswerText(results, parsed),
        contains("couldn't find"),
      );
      expect(brainSearchAnswerText(results, parsed), contains('pepsi'));
    });

    test('a search naming a person never returns another person', () {
      final input = _input(
        khata: [
          _khata(
            customerId: '1',
            type: 'PAYMENT',
            amount: 5000,
            key: 'w1',
            timestamp: '2026-12-08T12:00:00',
          ),
          _khata(
            customerId: '2',
            type: 'PAYMENT',
            amount: 2000,
            key: 'w2',
            timestamp: '2026-12-08T12:00:00',
          ),
        ],
        sales: [
          _sale(
            id: 'shoaib-sale',
            total: 300,
            timestamp: '2026-12-08T10:00:00',
            customerName: 'Shoaib Ries',
            items: [
              SaleItem(
                productId: 3,
                productName: 'Atta 5kg',
                quantity: 1,
                price: 300,
              ),
            ],
          ),
        ],
      );
      final jamshad = _find('find Jamshad', input);
      expect(jamshad.length, 1);
      expect(jamshad.first.title, contains('Jamshad'));
      expect(
        jamshad.any((r) => r.title.contains('Shoaib')),
        isFalse,
      );
      final shoaib = _find('find Shoaib', input);
      expect(shoaib.length, 2);
      expect(shoaib.any((r) => r.title.contains('Jamshad')), isFalse);
    });

    test('a date word keeps out-of-window records', () {
      final input = _input(sales: [
        _sale(
          id: 'yesterday-sale',
          total: 500,
          timestamp: '2026-12-08T10:00:00',
          items: [
            SaleItem(
              productId: 1,
              productName: 'Lays Classic',
              quantity: 1,
              price: 500,
            ),
          ],
        ),
        _sale(
          id: 'old-sale',
          total: 500,
          timestamp: '2026-12-05T10:00:00',
          items: [
            SaleItem(
              productId: 1,
              productName: 'Lays Classic',
              quantity: 1,
              price: 500,
            ),
          ],
        ),
      ]);
      final results = _find('find the Lays sale yesterday', input);
      expect(results.length, 1);
      expect(results.first.target.searchText, 'yesterday-sale');
    });

    test('what is not a search stays not a search', () {
      // A report question has no search verb.
      expect(brainSearchParse('how much did I sell last week?', _day),
          isNull);
      // A balance question is not a search either.
      expect(brainSearchParse('where is the cash?', _day), isNull);
      // A bare verb with nothing to search for.
      expect(brainSearchParse('find', _day), isNull);
      // An entry is not a search — the entry guard must not eat it.
      expect(brainIsSearchQuestion('sold 2 atta for 500 cash'), isFalse);
      expect(brainIsSearchQuestion('find the Lays bill from last week'),
          isTrue);
      expect(brainIsSearchQuestion('find the 5000 sale on Tuesday'),
          isTrue);
    });
  });
}

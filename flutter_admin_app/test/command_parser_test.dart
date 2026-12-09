import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

void main() {
  final parser = CommandParser();
  const customers = [
    NameEntry('c1', 'Jamshad Mamu'),
    NameEntry('c2', 'Zia ur Rehman'),
    NameEntry('c3', 'Ahmed Khan'),
  ];
  const vendors = [
    NameEntry('v1', 'Walls Merchant'),
    NameEntry('v2', 'Nestle Distributor'),
    NameEntry('v3', 'Coca cola falak naz bhai'),
  ];

  test('loan with full name', () {
    final p = parser.parse('jamshad mamu loan 700', customers: customers);
    expect(p.action, CommandAction.khataLoan);
    expect(p.entityName, 'Jamshad Mamu');
    expect(p.amount, 700);
    expect(p.confident, true);
  });

  test('loan keyword after amount-less name, roman urdu', () {
    final p = parser.parse('zia ur rehman udhaar 1500', customers: customers);
    expect(p.action, CommandAction.khataLoan);
    expect(p.entityName, 'Zia ur Rehman');
    expect(p.amount, 1500);
  });

  test('wasool prefix order', () {
    final p = parser.parse('wasool jamshad mamu 700', customers: customers);
    expect(p.action, CommandAction.khataWasool);
    expect(p.entityName, 'Jamshad Mamu');
    expect(p.amount, 700);
  });

  test('wasool suffix order', () {
    final p = parser.parse('ahmed khan wasool 2000', customers: customers);
    expect(p.action, CommandAction.khataWasool);
    expect(p.entityName, 'Ahmed Khan');
  });

  test('fuzzy partial name', () {
    final p = parser.parse('jamshad loan 500', customers: customers);
    expect(p.entityName, 'Jamshad Mamu');
    expect(p.confident, true);
  });

  test('vendor order', () {
    final p = parser.parse('walls merchant order 7000', vendors: vendors);
    expect(p.action, CommandAction.vendorOrder);
    expect(p.entityName, 'Walls Merchant');
    expect(p.amount, 7000);
  });

  test('expense with label', () {
    final p = parser.parse('electricity bill kharcha 2500');
    expect(p.action, CommandAction.expense);
    expect(p.amount, 2500);
    expect(p.confident, true);
  });

  test('amount with comma', () {
    final p = parser.parse('nestle distributor order 12,500', vendors: vendors);
    expect(p.amount, 12500);
  });

  test('unknown person', () {
    final p = parser.parse('some stranger loan 100', customers: customers);
    expect(p.confident, false);
    expect(p.action, CommandAction.unknown);
  });

  test('missing amount', () {
    final p = parser.parse('jamshad mamu loan', customers: customers);
    expect(p.confident, false);
  });

  test('unknown action', () {
    final p = parser.parse('jamshad mamu 700', customers: customers);
    expect(p.action, CommandAction.unknown);
  });

  test('vendor payment basic, default Cash', () {
    final p = parser.parse('falak naz pay 3000',
        customers: customers, vendors: vendors);
    expect(p.action, CommandAction.vendorPayment);
    expect(p.entityName, 'Coca cola falak naz bhai');
    expect(p.amount, 3000);
    expect(p.method, 'Cash');
    expect(p.entryDate, isNull);
    expect(p.confident, true);
  });

  test('vendor payment with trailing method word', () {
    final p = parser.parse('paid coca cola 3000 cash',
        customers: customers, vendors: vendors);
    expect(p.action, CommandAction.vendorPayment);
    expect(p.entityName, 'Coca cola falak naz bhai');
    expect(p.method, 'Cash');
  });

  test('vendor payment cash tomorrow', () {
    final p = parser.parse('pay walls merchant 3000 cash tomorrow',
        vendors: vendors);
    expect(p.action, CommandAction.vendorPayment);
    expect(p.method, 'Cash (Previous Day)');
  });

  test('vendor payment tomorrow alone means Cash (Previous Day)', () {
    final p = parser.parse('pay falak naz 3000 tomorrow', vendors: vendors);
    expect(p.method, 'Cash (Previous Day)');
  });

  test('vendor payment previous day means Cash (Previous Day)', () {
    final p =
        parser.parse('pay falak naz 3000 previous day', vendors: vendors);
    expect(p.method, 'Cash (Previous Day)');
    final q = parser.parse('pay falak naz 3000 cash previous day',
        vendors: vendors);
    expect(q.method, 'Cash (Previous Day)');
  });

  test('yesterday stays a date word: entry dated yesterday, method Cash', () {
    // 'yesterday' is consumed as the entry DATE in step 1 and must NOT
    // also map to the previous-day method — that would shift twice.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final p = parser.parse('pay falak naz 3000 yesterday', vendors: vendors);
    expect(p.method, 'Cash');
    expect(p.entryDate, today.subtract(const Duration(days: 1)));
  });

  test('vendor payment bank transfer', () {
    final p = parser.parse('pay nestle distributor 5000 bank transfer',
        vendors: vendors);
    expect(p.method, 'Bank Transfer');
  });

  test('vendor payment jazzcash and easypaisa', () {
    expect(
        parser.parse('pay nestle 5000 jazzcash', vendors: vendors).method,
        'JazzCash');
    expect(
        parser.parse('pay nestle 5000 easypaisa', vendors: vendors).method,
        'EasyPaisa');
  });

  test('vendor payment cheque', () {
    final p =
        parser.parse('pay nestle 5000 cheque', vendors: vendors);
    expect(p.method, 'Cheque');
  });

  test('vendor payment roman urdu ada', () {
    final p = parser.parse('falak naz ada 3000', vendors: vendors);
    expect(p.action, CommandAction.vendorPayment);
    expect(p.entityName, 'Coca cola falak naz bhai');
  });

  test('vendor payment method word in the middle', () {
    final p =
        parser.parse('pay falak naz cash 3000', vendors: vendors);
    expect(p.action, CommandAction.vendorPayment);
    expect(p.method, 'Cash');
  });

  test('vendor bill when name matches a vendor', () {
    final p = parser.parse('coca cola bill 8520',
        customers: customers, vendors: vendors);
    expect(p.action, CommandAction.vendorBill);
    expect(p.entityName, 'Coca cola falak naz bhai');
    expect(p.amount, 8520);
    expect(p.confident, true);
  });

  test('bill with no vendor match stays an expense', () {
    final p = parser.parse('electricity bill 2500',
        customers: customers, vendors: vendors);
    expect(p.action, CommandAction.expense);
    expect(p.amount, 2500);
    expect(p.confident, true);
  });

  test('bill with empty vendor list stays an expense', () {
    final p = parser.parse('electricity bill 2500');
    expect(p.action, CommandAction.expense);
  });

  test('yesterday books the entry on the previous day', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final p = parser.parse('falak naz pay 3000 yesterday', vendors: vendors);
    expect(p.action, CommandAction.vendorPayment);
    expect(p.entryDate, today.subtract(const Duration(days: 1)));
  });

  test('explicit date DD-MM-YYYY', () {
    final p = parser.parse('falak naz pay 3000 02-12-2026', vendors: vendors);
    expect(p.entryDate, DateTime(2026, 12, 2));
  });

  test('explicit date YYYY-MM-DD', () {
    final p = parser.parse('falak naz pay 3000 2026-12-02', vendors: vendors);
    expect(p.entryDate, DateTime(2026, 12, 2));
  });

  test('future date is refused', () {
    final p = parser.parse('falak naz pay 3000 02-12-2099', vendors: vendors);
    expect(p.action, CommandAction.unknown);
    expect(p.confident, false);
  });

  test('impossible date is refused', () {
    final p = parser.parse('falak naz pay 3000 30-02-2026', vendors: vendors);
    expect(p.action, CommandAction.unknown);
    expect(p.confident, false);
  });

  test('payment received phrase is still wasool, not a vendor payment', () {
    final p = parser.parse('payment received jamshad mamu 700',
        customers: customers, vendors: vendors);
    expect(p.action, CommandAction.khataWasool);
    expect(p.entityName, 'Jamshad Mamu');
  });

  test('customer name with payment word and no vendor match is unknown', () {
    final p = parser.parse('jamshad mamu payment 700',
        customers: customers, vendors: vendors);
    expect(p.action, CommandAction.unknown);
    expect(p.confident, false);
  });

  group('Phase 5 counter shorthand', () {
    test('2.5k means 2500', () {
      final p = parser.parse('jamshad mamu loan 2.5k', customers: customers);
      expect(p.action, CommandAction.khataLoan);
      expect(p.amount, 2500);
      expect(p.entityName, 'Jamshad Mamu');
    });

    test('2k means 2000, uppercase K too', () {
      expect(parser.parse('jamshad loan 2k', customers: customers).amount, 2000);
      expect(parser.parse('jamshad loan 2K', customers: customers).amount, 2000);
    });

    test('500rs means 500', () {
      final p = parser.parse('jamshad mamu loan 500rs', customers: customers);
      expect(p.amount, 500);
      expect(p.entityName, 'Jamshad Mamu');
    });

    test('500/- means 500', () {
      final p = parser.parse('jamshad mamu loan 500/-', customers: customers);
      expect(p.amount, 500);
    });

    test('k suffix with trailing method word still parses', () {
      final p = parser.parse('falak naz pay 2.5k cash',
          customers: customers, vendors: vendors);
      expect(p.action, CommandAction.vendorPayment);
      expect(p.amount, 2500);
      expect(p.method, 'Cash');
    });

    test('k suffix with commas: 1.5k after comma amount', () {
      final p = parser.parse('jamshad loan 1.5k', customers: customers);
      expect(p.amount, 1500);
    });

    test('roman urdu: ko + dena loan phrasing', () {
      final p = parser.parse('jamshad ko 500 dena', customers: customers);
      expect(p.action, CommandAction.khataLoan);
      expect(p.entityName, 'Jamshad Mamu');
      expect(p.amount, 500);
    });

    test('roman urdu: se + wapas wasool phrasing', () {
      final p = parser.parse('jamshad se 500rs wapas', customers: customers);
      expect(p.action, CommandAction.khataWasool);
      expect(p.entityName, 'Jamshad Mamu');
      expect(p.amount, 500);
    });

    test('roman urdu: paisay + hua fillers do not pollute the name', () {
      final p =
          parser.parse('jamshad mamu ko paisay diye 700', customers: customers);
      expect(p.action, CommandAction.khataLoan);
      expect(p.entityName, 'Jamshad Mamu');
      expect(p.amount, 700);
    });

    test('roman urdu: udhaar diya with k amount', () {
      final p = parser.parse('jamshad ko 2.5k udhaar diya', customers: customers);
      expect(p.action, CommandAction.khataLoan);
      expect(p.amount, 2500);
    });

    test('bijli alone is an expense', () {
      final p = parser.parse('bijli 2500', customers: customers);
      expect(p.action, CommandAction.expense);
      expect(p.amount, 2500);
    });

    test('regression: plain amounts and phrasings parse identically', () {
      final loan = parser.parse('jamshad mamu loan 700', customers: customers);
      expect(loan.amount, 700);
      expect(loan.preview, contains('Rs 700'));
      final wasool =
          parser.parse('wasool jamshad mamu 700', customers: customers);
      expect(wasool.action, CommandAction.khataWasool);
      expect(wasool.amount, 700);
      final comma = parser.parse('zia ur rehman udhaar 1,500', customers: customers);
      expect(comma.amount, 1500);
      final bill = parser.parse('coca cola bill 8520',
          customers: customers, vendors: vendors);
      expect(bill.action, CommandAction.vendorBill);
      expect(bill.amount, 8520);
      final expense = parser.parse('electricity bill kharcha 2500',
          customers: customers, vendors: vendors);
      expect(expense.action, CommandAction.expense);
      expect(expense.amount, 2500);
    });

    test('ambiguous input falls through: amount with no action stays unknown', () {
      final p = parser.parse('jamshad mamu 2.5k', customers: customers);
      expect(p.action, CommandAction.unknown);
      expect(p.confident, false);
    });

    test('no amount still unknown, not a mis-parse', () {
      final p = parser.parse('jamshad mamu loan', customers: customers);
      expect(p.action, CommandAction.unknown);
    });
  });
  group('got — v2.7.110, the alive brain', () {
    test('Falak got 5000 → vendor payment', () {
      final p = parser.parse(
        'falak got 5000',
        customers: customers,
        vendors: vendors,
      );
      expect(p.action, CommandAction.vendorPayment);
      expect(p.entityName, 'Coca cola falak naz bhai');
      expect(p.amount, 5000);
      expect(p.method, 'Cash');
      expect(p.confident, true);
    });

    test('Falak got 5000 bank → vendor payment, bank method', () {
      final p = parser.parse(
        'falak got 5000 bank',
        customers: customers,
        vendors: vendors,
      );
      expect(p.action, CommandAction.vendorPayment);
      expect(p.entityName, 'Coca cola falak naz bhai');
      expect(p.amount, 5000);
      expect(p.method, 'Bank Transfer');
      expect(p.confident, true);
    });

    test('Jamshad got 500 → khata loan (a customer who got it)', () {
      final p = parser.parse(
        'jamshad got 500',
        customers: customers,
        vendors: vendors,
      );
      expect(p.action, CommandAction.khataLoan);
      expect(p.entityName, 'Jamshad Mamu');
      expect(p.amount, 500);
      expect(p.confident, true);
    });

    test('got with no match stays unknown, never guessed', () {
      final p = parser.parse(
        'some stranger got 5000',
        customers: customers,
        vendors: vendors,
      );
      expect(p.action, CommandAction.unknown);
      expect(p.confident, false);
    });

    test('got with no name asks who', () {
      final p = parser.parse(
        'got 5000',
        customers: customers,
        vendors: vendors,
      );
      expect(p.action, CommandAction.unknown);
      expect(p.preview, contains('Who is this for'));
    });
  });

  group('wasool channel — v2.7.120, the brain asks Cash or Online', () {
    test('wasool with no channel words carries no method — the card asks', () {
      final p = parser.parse('jamshad wasool 5000', customers: customers);
      expect(p.action, CommandAction.khataWasool);
      expect(p.entityName, 'Jamshad Mamu');
      expect(p.amount, 5000);
      expect(p.method, isNull);
      expect(p.confident, true);
    });

    test('wasool by JazzCash → online channel', () {
      final p = parser.parse(
        'jamshad wasool 5000 by jazzcash',
        customers: customers,
      );
      expect(p.action, CommandAction.khataWasool);
      expect(p.entityName, 'Jamshad Mamu');
      expect(p.method, 'JazzCash');
    });

    test('wasool through EasyPaisa → online channel', () {
      final p = parser.parse(
        'jamshad wasool 5000 through easypaisa',
        customers: customers,
      );
      expect(p.method, 'EasyPaisa');
    });

    test('wasool bank transfer and online → Bank Transfer', () {
      expect(
        parser.parse('jamshad wasool 5000 bank transfer', customers: customers).method,
        'Bank Transfer',
      );
      expect(
        parser.parse('jamshad wasool 5000 online', customers: customers).method,
        'Bank Transfer',
      );
    });

    test('wasool by card → Card, in hand → Cash', () {
      expect(
        parser.parse('jamshad wasool 5000 by card', customers: customers).method,
        'Card',
      );
      expect(
        parser.parse('jamshad wasool 5000 in hand', customers: customers).method,
        'Cash',
      );
      expect(
        parser.parse('jamshad wasool 5000 cash', customers: customers).method,
        'Cash',
      );
    });

    test('wasool channel before the amount still detects', () {
      final p = parser.parse(
        'jamshad wasool by jazzcash 5000',
        customers: customers,
      );
      expect(p.action, CommandAction.khataWasool);
      expect(p.method, 'JazzCash');
    });

    test('previous day is not a wasool channel — method stays null', () {
      final p = parser.parse(
        'jamshad wasool 5000 previous day',
        customers: customers,
      );
      expect(p.action, CommandAction.khataWasool);
      expect(p.method, isNull);
    });

    test('vendor payment by card stays in the six-method canon', () {
      final p = parser.parse(
        'pay nestle 5000 by card',
        customers: customers,
        vendors: vendors,
      );
      expect(p.action, CommandAction.vendorPayment);
      expect(p.method, 'Cash');
    });

    test('vendor payment channel detection is unchanged', () {
      expect(
        parser.parse('pay nestle 5000 jazzcash', vendors: vendors).method,
        'JazzCash',
      );
      expect(
        parser.parse('pay nestle 5000 by bank transfer', vendors: vendors).method,
        'Bank Transfer',
      );
    });

    test('detectWasoolChannel: null when no channel named', () {
      expect(CommandParser.detectWasoolChannel('jamshad wasool 5000'), isNull);
      expect(
        CommandParser.detectWasoolChannel('jamshad wasool 5000 by jazzcash'),
        'JazzCash',
      );
      expect(
        CommandParser.detectWasoolChannel('jamshad wasool 5000 in hand'),
        'Cash',
      );
    });
  });

  group('word-based sales — v2.7.122, step 4', () {
    const products = [
      ProductEntry(1, 'Atta', 600, 20),
      ProductEntry(2, 'Atta 5kg', 650, 15),
      ProductEntry(3, 'Lays Classic', 50, 100),
      ProductEntry(4, 'Lays Masala', 50, 80),
      ProductEntry(5, 'Coca Cola 1.5L', 220, 30),
    ];

    test('sold 2 atta for 500 cash — spoken total, cash', () {
      final p = parser.parse(
        'sold 2 atta for 500 cash',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.confident, true);
      expect(p.saleItems, hasLength(1));
      expect(p.saleItems.first.productName, 'Atta');
      expect(p.saleItems.first.quantity, 2);
      expect(p.saleItems.first.unitPrice, 250);
      expect(p.saleItems.first.priceFromWords, true);
      expect(p.saleItems.first.ambiguous, false);
      expect(p.amount, 500);
      expect(p.method, 'Cash');
    });

    test('sold 3 lays 150 — close rivals stay ambiguous, never guessed',
        () {
      final p = parser.parse(
        'sold 3 lays 150',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.confident, true);
      expect(p.saleItems.first.ambiguous, true);
      expect(p.saleItems.first.candidates.map((e) => e.name),
          contains('Lays Masala'));
      expect(p.candidates, contains('Lays Masala'));
      expect(p.amount, 150);
    });

    test('sold 2 atta — no amount means the catalog price', () {
      final p = parser.parse(
        'sold 2 atta',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.confident, true);
      expect(p.saleItems.first.unitPrice, 600);
      expect(p.saleItems.first.priceFromWords, false);
      expect(p.amount, 1200);
      expect(p.method, isNull);
    });

    test('sold 2 atta 250 each — the amount is per unit', () {
      final p = parser.parse(
        'sold 2 atta 250 each',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.saleItems.first.unitPrice, 250);
      expect(p.saleItems.first.priceFromWords, true);
      expect(p.amount, 500);
    });

    test('sold 2 atta udhaar to jamshad 500 — a sale on credit', () {
      final p = parser.parse(
        'sold 2 atta udhaar to jamshad 500',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.confident, true);
      expect(p.method, 'Khata (Udhaar)');
      expect(p.saleCustomerName, 'Jamshad Mamu');
      expect(p.saleCustomerId, 'c1');
      expect(p.amount, 500);
    });

    test('a credit sale with no customer is refused', () {
      final p = parser.parse(
        'sold 2 atta udhaar 500',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.unknown);
      expect(p.confident, false);
      expect(p.preview, contains('Who is this on credit for'));
    });

    test('a two-word customer name is found among the item words', () {
      final p = parser.parse(
        'sold 2 atta udhaar to jamshad mamu 500',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.confident, true);
      expect(p.saleCustomerName, 'Jamshad Mamu');
      expect(p.saleItems.first.productName, 'Atta');
      expect(p.saleItems.first.quantity, 2);
      expect(p.amount, 500);
    });

    test('sold 2 atta 500 by jazzcash — online channel', () {
      final p = parser.parse(
        'sold 2 atta 500 by jazzcash',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.method, 'JazzCash');
    });

    test('sold 2 atta 500 — no channel named means the card asks', () {
      final p = parser.parse(
        'sold 2 atta 500',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.method, isNull);
      expect(p.confident, true);
    });

    test('an unmatched item is not written', () {
      final p = parser.parse(
        'sold 2 xyz 500',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.unknown);
      expect(p.confident, false);
      expect(p.preview, contains('No match for'));
    });

    test('atta 5kg never reads its 5 as a quantity', () {
      final p = parser.parse(
        'sold 2 atta 5kg 500',
        customers: customers,
        products: products,
      );
      expect(p.action, CommandAction.sale);
      expect(p.saleItems.first.productName, 'Atta 5kg');
      expect(p.saleItems.first.quantity, 2);
      expect(p.amount, 500);
      final q = parser.parse(
        'sold atta 5kg 500',
        customers: customers,
        products: products,
      );
      expect(q.saleItems.first.productName, 'Atta 5kg');
      expect(q.saleItems.first.quantity, 1);
    });

    test('a spoken total that does not divide evenly rounds to the paisa',
        () {
      final p = parser.parse(
        'sold 3 lays classic 500',
        customers: customers,
        products: products,
      );
      expect(p.saleItems.first.unitPrice, 166.67);
      expect(p.amount, 500.01);
    });

    test('a sale with no catalog to match against is refused', () {
      final p = parser.parse('sold 2 atta 500', customers: customers);
      expect(p.action, CommandAction.unknown);
      expect(p.confident, false);
    });
  });

}

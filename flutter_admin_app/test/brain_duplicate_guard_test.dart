/// The brain's duplicate guard (v2.7.139, step 13 of the deep-AI
/// program): a sale or payment that looks like a duplicate warns
/// before Confirm — with the existing record named — and never
/// blocks a genuine repeat.
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_duplicate_guard.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

void main() {
  final today = DateTime(2026, 12, 10);
  final yesterday = DateTime(2026, 12, 9);

  Sale sale({
    required String id,
    required double total,
    required String method,
    required String timestamp,
    required List<SaleItem> items,
    String? customerId,
    String? customerName,
  }) =>
      Sale(
        id: id,
        subtotal: total,
        discount: 0,
        tax: 0,
        total: total,
        paymentMethod: method,
        amountTendered: total,
        changeGiven: 0,
        timestamp: timestamp,
        customerId: customerId,
        customerName: customerName,
        items: items,
      );

  ParsedCommand wasool({
    required double amount,
    String? entityId,
    String? entityName,
    String? method,
    DateTime? entryDate,
  }) =>
      ParsedCommand(
        action: CommandAction.khataWasool,
        entityId: entityId,
        entityName: entityName,
        amount: amount,
        preview: 'Record Rs $amount wasool',
        confident: true,
        method: method,
        entryDate: entryDate,
      );

  ParsedCommand saleCommand({
    required double amount,
    required List<ParsedSaleItem> items,
    String? method,
    String? customerId,
    String? customerName,
    DateTime? entryDate,
  }) =>
      ParsedCommand(
        action: CommandAction.sale,
        amount: amount,
        preview: 'Sell for Rs $amount',
        confident: true,
        method: method,
        saleItems: items,
        saleCustomerId: customerId,
        saleCustomerName: customerName,
        entryDate: entryDate,
      );

  ParsedSaleItem atta(int qty, {bool ambiguous = false}) => ParsedSaleItem(
        productId: 1,
        productName: 'Atta',
        quantity: qty,
        unitPrice: 250,
        priceFromWords: true,
        stock: 20,
        ambiguous: ambiguous,
      );

  BrainDuplicateGuardInput input({
    List<Sale> sales = const [],
    List<KhataCashEntry> khata = const [],
    Map<String, String> customerNames = const {},
    List<PurchaseOrderModel> orders = const [],
    List<ExpenseModel> expenses = const [],
  }) =>
      BrainDuplicateGuardInput(
        day: today,
        sales: sales,
        khata: khata,
        customerNames: customerNames,
        orders: orders,
        expenses: expenses,
      );

  PurchaseOrderModel po({
    required int id,
    required String vendorName,
    required String timestamp,
    List<dynamic> payments = const [],
    List<dynamic> orderEntries = const [],
    double totalCost = 0,
  }) =>
      PurchaseOrderModel(
        id: id,
        vendorId: 7,
        vendorName: vendorName,
        contactPerson: '',
        phone: '',
        email: '',
        notes: '',
        status: 'pending',
        totalCost: totalCost,
        paidAmount: 0,
        paymentStatus: 'unpaid',
        timestamp: timestamp,
        items: const [],
        payments: payments,
        orderEntries: orderEntries,
      );

  group('wasool (khata payment)', () {
    final jamshadWasool = KhataCashEntry(
      customerId: 'c1',
      key: 'k1',
      type: 'PAYMENT',
      amount: 5000,
      paymentMethod: 'Cash',
      timestamp: '2026-12-10T10:00:00.000',
    );
    const names = {'c1': 'Jamshad Mamu'};

    test('the same wasool twice warns, with the record named', () {
      final hit = brainDuplicateGuard(
        input(khata: [jamshadWasool], customerNames: names),
        wasool(amount: 5000, entityId: 'c1', entityName: 'Jamshad Mamu'),
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'khata');
      expect(hit.describe(), contains('5000'));
      expect(hit.describe(), contains('wasool'));
      expect(hit.describe(), contains('10 Dec 2026'));
    });

    test('a different amount stays silent', () {
      expect(
        brainDuplicateGuard(
          input(khata: [jamshadWasool], customerNames: names),
          wasool(amount: 4000, entityId: 'c1', entityName: 'Jamshad Mamu'),
        ),
        isNull,
      );
    });

    test('a different customer stays silent', () {
      expect(
        brainDuplicateGuard(
          input(khata: [jamshadWasool], customerNames: names),
          wasool(amount: 5000, entityId: 'c2', entityName: 'Zia ur Rehman'),
        ),
        isNull,
      );
    });

    test('the same amount to the same customer on another day stays silent', () {
      final old = KhataCashEntry(
        customerId: 'c1',
        key: 'k0',
        type: 'PAYMENT',
        amount: 5000,
        paymentMethod: 'Cash',
        timestamp: '2026-12-09T10:00:00.000',
      );
      expect(
        brainDuplicateGuard(
          input(khata: [old], customerNames: names),
          wasool(amount: 5000, entityId: 'c1', entityName: 'Jamshad Mamu'),
        ),
        isNull,
      );
    });

    test('a loan of the same amount is not a wasool duplicate', () {
      final loan = KhataCashEntry(
        customerId: 'c1',
        key: 'k2',
        type: 'LOAN',
        amount: 5000,
        paymentMethod: 'Cash',
        timestamp: '2026-12-10T10:00:00.000',
      );
      expect(
        brainDuplicateGuard(
          input(khata: [loan], customerNames: names),
          wasool(amount: 5000, entityId: 'c1', entityName: 'Jamshad Mamu'),
        ),
        isNull,
      );
    });

    test('a quick-ledger name matches its own entries, never another customer', () {
      final quick = KhataCashEntry(
        customerId: 'quick_abc',
        key: 'k3',
        type: 'PAYMENT',
        amount: 700,
        paymentMethod: 'Cash',
        timestamp: '2026-12-10T10:00:00.000',
        quickName: 'Sahib Khan',
      );
      expect(
        brainDuplicateGuard(
          input(khata: [quick]),
          wasool(amount: 700, entityName: 'Sahib Khan'),
        ),
        isNotNull,
      );
      expect(
        brainDuplicateGuard(
          input(khata: [quick]),
          wasool(amount: 700, entityName: 'Jamshad Mamu'),
        ),
        isNull,
      );
    });
  });

  group('loan (khata loan)', () {
    test('the same loan twice warns', () {
      final loan = KhataCashEntry(
        customerId: 'c1',
        key: 'k1',
        type: 'LOAN',
        amount: 700,
        paymentMethod: 'Cash',
        timestamp: '2026-12-10T09:00:00.000',
      );
      final hit = brainDuplicateGuard(
        input(khata: [loan], customerNames: const {'c1': 'Jamshad Mamu'}),
        ParsedCommand(
          action: CommandAction.khataLoan,
          entityId: 'c1',
          entityName: 'Jamshad Mamu',
          amount: 700,
          preview: 'Add Rs 700 loan',
          confident: true,
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.describe(), contains('loan (udhaar)'));
    });
  });

  group('sale', () {
    final recorded = sale(
      id: 's1',
      total: 500,
      method: 'Cash',
      timestamp: '2026-12-10T11:00:00.000',
      items: [SaleItem(productId: 1, productName: 'Atta', quantity: 2, price: 250)],
    );

    test('the same sale twice warns, with item, amount and method named', () {
      final hit = brainDuplicateGuard(
        input(sales: [recorded]),
        saleCommand(amount: 500, items: [atta(2)], method: 'Cash'),
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'sale');
      expect(hit.describe(), contains('2 × Atta'));
      expect(hit.describe(), contains('500'));
      expect(hit.describe(), contains('Cash'));
      expect(hit.describe(), contains('10 Dec 2026'));
    });

    test('a different quantity stays silent', () {
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(amount: 750, items: [atta(3)], method: 'Cash'),
        ),
        isNull,
      );
    });

    test('a different total stays silent', () {
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(amount: 600, items: [atta(2)], method: 'Cash'),
        ),
        isNull,
      );
    });

    test('a different day stays silent', () {
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(
            amount: 500,
            items: [atta(2)],
            method: 'Cash',
            entryDate: yesterday,
          ),
        ),
        isNull,
      );
    });

    test('a backdated sale matches the sale from that day', () {
      final oldSale = sale(
        id: 's0',
        total: 500,
        method: 'Cash',
        timestamp: '2026-12-09T11:00:00.000',
        items: [SaleItem(productId: 1, productName: 'Atta', quantity: 2, price: 250)],
      );
      expect(
        brainDuplicateGuard(
          input(sales: [oldSale]),
          saleCommand(
            amount: 500,
            items: [atta(2)],
            method: 'Cash',
            entryDate: yesterday,
          ),
        ),
        isNotNull,
      );
    });

    test('a different method stays silent when the entry names one', () {
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(amount: 500, items: [atta(2)], method: 'JazzCash'),
        ),
        isNull,
      );
    });

    test('no method named matches any method', () {
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(amount: 500, items: [atta(2)]),
        ),
        isNotNull,
      );
    });

    test('a khata sale to a different customer stays silent', () {
      final creditSale = sale(
        id: 's2',
        total: 500,
        method: 'Khata (Udhaar)',
        timestamp: '2026-12-10T11:00:00.000',
        items: [SaleItem(productId: 1, productName: 'Atta', quantity: 2, price: 250)],
        customerId: 'c1',
        customerName: 'Jamshad Mamu',
      );
      expect(
        brainDuplicateGuard(
          input(sales: [creditSale]),
          saleCommand(
            amount: 500,
            items: [atta(2)],
            method: 'Khata (Udhaar)',
            customerId: 'c2',
            customerName: 'Zia ur Rehman',
          ),
        ),
        isNull,
      );
      final hit = brainDuplicateGuard(
        input(sales: [creditSale]),
        saleCommand(
          amount: 500,
          items: [atta(2)],
          method: 'Khata (Udhaar)',
          customerId: 'c1',
          customerName: 'Jamshad Mamu',
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.describe(), contains('Jamshad Mamu'));
    });

    test('a different item stays silent', () {
      final lays = ParsedSaleItem(
        productId: 3,
        productName: 'Lays Classic',
        quantity: 2,
        unitPrice: 250,
        priceFromWords: true,
        stock: 100,
      );
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(amount: 500, items: [lays], method: 'Cash'),
        ),
        isNull,
      );
    });

    test('an ambiguous item never warns — there is nothing to compare it against', () {
      expect(
        brainDuplicateGuard(
          input(sales: [recorded]),
          saleCommand(
            amount: 500,
            items: [atta(2, ambiguous: true)],
            method: 'Cash',
          ),
        ),
        isNull,
      );
    });

    test('a paisa of rounding dust does not hide the duplicate', () {
      final split = sale(
        id: 's3',
        total: 500.01,
        method: 'Cash',
        timestamp: '2026-12-10T11:00:00.000',
        items: [SaleItem(productId: 1, productName: 'Atta', quantity: 3, price: 166.67)],
      );
      expect(
        brainDuplicateGuard(
          input(sales: [split]),
          saleCommand(
            amount: 500,
            items: [
              ParsedSaleItem(
                productId: 1,
                productName: 'Atta',
                quantity: 3,
                unitPrice: 166.67,
                priceFromWords: true,
                stock: 20,
              ),
            ],
            method: 'Cash',
          ),
        ),
        isNotNull,
      );
    });

    test('a sale whose day cannot be read never matches', () {
      final undated = sale(
        id: 's4',
        total: 500,
        method: 'Cash',
        timestamp: 'soon',
        items: [SaleItem(productId: 1, productName: 'Atta', quantity: 2, price: 250)],
      );
      expect(
        brainDuplicateGuard(
          input(sales: [undated]),
          saleCommand(amount: 500, items: [atta(2)], method: 'Cash'),
        ),
        isNull,
      );
    });
  });

  group('vendor payment', () {
    final falak = po(
      id: 18,
      vendorName: 'Falak Naz',
      timestamp: '2026-12-10T09:00:00.000',
      payments: [
        {
          'amount': 3000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-10T12:00:00.000',
        },
      ],
    );

    test('the same payment twice warns, with the PO named', () {
      final hit = brainDuplicateGuard(
        input(orders: [falak]),
        ParsedCommand(
          action: CommandAction.vendorPayment,
          entityId: '7',
          entityName: 'Falak Naz',
          amount: 3000,
          preview: 'Pay Rs 3000 to Falak Naz',
          confident: true,
          method: 'Cash',
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.describe(), contains('PO #18'));
    });

    test('a different method stays silent', () {
      expect(
        brainDuplicateGuard(
          input(orders: [falak]),
          ParsedCommand(
            action: CommandAction.vendorPayment,
            entityId: '7',
            entityName: 'Falak Naz',
            amount: 3000,
            preview: 'Pay Rs 3000 to Falak Naz',
            confident: true,
            method: 'JazzCash',
          ),
        ),
        isNull,
      );
    });

    test('a payment to a different vendor stays silent', () {
      expect(
        brainDuplicateGuard(
          input(orders: [falak]),
          ParsedCommand(
            action: CommandAction.vendorPayment,
            entityId: '9',
            entityName: 'Zia ur Rehman',
            amount: 3000,
            preview: 'Pay Rs 3000 to Zia ur Rehman',
            confident: true,
            method: 'Cash',
          ),
        ),
        isNull,
      );
    });
  });

  group('vendor bill', () {
    test('the same bill twice warns', () {
      final withBill = po(
        id: 18,
        vendorName: 'Falak Naz',
        timestamp: '2026-12-10T09:00:00.000',
        orderEntries: [
          {'amount': 8520, 'timestamp': '2026-12-10T12:00:00.000'},
        ],
      );
      final hit = brainDuplicateGuard(
        input(orders: [withBill]),
        ParsedCommand(
          action: CommandAction.vendorBill,
          entityId: '7',
          entityName: 'Falak Naz',
          amount: 8520,
          preview: 'Add Rs 8520 bill from Falak Naz',
          confident: true,
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'bill');
    });
  });

  group('expense', () {
    final bill = ExpenseModel(
      id: 1,
      amount: 2500,
      description: 'Electricity Bill',
      category: 'Quick entry',
      loggedBy: 'Staff',
      timestamp: '2026-12-10T10:00:00.000',
    );

    test('the same expense twice warns', () {
      final hit = brainDuplicateGuard(
        input(expenses: [bill]),
        ParsedCommand(
          action: CommandAction.expense,
          entityName: 'Electricity Bill',
          amount: 2500,
          preview: 'Rs 2500 expense Electricity Bill',
          confident: true,
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'expense');
    });

    test('a different label stays silent', () {
      expect(
        brainDuplicateGuard(
          input(expenses: [bill]),
          ParsedCommand(
            action: CommandAction.expense,
            entityName: 'Gas Bill',
            amount: 2500,
            preview: 'Rs 2500 expense Gas Bill',
            confident: true,
          ),
        ),
        isNull,
      );
    });
  });

  group('not guarded', () {
    test('a vendor order is a new commitment, never a duplicate', () {
      expect(
        brainDuplicateGuard(
          input(orders: [
            po(id: 18, vendorName: 'Falak Naz', timestamp: '2026-12-10T09:00:00.000'),
          ]),
          ParsedCommand(
            action: CommandAction.vendorOrder,
            entityName: 'Falak Naz',
            entityId: '7',
            amount: 8520,
            preview: 'Order Rs 8520 from Falak Naz',
            confident: true,
          ),
        ),
        isNull,
      );
    });

    test('an unconfident entry never warns', () {
      expect(
        brainDuplicateGuard(
          input(),
          ParsedCommand(
            action: CommandAction.khataWasool,
            amount: 5000,
            preview: 'unsure',
            confident: false,
          ),
        ),
        isNull,
      );
    });

    test('an entry with no amount never warns', () {
      expect(
        brainDuplicateGuard(
          input(),
          ParsedCommand(
            action: CommandAction.khataWasool,
            entityName: 'Jamshad Mamu',
            preview: 'wasool',
            confident: true,
          ),
        ),
        isNull,
      );
    });

    test('no records means no warning', () {
      expect(
        brainDuplicateGuard(
          input(),
          wasool(amount: 5000, entityId: 'c1', entityName: 'Jamshad Mamu'),
        ),
        isNull,
      );
    });
  });
}

/// Quick Entry consults the corrections memory (v2.7.121, step 3
/// of the deep-AI program): the same shared lookup the Ask bar
/// uses — aliases applied before parse, phrase corrections
/// consulted when the parse is not confident, corrections recorded
/// on Confirm. One store (brain_corrections_v1); both paths read
/// and write it, so a correction taught on one applies on the other.
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/brain/brain_entry_parse.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

void main() {
  const vendors = [
    NameEntry('v1', 'Falak Naz'),
    NameEntry('v2', 'Zia ur Rehman'),
  ];
  const customers = [
    NameEntry('c1', 'Jamshad Mamu'),
  ];

  BrainCorrections storeWith(Map<String, String> mem) {
    return BrainCorrections(
      read: (key) async => mem[key],
      write: (key, value) async => mem[key] = value,
    );
  }

  const falakPayment = ParsedCommand(
    action: CommandAction.vendorPayment,
    entityName: 'Falak Naz',
    entityId: 'v1',
    amount: 5000,
    preview: 'Pay Rs 5000 to Falak Naz (Cash)',
    confident: true,
    method: 'Cash',
  );

  group('parseEntryWithCorrections — the shared Ask/Quick Entry lookup',
      () {
    test('an alias taught on the Ask path is applied in Quick Entry',
        () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordAlias(
        wrongName: 'coke wala',
        entityId: 'v1',
        entityName: 'Falak Naz',
      );
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'coke wala got 5000',
        customers: customers,
        vendors: vendors,
        corrections: store,
      );
      expect(p.confident, isTrue);
      expect(p.action, CommandAction.vendorPayment);
      expect(p.entityName, 'Falak Naz');
      expect(p.entityId, 'v1');
      expect(p.amount, 5000);
    });

    test('a stored phrase correction resolves a parse that is not confident',
        () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordPhrase(
        typedText: 'coke wala got 5000',
        finalParsed: falakPayment,
      );
      // The rule parser alone cannot match 'coke wala'.
      final plain = CommandParser().parse(
        'coke wala got 9000',
        customers: customers,
        vendors: vendors,
      );
      expect(plain.confident, isFalse);
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'coke wala got 9000',
        customers: customers,
        vendors: vendors,
        corrections: store,
      );
      expect(p.confident, isTrue);
      expect(p.action, CommandAction.vendorPayment);
      expect(p.entityName, 'Falak Naz');
      expect(p.entityId, 'v1');
      expect(p.amount, 9000);
    });

    test('a correction recorded on Confirm is visible to the next parse',
        () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      // Simulate Quick Entry Confirm: the confirmed interpretation
      // for these words is recorded in the shared store.
      await store.recordPhrase(
        typedText: 'coke wala got 5000',
        finalParsed: falakPayment,
      );
      // The Ask path reads the same store — phraseFor finds it.
      final found = await store.phraseFor('coke wala got 7000');
      expect(found, isNotNull);
      expect(found!.entityName, 'Falak Naz');
      // And Quick Entry's parse applies it too.
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'coke wala got 7000',
        customers: customers,
        vendors: vendors,
        corrections: store,
      );
      expect(p.confident, isTrue);
      expect(p.entityId, 'v1');
      expect(p.amount, 7000);
    });

    test('with no corrections the parse is exactly the rule parse',
        () async {
      final store = storeWith(<String, String>{});
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'falak got 5000',
        customers: customers,
        vendors: vendors,
        corrections: store,
      );
      expect(p.confident, isTrue);
      expect(p.action, CommandAction.vendorPayment);
      expect(p.entityName, 'Falak Naz');
      final unknown = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'some stranger got 5000',
        customers: customers,
        vendors: vendors,
        corrections: store,
      );
      expect(unknown.confident, isFalse);
    });

    test('the lookup never writes — a failing store still parses',
        () async {
      final store = BrainCorrections(
        read: (_) async => null,
        write: (_, __) async => throw Exception('must not write'),
      );
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'falak got 5000',
        customers: customers,
        vendors: vendors,
        corrections: store,
      );
      expect(p.confident, isTrue);
    });
  });

  group('word-based sales consult the corrections memory — v2.7.122',
      () {
    const products = [
      ProductEntry(1, 'Atta', 600, 20),
      ProductEntry(2, 'Lays Classic', 50, 100),
    ];

    test('an item alias taught once applies to the next sale', () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordAlias(
        wrongName: 'aata',
        entityId: '1',
        entityName: 'Atta',
      );
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'sold 2 aata for 500 cash',
        customers: customers,
        vendors: vendors,
        products: products,
        corrections: store,
      );
      expect(p.confident, isTrue);
      expect(p.action, CommandAction.sale);
      expect(p.saleItems.first.productName, 'Atta');
      expect(p.amount, 500);
    });

    test('a corrected khata sale keeps its credit side in the store',
        () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      // The confirmed interpretation for "sold 2 atta udhaar to
      // jamshad" — a khata sale, not a cash one. The customer is
      // stored with the phrase (v2.7.122): without it, a later
      // phrase lookup would re-parse as a cash sale and the credit
      // side would be lost.
      const sale = ParsedCommand(
        action: CommandAction.sale,
        entityName: 'Atta',
        entityId: '1',
        amount: 500,
        preview: 'Sell 2 × Atta for Rs 500 on udhaar to Jamshad Mamu',
        confident: true,
        method: 'Khata (Udhaar)',
        saleItems: [
          ParsedSaleItem(
            productId: 1,
            productName: 'Atta',
            quantity: 2,
            unitPrice: 250,
            priceFromWords: true,
            stock: 20,
          ),
        ],
        saleCustomerId: 'c1',
        saleCustomerName: 'Jamshad Mamu',
      );
      await store.recordPhrase(
        typedText: 'sold 2 atta udhaar to jamshad 500',
        finalParsed: sale,
      );
      // The same words, a different amount: the stored correction
      // is found, still on credit to Jamshad.
      final found = await store.phraseFor('sold 2 atta udhaar to jamshad 700');
      expect(found, isNotNull);
      expect(found!.action, CommandAction.sale);
      expect(found.method, 'Khata (Udhaar)');
      expect(found.saleCustomerName, 'Jamshad Mamu');
      expect(found.saleCustomerId, 'c1');
      // And the shared lookup applies it: the same words parse as
      // a khata sale, not a cash one.
      final p = await parseEntryWithCorrections(
        parser: CommandParser(),
        text: 'sold 2 atta udhaar to jamshad 700',
        customers: customers,
        vendors: vendors,
        products: products,
        corrections: store,
      );
      expect(p.confident, isTrue);
      expect(p.action, CommandAction.sale);
      expect(p.method, 'Khata (Udhaar)');
      expect(p.saleCustomerName, 'Jamshad Mamu');
      expect(p.amount, 700);
    });
  });
}

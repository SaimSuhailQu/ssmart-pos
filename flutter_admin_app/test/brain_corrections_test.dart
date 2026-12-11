/// The brain's corrections memory (v2.7.110, the alive brain): what
/// it learned from being corrected, stored on-device and applied the
/// next time the same words come in.
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

void main() {
  group('phrase key — amount-insensitive', () {
    test('the same words with a different amount share a key', () {
      expect(
        brainCorrectionPhraseKey('Falak got 5000'),
        brainCorrectionPhraseKey('Falak got 6000'),
      );
      expect(brainCorrectionPhraseKey('Falak got 5000'), 'falak got');
    });

    test('punctuation, case and Rs. are stripped', () {
      expect(
        brainCorrectionPhraseKey('Falak, got Rs. 5,000!'),
        'falak got',
      );
    });
  });

  group('amount extraction', () {
    test('a plain number', () {
      expect(brainCorrectionExtractAmount('falak got 5000'), 5000);
    });

    test('a k suffix means thousands', () {
      expect(brainCorrectionExtractAmount('falak got 5k'), 5000);
    });

    test('the last number wins', () {
      expect(
        brainCorrectionExtractAmount('falak 2 got 5000'),
        5000,
      );
    });

    test('no number is null, never zero', () {
      expect(brainCorrectionExtractAmount('falak got'), isNull);
    });
  });

  group('alias application', () {
    test('replaces the wrong name on word boundaries', () {
      expect(
        brainApplyAliases(
          'coke wala got 5000',
          {'coke wala': 'Falak Naz'},
        ),
        'Falak Naz got 5000',
      );
    });

    test('never clips a name that only partly matches', () {
      expect(
        brainApplyAliases('falak got 5000', {'falak naz': 'Falak Naz'}),
        'falak got 5000',
      );
    });

    test('no aliases leaves the text alone', () {
      expect(brainApplyAliases('falak got 5000', {}), 'falak got 5000');
    });
  });

  group('BrainCorrections store — in-memory storage', () {
    BrainCorrections storeWith(Map<String, String> mem) {
      return BrainCorrections(
        read: (key) async => mem[key],
        write: (key, value) async => mem[key] = value,
      );
    }

    const confirmed = ParsedCommand(
      action: CommandAction.vendorPayment,
      entityName: 'Falak Naz',
      entityId: 'v1',
      amount: 5000,
      preview: 'Pay Rs 5000 to Falak Naz (Cash)',
      confident: true,
      method: 'Cash',
    );

    test('recordPhrase + phraseFor round-trips, amount-insensitive', () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordPhrase(
        typedText: 'coke wala got 5000',
        finalParsed: confirmed,
      );
      final found = await store.phraseFor('coke wala got 9000');
      expect(found, isNotNull);
      expect(found!.action, CommandAction.vendorPayment);
      expect(found.entityName, 'Falak Naz');
      expect(found.entityId, 'v1');
      expect(found.method, 'Cash');
    });

    test('recordPhrase skips entries with no entity', () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordPhrase(
        typedText: 'electricity kharcha 2500',
        finalParsed: const ParsedCommand(
          action: CommandAction.expense,
          entityName: 'electricity',
          amount: 2500,
          preview: 'Record Rs 2500 spent on electricity (Cash)',
          confident: true,
        ),
      );
      expect(await store.phraseFor('electricity kharcha 2500'), isNull);
    });

    test('recordAlias + aliases round-trips and rewrites the words', () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordAlias(
        wrongName: 'coke wala',
        entityId: 'v1',
        entityName: 'Falak Naz',
      );
      final aliases = await store.aliases();
      expect(aliases['coke wala'], 'Falak Naz');
      expect(
        brainApplyAliases('coke wala got 5000', aliases),
        'Falak Naz got 5000',
      );
    });

    test('seeded aliases are present before anything is learned', () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      final aliases = await store.aliases();
      // "mamu" is the user's own word for his maternal uncle Jamshad
      // Mamu — seeded in code, never invented.
      expect(aliases['mamu'], 'Jamshad Mamu');
    });

    test('a stored alias overrides the seed on key collision', () async {
      final mem = <String, String>{};
      final store = storeWith(mem);
      await store.recordAlias(
        wrongName: 'mamu',
        entityId: 'x',
        entityName: 'Someone Else',
      );
      expect((await store.aliases())['mamu'], 'Someone Else');
    });

    test('a broken store fails open — the brain just does not learn', () async {
      final store = BrainCorrections(
        read: (_) async => throw Exception('boom'),
        write: (_, __) async {},
      );
      expect(await store.phraseFor('falak got 5000'), isNull);
      // The seeded aliases ride in code, not in the store, so they
      // still apply when the store itself is broken — only learned
      // aliases are lost.
      expect(await store.aliases(), khataSeedAliases);
      await store.recordPhrase(typedText: 'falak got 5000', finalParsed: confirmed);
    });
  });
}

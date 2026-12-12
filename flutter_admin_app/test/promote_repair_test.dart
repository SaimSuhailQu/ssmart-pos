import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';

Map<String, dynamic> _entry({
  required String key,
  required double amount,
  required String type,
}) =>
    {
      'id': key,
      'sync_id': key,
      'amount': amount,
      'type': type,
      'timestamp': '2026-12-11T10:00:00',
      'customer_id': 'quick_x',
      'payment_method': 'Cash',
    };

void main() {
  group('promoteDisasterVictims', () {
    test('the registry holds exactly the four 2026-12-11 victims', () {
      expect(promoteDisasterVictims.length, 4);
      expect(
        promoteDisasterVictims.map((v) => v.displayName).toList(),
        ['Waleed', 'Naji', 'Ramzan', 'Imam'],
      );
      expect(
        promoteDisasterVictims.map((v) => v.newKey).toList(),
        [
          '1797010244990',
          '1797010256957',
          '1797010264433',
          '1797010275649',
        ],
      );
      expect(
        promoteDisasterVictims.map((v) => v.quickKey).toList(),
        [
          'quick_704a6fc80be18f0b',
          'quick_c4b1b9ba8e592865',
          'quick_148fbf0bcf2415a0',
          'quick_ee17a1c576987969',
        ],
      );
    });
  });

  group('isJunkTombstoneKey', () {
    test('customer keys are junk', () {
      expect(isJunkTombstoneKey('quick_34061d6a166e5e94'), isTrue);
      expect(isJunkTombstoneKey('1797010244990'), isTrue);
      expect(isJunkTombstoneKey('2'), isTrue);
    });

    test('entry keys are never junk', () {
      expect(isJunkTombstoneKey('khata_1796878989029_1796878990402'), isFalse);
      expect(isJunkTombstoneKey('khata_sale_1796878989029_1796878990402'),
          isFalse);
      expect(isJunkTombstoneKey(''), isFalse);
    });
  });

  group('buildPromoteRepairPlan', () {
    test('classifies garbage, junk tombstones, and kept entries', () {
      const victim = PromoteVictim(
        newKey: '1797010264433',
        quickKey: 'quick_148fbf0bcf2415a0',
        displayName: 'Ramzan',
      );
      // As the bad promote left it: two nested whole ledgers plus one
      // real entry added after the promote.
      final ledger = {
        'quick_34061d6a166e5e94': {
          'khata_1796149293403_5667': _entry(
            key: 'khata_1796149293403_5667',
            amount: 380,
            type: 'LOAN',
          ),
        },
        '1788531578929': {
          'khata_1788531592266_5782': _entry(
            key: 'khata_1788531592266_5782',
            amount: 60,
            type: 'LOAN',
          ),
        },
        'khata_1797010300000_1234': _entry(
          key: 'khata_1797010300000_1234',
          amount: 70,
          type: 'LOAN',
        ),
      };
      final tombs = {
        '1797010244990', // customer key: junk
        'quick_34061d6a166e5e94', // customer key: junk
        'khata_1796878989029_1796878990402', // real entry tombstone: keep
      };
      final plan = buildPromoteRepairPlan(
        victim: victim,
        ledgerSnapshot: ledger,
        tombstoneKeys: tombs,
        storedBalance: 0,
      );
      expect(plan.garbageChildKeys,
          ['1788531578929', 'quick_34061d6a166e5e94']);
      expect(plan.junkTombstoneKeys,
          ['1797010244990', 'quick_34061d6a166e5e94']);
      expect(plan.keptEntryKeys, ['khata_1797010300000_1234']);
      expect(plan.keptBalance, 70.0);
      expect(plan.isSafeToExecute, isTrue);
      expect(plan.hasWork, isTrue);
    });

    test('a clean ledger plans no work', () {      const victim = PromoteVictim(
        newKey: '1797010264433',
        quickKey: 'quick_148fbf0bcf2415a0',
        displayName: 'Ramzan',
      );
      final plan = buildPromoteRepairPlan(
        victim: victim,
        ledgerSnapshot: {
          'khata_1797010300000_1234': _entry(
            key: 'khata_1797010300000_1234',
            amount: 70,
            type: 'LOAN',
          ),
        },
        tombstoneKeys: {'khata_1796878989029_1796878990402'},
      );
      expect(plan.hasWork, isFalse);
      expect(plan.isSafeToExecute, isTrue);
      expect(plan.keptBalance, 70.0);
    });

    test('an unclassifiable row makes the plan unsafe to execute', () {
      const victim = PromoteVictim(
        newKey: '1797010264433',
        quickKey: 'quick_148fbf0bcf2415a0',
        displayName: 'Ramzan',
      );
      final plan = buildPromoteRepairPlan(
        victim: victim,
        ledgerSnapshot: {
          'quick_34061d6a166e5e94': {
            'khata_1796149293403_5667': _entry(
              key: 'khata_1796149293403_5667',
              amount: 380,
              type: 'LOAN',
            ),
          },
          'mystery_row': {'foo': 'bar'},
        },
        tombstoneKeys: <String>{},
      );
      expect(plan.garbageChildKeys, ['quick_34061d6a166e5e94']);
      expect(plan.unclassifiableChildKeys, ['mystery_row']);
      expect(plan.isSafeToExecute, isFalse);
    });
  });

  group('isLedgerShapedChild recursion (v2.7.176)', () {
    test('a double-nested copy is garbage, not unclassifiable', () {
      // Ramzan's live 2026-12-12 blocker, verbatim shape: child
      // '1797010256957' (Naji's new key) holds whole ledgers, whose
      // children are entries — a copy of a copy.
      const victim = PromoteVictim(
        newKey: '1797010264433',
        quickKey: 'quick_148fbf0bcf2415a0',
        displayName: 'Ramzan',
      );
      final plan = buildPromoteRepairPlan(
        victim: victim,
        ledgerSnapshot: {
          '1797010256957': {
            '2': {
              'khata_1789026260720_6971': _entry(
                key: 'khata_1789026260720_6971',
                amount: 10,
                type: 'LOAN',
              ),
            },
            '1788531578929': {
              'khata_1788531592266_5782': _entry(
                key: 'khata_1788531592266_5782',
                amount: 60,
                type: 'LOAN',
              ),
            },
          },
        },
        tombstoneKeys: <String>{},
      );
      expect(plan.garbageChildKeys, ['1797010256957']);
      expect(plan.unclassifiableChildKeys, isEmpty);
      expect(plan.isSafeToExecute, isTrue);
    });

    test('a triple-nested copy is garbage', () {
      expect(
        isLedgerShapedChild('1797010256957', {
          'outer': {
            'middle': {
              'khata_1789026260720_6971': _entry(
                key: 'khata_1789026260720_6971',
                amount: 10,
                type: 'LOAN',
              ),
            },
          },
        }),
        isTrue,
      );
    });

    test('a nest of maps with no entry anywhere stays unclassifiable',
        () {
      const victim = PromoteVictim(
        newKey: '1797010264433',
        quickKey: 'quick_148fbf0bcf2415a0',
        displayName: 'Ramzan',
      );
      final plan = buildPromoteRepairPlan(
        victim: victim,
        ledgerSnapshot: {
          'weird': {
            'deeper': {'foo': 'bar'},
          },
        },
        tombstoneKeys: <String>{},
      );
      expect(plan.garbageChildKeys, isEmpty);
      expect(plan.unclassifiableChildKeys, ['weird']);
      expect(plan.isSafeToExecute, isFalse);
    });

    test('a nest deeper than the bound stays unclassifiable', () {
      // 20 levels of maps, an entry at the very bottom: the bound
      // stops the recursion, so the guard refuses rather than
      // trusting a shape it cannot see through.
      dynamic deep = {
        'khata_1789026260720_6971': _entry(
          key: 'khata_1789026260720_6971',
          amount: 10,
          type: 'LOAN',
        ),
      };
      for (var i = 0; i < 20; i++) {
        deep = {'level$i': deep};
      }
      expect(isLedgerShapedChild('nested', deep), isFalse);
    });

    test('an entry-shaped node is never ledger-shaped', () {
      expect(
        isLedgerShapedChild(
          'khata_1797010300000_1234',
          _entry(
            key: 'khata_1797010300000_1234',
            amount: 70,
            type: 'LOAN',
          ),
        ),
        isFalse,
      );
    });
  });

  group('repair verify matchers', () {
    test('repairGarbageGone accepts a null node and a clean node', () {
      expect(repairGarbageGone(null, ['quick_x']), isTrue);
      expect(
        repairGarbageGone({'khata_a': {'amount': 1}}, ['quick_x']),
        isTrue,
      );
      expect(
        repairGarbageGone({'quick_x': {'a': 1}}, ['quick_x']),
        isFalse,
      );
      expect(repairGarbageGone('not-a-map', ['quick_x']), isFalse);
    });

    test('repairJunkTombstonesGone accepts a null node and a clean node',
        () {
      expect(repairJunkTombstonesGone(null, ['1797010244990']), isTrue);
      expect(
        repairJunkTombstonesGone(
          {'khata_1796878989029_1796878990402': true},
          ['1797010244990'],
        ),
        isTrue,
      );
      expect(
        repairJunkTombstonesGone(
          {'1797010244990': true},
          ['1797010244990'],
        ),
        isFalse,
      );
    });
  });
}

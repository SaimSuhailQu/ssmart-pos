import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_bill_photo.dart';
import 'package:ssmart_pos_admin/core/commands/command_execution.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

/// The brain-bill entry id (v2.7.159, production-readiness batch 4):
/// the Ask sheet carries the bill's merge entry id across Confirm
/// taps, so a manual double-Confirm can never add the same bill
/// twice. Before this, the executor passed no id, so every Confirm
/// minted a fresh `DateTime.now().millisecondsSinceEpoch` and the
/// merge path's skip-if-recorded guard never saw the same id twice
/// — the v2.7.140 duplicate guard warned on the card first, but the
/// write itself had no defence.
///
/// The id is minted once when the entry is born (the photo read, or
/// the typed parse), carried across every rebuild, and passed
/// through by the executor; the service-side merge guard (v2.7.157)
/// does the rest.

class _CapturingFirebaseService implements FirebaseService {
  final List<int?> entryIds = [];

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> saveVendorPurchaseOrder({
    String? id,
    int? vendorId,
    required String vendorName,
    String? contactPerson,
    String? phone,
    String? email,
    required double totalAmount,
    required double paidAmount,
    String? status,
    required String paymentStatus,
    String? notes,
    String? billUrl,
    List<dynamic>? items,
    List<dynamic>? payments,
    List<dynamic>? orderEntries,
    DateTime? entryDate,
    int? entryId,
    DateTime? createdAt,
  }) async {
    entryIds.add(entryId);
  }
}

Future<bool> _execute(
  _CapturingFirebaseService svc,
  ParsedCommand parsed,
) =>
    executeParsedCommand(
      svc: svc,
      parsed: parsed,
      cashSource: CashSource.today,
      paymentMethod: 'Cash',
      vendorMethod: 'Cash',
      expenseMethod: 'Cash',
      entryDate: DateTime.now(),
      rawText: 'bill',
      confirmPile: ({required double amount, required double pile}) async =>
          true,
    );

BillPhotoRead _read() => const BillPhotoRead(
      vendorName: 'Falak Naz',
      vendorUncertain: false,
      billDate: null,
      lines: [
        BillPhotoLine(name: 'Coca-Cola 1.5L', quantity: 12, amount: 8520),
        BillPhotoLine(name: 'Sprite 1L', quantity: 6, amount: 1980),
      ],
      total: 10500,
      totalUncertain: false,
      totalFromLines: false,
    );

void main() {
  const vendors = [NameEntry('v1', 'Falak Naz')];

  group('billEntryId is minted once, at birth', () {
    test('a photographed bill carries a merge entry id', () {
      final cmd = billPhotoToParsedCommand(
        _read(),
        vendors,
        photoDataUrl: 'data:image/jpeg;base64,AAA',
      );
      expect(cmd.action, CommandAction.vendorOrder);
      expect(cmd.billEntryId, isNotNull);
    });

    test('a typed bill carries a merge entry id', () {
      final p = CommandParser()
          .parse('falak naz order 10500', vendors: vendors);
      expect(p.action, CommandAction.vendorOrder);
      expect(p.billEntryId, isNotNull);
    });

    test('other actions carry no bill entry id', () {
      final p = CommandParser().parse(
        'jamshad mamu loan 700',
        customers: const [NameEntry('c1', 'Jamshad Mamu')],
      );
      expect(p.action, CommandAction.khataLoan);
      expect(p.billEntryId, isNull);
    });
  });

  group('billEntryId survives every card rebuild', () {
    test('copyWith, withMethod and the bill rebuilders keep the same id',
        () {
      final cmd = billPhotoToParsedCommand(
        _read(),
        vendors,
        photoDataUrl: 'data:image/jpeg;base64,AAA',
      );
      final id = cmd.billEntryId;
      expect(cmd.copyWith(amount: 10600).billEntryId, id);
      expect(cmd.withMethod('Cash').billEntryId, id);
      expect(
        cmd.withBillVendor(const NameEntry('v1', 'Falak Naz')).billEntryId,
        id,
      );
      expect(cmd.withBillNewVendor().billEntryId, id);
      expect(cmd.withBillTotalFromLines(true).billEntryId, id);
    });
  });

  group('a double-Confirm reuses the same merge entry id', () {
    test('photographed bill: two Confirms pass the same id', () async {
      final svc = _CapturingFirebaseService();
      final cmd = billPhotoToParsedCommand(
        _read(),
        vendors,
        photoDataUrl: 'data:image/jpeg;base64,AAA',
      );
      expect(await _execute(svc, cmd), isTrue);
      expect(await _execute(svc, cmd), isTrue);
      expect(svc.entryIds, hasLength(2));
      expect(svc.entryIds[0], isNotNull);
      expect(svc.entryIds[1], svc.entryIds[0]);
    });

    test('typed bill: two Confirms pass the same id', () async {
      final svc = _CapturingFirebaseService();
      final parsed = CommandParser()
          .parse('falak naz order 10500', vendors: vendors);
      expect(await _execute(svc, parsed), isTrue);
      expect(await _execute(svc, parsed), isTrue);
      expect(svc.entryIds, hasLength(2));
      expect(svc.entryIds[0], isNotNull);
      expect(svc.entryIds[1], svc.entryIds[0]);
    });

    test('legacy command without an id passes null (service mints per call)',
        () async {
      final svc = _CapturingFirebaseService();
      const legacy = ParsedCommand(
        action: CommandAction.vendorOrder,
        entityName: 'Falak Naz',
        entityId: 'v1',
        amount: 10500,
        preview: 'Add a bill',
        confident: true,
      );
      expect(await _execute(svc, legacy), isTrue);
      expect(await _execute(svc, legacy), isTrue);
      expect(svc.entryIds, [null, null]);
    });
  });
}

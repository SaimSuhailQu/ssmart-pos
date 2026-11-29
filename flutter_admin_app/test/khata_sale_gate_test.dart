import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';

void main() {
  group('isKhataPaymentMethod', () {
    test('matches the Khata method spellings', () {
      expect(isKhataPaymentMethod('Khata (Udhaar)'), isTrue);
      expect(isKhataPaymentMethod('khata'), isTrue);
      expect(isKhataPaymentMethod('Udhaar'), isTrue);
      expect(isKhataPaymentMethod('Give Loan (Udhaar)'), isTrue);
      expect(isKhataPaymentMethod('LOAN'), isTrue);
    });

    test('rejects cash and electronic methods', () {
      expect(isKhataPaymentMethod('Cash'), isFalse);
      expect(isKhataPaymentMethod('Card'), isFalse);
      expect(isKhataPaymentMethod('JazzCash'), isFalse);
      expect(isKhataPaymentMethod('EasyPaisa'), isFalse);
      expect(isKhataPaymentMethod('Bank Transfer'), isFalse);
      expect(isKhataPaymentMethod(''), isFalse);
    });
  });
}

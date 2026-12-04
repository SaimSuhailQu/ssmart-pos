import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/currency_formatter.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';

/// Phase 1 currency rule (mirrored on the desktop in src/core/format.ts):
/// whole rupees render with no trailing ".00", decimals appear only
/// when fractional paisa are non-zero, and a negative amount puts the
/// minus BEFORE the symbol ("-Rs. 4,650", never "Rs. -4,650").
void main() {
  group('AppDateUtils.formatCurrency', () {
    test('whole rupees drop the trailing .00', () {
      expect(AppDateUtils.formatCurrency(12900), 'Rs. 12,900');
      expect(AppDateUtils.formatCurrency(12900.0), 'Rs. 12,900');
      expect(AppDateUtils.formatCurrency(1000000), 'Rs. 1,000,000');
      expect(AppDateUtils.formatCurrency(999), 'Rs. 999');
    });

    test('zero renders without decimals', () {
      expect(AppDateUtils.formatCurrency(0), 'Rs. 0');
      expect(AppDateUtils.formatCurrency(0.0), 'Rs. 0');
    });

    test('fractional paisa keep two decimals', () {
      expect(AppDateUtils.formatCurrency(1234.56), 'Rs. 1,234.56');
      expect(AppDateUtils.formatCurrency(1234.50), 'Rs. 1,234.50');
      expect(AppDateUtils.formatCurrency(0.5), 'Rs. 0.50');
      expect(AppDateUtils.formatCurrency(99.99), 'Rs. 99.99');
    });

    test('sub-paisa amounts round to whole rupees', () {
      expect(AppDateUtils.formatCurrency(10.004), 'Rs. 10');
      expect(AppDateUtils.formatCurrency(10.006), 'Rs. 10.01');
    });

    test('minus goes before the symbol, never after it', () {
      expect(AppDateUtils.formatCurrency(-4650), '-Rs. 4,650');
      expect(AppDateUtils.formatCurrency(-130), '-Rs. 130');
      expect(AppDateUtils.formatCurrency(-130.25), '-Rs. 130.25');
      expect(AppDateUtils.formatCurrency(-0.5), '-Rs. 0.50');
    });

    test('a tiny negative that rounds to zero shows no minus', () {
      expect(AppDateUtils.formatCurrency(-0.001), 'Rs. 0');
    });

    test('custom symbols keep the same sign and decimal rules', () {
      expect(
        AppDateUtils.formatCurrency(12900, symbol: 'PKR'),
        'PKR 12,900',
      );
      expect(
        AppDateUtils.formatCurrency(-4650, symbol: 'PKR'),
        '-PKR 4,650',
      );
      expect(
        AppDateUtils.formatCurrency(1234.56, symbol: 'PKR'),
        'PKR 1,234.56',
      );
    });

    test('non-finite amounts settle to zero, never NaN on screen', () {
      expect(AppDateUtils.formatCurrency(double.nan), 'Rs. 0');
      expect(
        AppDateUtils.formatCurrency(double.infinity),
        'Rs. 0',
      );
    });
  });

  group('AppDateUtils.formatAmount', () {
    test('number half: whole rupees, fractional paisa, sign on the number', () {
      expect(AppDateUtils.formatAmount(12900), '12,900');
      expect(AppDateUtils.formatAmount(0), '0');
      expect(AppDateUtils.formatAmount(1234.56), '1,234.56');
      expect(AppDateUtils.formatAmount(1234.50), '1,234.50');
      expect(AppDateUtils.formatAmount(-4650), '-4,650');
      expect(AppDateUtils.formatAmount(-130.25), '-130.25');
    });
  });

  group('CurrencyFormatter delegation', () {
    test('keeps the same rules through the alias surface', () {
      expect(CurrencyFormatter.formatCurrency(12900), 'Rs. 12,900');
      expect(
        CurrencyFormatter.formatCurrency(1234.56),
        'Rs. 1,234.56',
      );
      expect(CurrencyFormatter.formatCurrency(-4650), '-Rs. 4,650');
      expect(
        CurrencyFormatter.formatCurrency(12900, symbol: 'PKR'),
        'PKR 12,900',
      );
      expect(CurrencyFormatter.formatAmount(12900), '12,900');
      expect(CurrencyFormatter.formatAmount(-4650), '-4,650');
    });
  });
}

import 'package:intl/intl.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';

/// Utility class for currency and number formatting.
///
/// This is an alias surface over [AppDateUtils], the app's ONE money
/// formatter — both default to "Rs. 1,234" (Rs. symbol, thousands
/// separators, decimals only when fractional paisa are non-zero;
/// the minus sign goes before the symbol: "-Rs. 4,650"). New code
/// should call [AppDateUtils] directly; this class stays so the
/// existing call sites keep working.
class CurrencyFormatter {
  /// Format currency amount with symbol.
  /// Example: "Rs. 1,234", "Rs. 1,234.56", "-Rs. 4,650"
  static String formatCurrency(double amount, {String symbol = 'Rs.'}) {
    return AppDateUtils.formatCurrency(amount, symbol: symbol);
  }

  /// The number half of [formatCurrency], for hero cards that render
  /// the symbol in its own smaller Text: "1,234" or "1,234.56".
  static String formatAmount(double amount) {
    return AppDateUtils.formatAmount(amount);
  }

  /// Format date time
  static String formatDateTime(dynamic dateTime) {
    try {
      if (dateTime is DateTime) {
        final formatter = DateFormat('MMM dd, yyyy \'at\' h:mm a');
        return formatter.format(dateTime);
      } else if (dateTime is String) {
        final parsed = DateTime.parse(dateTime);
        final formatter = DateFormat('MMM dd, yyyy \'at\' h:mm a');
        return formatter.format(parsed);
      }
      return dateTime.toString();
    } catch (_) {
      return dateTime.toString();
    }
  }

  /// Format number with commas
  /// Example: "1,234"
  static String formatNumber(int number) {
    final formatter = NumberFormat('#,###');
    return formatter.format(number);
  }
}

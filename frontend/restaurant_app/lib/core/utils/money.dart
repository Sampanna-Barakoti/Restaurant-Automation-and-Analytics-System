import 'package:intl/intl.dart';

/// Money is held as integer paisa (1 NPR = 100 paisa) so client totals are exact.
/// The backend always recomputes amounts; client values are for display only.
class Money {
  static final _format = NumberFormat.currency(locale: 'en_IN', symbol: 'Rs. ', decimalDigits: 2);

  /// Parses an API decimal string such as "150.50" (or "-12.30") without going through floating point.
  static int parsePaisa(String value) {
    final v = value.trim();
    if (v.startsWith('-')) return -parsePaisa(v.substring(1));
    final parts = v.split('.');
    final frac = parts.length > 1 ? '${parts[1]}00'.substring(0, 2) : '00';
    return int.parse(parts[0]) * 100 + int.parse(frac);
  }

  /// "150.5" -> 15050; returns null if not a valid non-negative amount with up to 2 decimals.
  static int? tryParseInput(String input) {
    final v = input.trim();
    if (!RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(v)) return null;
    return parsePaisa(v);
  }

  /// Decimal string for the API, e.g. 15050 -> "150.50".
  static String toApi(int paisa) => '${paisa ~/ 100}.${(paisa % 100).toString().padLeft(2, '0')}';

  static String format(int paisa) => _format.format(paisa / 100);
}

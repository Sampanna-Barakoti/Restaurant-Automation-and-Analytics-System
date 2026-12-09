/// Quantities arrive as fixed 3-decimal strings ("20.000"). Display them without trailing zeros.
String formatQty(String value) {
  if (!value.contains('.')) return value;
  final trimmed = value.replaceFirst(RegExp(r'0+$'), '');
  return trimmed.endsWith('.') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
}

/// Valid positive quantity with up to 3 decimals (matches the backend NUMERIC(14,3)).
bool isValidQty(String input, {bool allowZero = false}) {
  final v = input.trim();
  if (!RegExp(r'^\d{1,11}(\.\d{1,3})?$').hasMatch(v)) return false;
  return allowZero || double.parse(v) > 0;
}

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

/// Cost per base unit ("0.6000" per g) shown the way people buy: "Rs. 600.00 per kg".
/// Display only; amounts are computed on the server.
String unitCostLabel(String costPerBase, String baseUnit) {
  final c = double.parse(costPerBase);
  final (scale, unit) = switch (baseUnit) {
    'g' => (1000, 'kg'),
    'ml' => (1000, 'l'),
    _ => (1, baseUnit),
  };
  return 'Rs. ${(c * scale).toStringAsFixed(2)} per $unit';
}

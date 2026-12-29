/// How unit IDs are displayed unless an MDC1200 override applies.
enum UnitIdFormat { decimal, hex }

/// Decimal unit ID display: no padding, sign only for a negative value.
String formatUnitIdDecimal(int unit) => unit.toString();

/// Uppercase `0x`-prefixed HEX display with no fixed width.
String formatUnitIdHex(int unit) {
  if (unit < 0) {
    return '-0x${(-unit).toRadixString(16).toUpperCase()}';
  }
  return '0x${unit.toRadixString(16).toUpperCase()}';
}

/// Formats a unit ID for display.
///
/// MDC1200 units always use uppercase prefixed HEX, even when the column is
/// set to decimal. This is display only; search always understands both forms.
String formatUnitId(
  int unit, {
  UnitIdFormat format = UnitIdFormat.decimal,
  bool isMdc = false,
}) {
  if (format == UnitIdFormat.hex || isMdc) {
    return formatUnitIdHex(unit);
  }
  return formatUnitIdDecimal(unit);
}

/// Formats a Unix-seconds last-heard time for the All Units table.
String formatLastHeardSeconds(int? seconds) {
  if (seconds == null) {
    return '—';
  }
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)} UTC';
}

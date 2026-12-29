import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/unit_format.dart';

void main() {
  group('unit ID formatting', () {
    test('decimal has no padding', () {
      expect(formatUnitIdDecimal(0), '0');
      expect(formatUnitIdDecimal(291), '291');
      expect(formatUnitIdDecimal(4003), '4003');
    });

    test('hex is uppercase, prefixed and has no fixed width', () {
      expect(formatUnitIdHex(0), '0x0');
      expect(formatUnitIdHex(5), '0x5');
      expect(formatUnitIdHex(15), '0xF');
      expect(formatUnitIdHex(291), '0x123');
      expect(formatUnitIdHex(4003), '0xFA3');
      expect(formatUnitIdHex(0xFFFFFFFF), '0xFFFFFFFF');
    });

    test('decimal/hex choice drives display', () {
      expect(formatUnitId(291, format: UnitIdFormat.decimal), '291');
      expect(formatUnitId(291, format: UnitIdFormat.hex), '0x123');
    });

    test('MDC units always display as prefixed HEX', () {
      expect(
        formatUnitId(4003, format: UnitIdFormat.decimal, isMdc: true),
        '0xFA3',
      );
      expect(
        formatUnitId(4003, format: UnitIdFormat.hex, isMdc: true),
        '0xFA3',
      );
      expect(
        formatUnitId(4003, format: UnitIdFormat.decimal, isMdc: false),
        '4003',
      );
    });
  });
}

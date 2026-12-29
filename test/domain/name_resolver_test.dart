import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/name_resolver.dart';

UnitNameRow row(String unit, String name) =>
    UnitNameRow(unit: unit, name: name);

void main() {
  group('resolution precedence', () {
    test('own row wins over patterns wherever it appears', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row('1*', 'Pattern \$1'),
        row('123', 'Explicit'),
      ]);

      final resolved = resolver.resolve(123);
      expect(resolved.source, NameSource.explicit);
      expect(resolved.currentName, 'Explicit');
      expect(resolved.explicitName, 'Explicit');
      expect(resolved.inheritedName, 'Pattern 23');
    });

    test('first duplicate own row owns the unit, even when empty', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row('123', ''),
        row('123', 'Second'),
        row('1*', 'Pattern \$1'),
      ]);

      final resolved = resolver.resolve(123);
      expect(resolved.hasExplicit, isTrue);
      expect(resolved.explicitName, '');
      expect(resolved.currentName, '');
      expect(resolved.source, NameSource.explicit);
      expect(resolver.previewInherited(123).currentName, 'Pattern 23');
    });

    test('pattern, then OTA alias, then none', () {
      final resolver = UnitNameResolver(<UnitNameRow>[row('7*', 'Unit \$1')]);

      final pattern = resolver.resolve(7187, otaAlias: 'OTA 7187');
      expect(pattern.source, NameSource.pattern);
      expect(pattern.currentName, 'Unit 187');
      expect(pattern.otaAlias, 'OTA 7187');

      final ota = resolver.resolve(99, otaAlias: '  OTA 99  ');
      expect(ota.source, NameSource.ota);
      expect(ota.currentName, 'OTA 99');
      expect(ota.otaAlias, 'OTA 99');

      final none = resolver.resolve(99, otaAlias: '   ');
      expect(none.source, NameSource.none);
      expect(none.currentName, '');
      expect(none.otaAlias, isNull);
    });

    test(
      'inherited preview ignores the own row but keeps patterns and OTA',
      () {
        final resolver = UnitNameResolver(<UnitNameRow>[
          row('7187', 'Medic 13'),
          row('7*', 'Pattern \$1'),
        ]);
        final preview = resolver.previewInherited(7187, otaAlias: 'OTA 7187');
        expect(preview.hasExplicit, isFalse);
        expect(preview.source, NameSource.pattern);
        expect(preview.currentName, 'Pattern 187');

        final otaPreview = UnitNameResolver(const <UnitNameRow>[])
            .previewInherited(7187, otaAlias: 'OTA 7187');
        expect(otaPreview.source, NameSource.ota);
        expect(otaPreview.currentName, 'OTA 7187');
      },
    );
  });

  group('ranges', () {
    test('inclusive, trimmed, normalized and literal names', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row(' 500 - 400 ', 'Range \$1'),
      ]);
      expect(resolver.resolve(400).currentName, 'Range \$1');
      expect(resolver.resolve(450).currentName, 'Range \$1');
      expect(resolver.resolve(500).currentName, 'Range \$1');
      expect(resolver.resolve(399).source, NameSource.none);
      expect(resolver.resolve(501).source, NameSource.none);
    });

    test('invalid ranges and values past u32 are ignored', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row('1-2-3', 'Bad'),
        row('-1-5', 'Bad'),
        row('10-20', 'Good'),
        row('4294967295-4294967296', 'Overflow'),
        row('0x10-0x20', 'Hex'),
      ]);
      expect(resolver.resolve(15).currentName, 'Good');
      expect(resolver.resolve(1).source, NameSource.none);
      expect(resolver.resolve(4294967295).source, NameSource.none);
    });
  });

  group('digit patterns', () {
    test('star and runs of question marks form capture groups', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row('89?*', 'A\$1-B\$2'),
      ]);
      expect(resolver.resolve(895).currentName, 'A5-B');
      expect(resolver.resolve(89).source, NameSource.none);
      expect(resolver.resolve(891).currentName, 'A1-B');
      expect(resolver.resolve(89672).currentName, 'A6-B72');
    });

    test('a run of question marks is exactly that many digits', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row('1???7', 'Unit \$1'),
      ]);
      expect(resolver.resolve(12347).currentName, 'Unit 234');
      expect(resolver.resolve(1237).source, NameSource.none);
      expect(resolver.resolve(123457).source, NameSource.none);
    });

    test('a matching empty pattern blocks the OTA alias', () {
      final resolver = UnitNameResolver(<UnitNameRow>[row('9*', 'Empty \$1')]);
      final resolved = resolver.resolve(9, otaAlias: 'OTA 9');
      expect(resolved.source, NameSource.pattern);
      expect(resolved.currentName, 'Empty ');
      expect(resolved.otaAlias, 'OTA 9');
    });
  });

  group('regular expressions', () {
    test('anchored and unanchored matches with substitution forms', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row(r'/^1(\d{3})$/', r'Engine \1 ($1) [${1}]'),
      ]);
      expect(resolver.resolve(1234).currentName, 'Engine 234 (234) [234]');
      expect(resolver.resolve(12345).source, NameSource.none);

      final unanchored = UnitNameResolver(<UnitNameRow>[
        row(r'/(\d)(\d)/', r'$2$1'),
      ]);
      expect(unanchored.resolve(7187).currentName, '17');
    });

    test('longest digit sequence is the group, missing groups are empty', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row(r'/^(12)(3)$/', r'$1-$10-$'),
      ]);
      expect(resolver.resolve(123).currentName, '12--\$');
    });

    test('named groups are accepted and numbered in order', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row(r'/^(?P<area>\d{2})-(?<local>\d+)$/', r'$1/$2'),
      ]);
      expect(resolver.resolve(1234).source, NameSource.none);
      final named = UnitNameResolver(<UnitNameRow>[
        row(r'/(?P<local>\d{2})/', r'$1'),
      ]);
      expect(named.resolve(1234).currentName, '12');
    });

    test('lookaround, backreferences and invalid syntax are ignored', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row(r'/(?=123)123/', 'Lookahead'),
        row(r'/(?!123)123/', 'Negative'),
        row(r'/(?<=1)23/', 'Lookbehind'),
        row(r'/(?<!1)23/', 'Negative lookbehind'),
        row(r'/(12)\1/', 'Backref'),
        row(r'/^(12)\1$/', 'Named? no'),
        row(r'/(12/ ', 'Unbalanced'),
        row(r'/12)/', 'Unbalanced close'),
        row(r'/1\q/', 'Invalid escape'),
        row(r'/123/', 'Valid'),
      ]);
      expect(resolver.resolve(123).currentName, 'Valid');
      expect(resolver.resolve(99).source, NameSource.none);
      expect(resolver.resolve(1212).source, NameSource.none);
    });

    test('invalid rows other than regexes are ignored', () {
      final resolver = UnitNameResolver(<UnitNameRow>[
        row('0x123', 'Hex own row'),
        row('abc', 'Text'),
        row('/abc', 'Broken regex'),
      ]);
      expect(resolver.resolve(123).source, NameSource.none);
      expect(resolver.resolve(0).source, NameSource.none);
    });
  });

  group('editing rows', () {
    test('update preserves unit spacing and origin when name is unchanged', () {
      final rows = <UnitNameRow>[
        row(' 7187 ', 'Medic 13'),
        row('7*', 'Pattern \$1'),
      ];
      final unchanged = applyUnitNameEdit(
        rows,
        unit: 7187,
        name: '  Medic 13  ',
        origin: const <String, dynamic>{'kind': 'edited', 'at': 20},
      );
      expect(unchanged, rows);

      final changed = applyUnitNameEdit(
        rows,
        unit: 7187,
        name: '  Medic 14 ',
        origin: const <String, dynamic>{'kind': 'edited', 'at': 20},
      );
      expect(changed.first.unit, ' 7187 ');
      expect(changed.first.name, 'Medic 14');
      expect(changed.first.origin, <String, dynamic>{
        'kind': 'edited',
        'at': 20,
      });
    });

    test('inserts before the first non-own (pattern or invalid) row', () {
      final rows = <UnitNameRow>[
        row('100', 'Own'),
        row('nonsense', 'Invalid row'),
        row('1*', 'Pattern \$1'),
      ];
      final next = applyUnitNameEdit(
        rows,
        unit: 200,
        name: 'New',
        origin: const <String, dynamic>{'kind': 'edited', 'at': 1},
      );
      expect(next.map((item) => item.unit).toList(), <String>[
        '100',
        '200',
        'nonsense',
        '1*',
      ]);
    });

    test('blank removes only the first matching own row', () {
      final rows = <UnitNameRow>[
        row('100', 'First'),
        row(' 100 ', 'Second'),
        row('1000', 'Other'),
      ];
      final next = applyUnitNameEdit(rows, unit: 100, name: '  ');
      expect(next.length, 2);
      expect(next.first.name, 'Second');
      expect(next.last.unit, '1000');

      final noOp = applyUnitNameEdit(next, unit: 999, name: '');
      expect(noOp, next);
    });
  });
}

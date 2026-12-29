import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/name_resolver.dart';
import 'package:trp_quick_edit/domain/unit_catalogue.dart';
import 'package:trp_quick_edit/domain/unit_format.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/domain/unit_query.dart';

UnitCatalogue buildCatalogue() {
  var catalogue = UnitCatalogue.empty.withSystems(
    SystemDirectory.empty.withConfig(<String, dynamic>{
      'systems': <Map<String, dynamic>>[
        <String, dynamic>{'id': 7, 'shortName': 'main'},
        <String, dynamic>{'id': 8, 'shortName': 'secondary'},
      ],
    }),
  );

  catalogue = catalogue.withUnitNames(7, <UnitNameRow>[
    const UnitNameRow(unit: '7', name: ''),
    const UnitNameRow(unit: '123', name: 'Medic 13'),
    const UnitNameRow(unit: '291', name: 'Engine'),
    const UnitNameRow(unit: '4003', name: 'MDC Unit'),
    const UnitNameRow(unit: '6*', name: 'Pattern \$1'),
  ]);

  catalogue = catalogue
      .withAlias(7, 123, 'OTA 123')
      .withAlias(7, 291, 'OTA 291')
      .withAlias(7, 657, 'Alpha')
      .withAlias(8, 123, 'Other 123')
      .withMdcUnits(7, <int>[4003]);

  catalogue = catalogue
      .withRegistryUnits(
        7,
        const RegistryUnitsResult(
          shortName: 'main',
          total: 5,
          rows: <RegistryUnitRow>[
            RegistryUnitRow(unit: 7, last: 500),
            RegistryUnitRow(unit: 123, last: 1000),
            RegistryUnitRow(unit: 291, last: 2000),
            RegistryUnitRow(unit: 657),
            RegistryUnitRow(unit: 4003, last: 1500),
          ],
        ),
      )
      .withRegistryUnits(
        8,
        const RegistryUnitsResult(
          shortName: 'secondary',
          total: 1,
          rows: <RegistryUnitRow>[RegistryUnitRow(unit: 123, last: 2000)],
        ),
      );
  return catalogue;
}

List<int> unitValues(List<UnitQueryRow> rows) {
  return rows.map((row) => row.key.unit).toList();
}

void main() {
  final catalogue = buildCatalogue();

  group('filtering', () {
    test('all systems by default and ID ascending with system tie-breaker', () {
      final rows = queryUnits(catalogue, UnitQuery.defaults);
      expect(rows.map((row) => row.key.toString()).toList(), <String>[
        '7:7',
        '7:123',
        '8:123',
        '7:291',
        '7:657',
        '7:4003',
      ]);
      expect(rows.first.currentName, '');
      expect(rows.first.nameSource, NameSource.explicit);
    });

    test('system filter uses the stable system id', () {
      final secondary = queryUnits(catalogue, const UnitQuery(systemId: 8));
      expect(secondary.map((row) => row.key.toString()), <String>['8:123']);
      expect(secondary.single.alias, 'Other 123');
      expect(queryUnits(catalogue, const UnitQuery(systemId: 999)), isEmpty);
    });

    test('named means explicit own row, not pattern or OTA', () {
      final named = queryUnits(
        catalogue,
        const UnitQuery(nameFilter: UnitNameFilter.named),
      );
      expect(named.map((row) => row.key.toString()).toList(), <String>[
        '7:7',
        '7:123',
        '7:291',
        '7:4003',
      ]);

      final unnamed = queryUnits(
        catalogue,
        const UnitQuery(nameFilter: UnitNameFilter.unnamed),
      );
      expect(unnamed.map((row) => row.key.toString()).toList(), <String>[
        '8:123',
        '7:657',
      ]);
      expect(unnamed.last.nameSource, NameSource.pattern);
      expect(unnamed.first.nameSource, NameSource.ota);
    });

    test('filters combine system, name status and search', () {
      final rows = queryUnits(
        catalogue,
        const UnitQuery(
          systemId: 7,
          nameFilter: UnitNameFilter.named,
          searchText: 'ota',
        ),
      );
      expect(rows.map((row) => row.key.toString()).toList(), <String>[
        '7:123',
        '7:291',
      ]);
    });
  });

  group('search', () {
    List<String> keys(String query) {
      return queryUnits(
        catalogue,
        UnitQuery(searchText: query),
      ).map((row) => row.key.toString()).toList();
    }

    test('plain numeric query matches decimal and HEX representations', () {
      expect(keys('291'), <String>['7:291', '7:657']);
      expect(keys('123'), <String>['7:123', '8:123', '7:291']);
    });

    test('0x-prefixed query matches only HEX IDs, case-insensitively', () {
      expect(keys('0x123'), <String>['7:291']);
      expect(keys(' 0X123 '), <String>['7:291']);
      expect(keys('0xfa3'), <String>['7:4003']);
    });

    test('MDC units are searchable by decimal and HEX', () {
      expect(keys('4003'), <String>['7:4003']);
      expect(keys('FA3'), <String>['7:4003']);
      expect(keys('0xFA3'), <String>['7:4003']);
    });

    test('partial IDs match both representations', () {
      expect(keys('29'), <String>['7:291', '7:657']);
      expect(keys('0x12'), <String>['7:291']);
      expect(keys('23'), <String>['7:123', '8:123', '7:291']);
    });

    test('current, explicit, pattern and OTA alias names are searched', () {
      expect(keys('  MEDIC '), <String>['7:123']);
      expect(keys('ota 123'), <String>['7:123']);
      expect(keys('pattern 57'), <String>['7:657']);
      expect(keys('alpha'), <String>['7:657']);
      expect(keys('other'), <String>['8:123']);
    });

    test('pattern and last talkgroup names are searched', () {
      final withTalkgroups = catalogue
          .withTalkgroups(7, <int, String>{101: 'Fire Dispatch'})
          .withRegistryUnitMessage(<String, dynamic>{
            'what': 'unit',
            'system': 'main',
            'unit': 123,
            'row': <String, dynamic>{'unit': 123, 'last': 1000, 'tx': 5},
            'recent': <Map<String, dynamic>>[
              <String, dynamic>{
                'tg': 101,
                'alphaTag': 'Fire Dispatch',
                't': 900,
                'secs': 1.0,
              },
            ],
          });
      final rows = queryUnits(
        withTalkgroups,
        const UnitQuery(searchText: 'fire dispatch'),
      );
      expect(rows.map((row) => row.key.toString()).toList(), <String>['7:123']);
      expect(
        queryUnits(
          withTalkgroups,
          const UnitQuery(searchText: 'pattern 57'),
        ).map((row) => row.key.toString()).toList(),
        <String>['7:657'],
      );
    });

    test('empty and whitespace search returns all rows', () {
      expect(keys('').length, 6);
      expect(keys('   ').length, 6);
    });

    test('missing names do not prevent searching by ID', () {
      final rows = queryUnits(
        catalogue,
        const UnitQuery(systemId: 7, searchText: '7'),
      );
      expect(rows.map((row) => row.key.toString()), contains('7:7'));
      expect(rows.first.currentName, '');
    });
  });

  group('sorting', () {
    List<String> sortedKeys({
      required UnitSortColumn column,
      required SortDirection direction,
    }) {
      return queryUnits(
        catalogue,
        UnitQuery(sortColumn: column, sortDirection: direction),
      ).map((row) => row.key.toString()).toList();
    }

    test('ID descending reverses IDs but keeps system tie-breaker', () {
      expect(
        sortedKeys(
          column: UnitSortColumn.id,
          direction: SortDirection.descending,
        ),
        <String>['7:4003', '7:657', '7:291', '7:123', '8:123', '7:7'],
      );
    });

    test('name sorts explicit names and treats missing names as empty', () {
      expect(
        sortedKeys(
          column: UnitSortColumn.name,
          direction: SortDirection.ascending,
        ),
        <String>['7:7', '8:123', '7:657', '7:291', '7:4003', '7:123'],
      );
      expect(
        sortedKeys(
          column: UnitSortColumn.name,
          direction: SortDirection.descending,
        ),
        <String>['7:123', '7:4003', '7:291', '7:7', '8:123', '7:657'],
      );
    });

    test(
      'pattern name and last talkgroup sort with case-insensitive names',
      () {
        expect(
          sortedKeys(
            column: UnitSortColumn.patternName,
            direction: SortDirection.ascending,
          ),
          <String>['7:7', '7:123', '8:123', '7:291', '7:4003', '7:657'],
        );
        expect(
          sortedKeys(
            column: UnitSortColumn.patternName,
            direction: SortDirection.descending,
          ),
          <String>['7:657', '7:7', '7:123', '8:123', '7:291', '7:4003'],
        );

        final withTalkgroups = catalogue
            .withTalkgroups(7, <int, String>{101: 'Fire Dispatch', 102: 'Ops'})
            .withRegistryUnitMessage(<String, dynamic>{
              'what': 'unit',
              'system': 'main',
              'unit': 123,
              'row': <String, dynamic>{'unit': 123, 'last': 1000, 'tx': 5},
              'recent': <Map<String, dynamic>>[
                <String, dynamic>{
                  'tg': 101,
                  'alphaTag': 'Fire Dispatch',
                  't': 900,
                  'secs': 1.0,
                },
              ],
            })
            .withRegistryUnitMessage(<String, dynamic>{
              'what': 'unit',
              'system': 'main',
              'unit': 291,
              'row': <String, dynamic>{'unit': 291, 'last': 2000, 'tx': 2},
              'recent': <Map<String, dynamic>>[
                <String, dynamic>{
                  'tg': 102,
                  'alphaTag': 'Ops',
                  't': 1900,
                  'secs': 1.0,
                },
              ],
            });
        final byTalkgroup = queryUnits(
          withTalkgroups,
          const UnitQuery(
            sortColumn: UnitSortColumn.lastTalkgroup,
            sortDirection: SortDirection.ascending,
          ),
        ).map((row) => row.key.toString()).toList();
        expect(byTalkgroup, <String>[
          '7:7',
          '8:123',
          '7:657',
          '7:4003',
          '7:123',
          '7:291',
        ]);
        expect(
          queryUnits(
            withTalkgroups,
            const UnitQuery(
              sortColumn: UnitSortColumn.lastTalkgroup,
              sortDirection: SortDirection.descending,
            ),
          ).map((row) => row.key.toString()).toList(),
          <String>['7:291', '7:123', '7:7', '8:123', '7:657', '7:4003'],
        );
      },
    );

    test('missing last-heard times stay last in both directions', () {
      expect(
        sortedKeys(
          column: UnitSortColumn.lastHeard,
          direction: SortDirection.ascending,
        ),
        <String>['7:7', '7:123', '7:4003', '8:123', '7:291', '7:657'],
      );
      expect(
        sortedKeys(
          column: UnitSortColumn.lastHeard,
          direction: SortDirection.descending,
        ),
        <String>['8:123', '7:291', '7:4003', '7:123', '7:7', '7:657'],
      );
    });

    test('equal names and equal times have a fixed unit/system tie order', () {
      const rowA = UnitQueryRow(
        key: UnitKey(9, 20),
        name: ResolvedName(
          hasExplicit: true,
          explicitName: 'Same',
          patternName: null,
          otaAlias: null,
        ),
        alias: null,
        lastHeard: 100,
        transmissions: 0,
        isMdc: false,
      );
      const rowB = UnitQueryRow(
        key: UnitKey(3, 20),
        name: ResolvedName(
          hasExplicit: true,
          explicitName: 'same',
          patternName: null,
          otaAlias: null,
        ),
        alias: null,
        lastHeard: 100,
        transmissions: 0,
        isMdc: false,
      );
      const rowC = UnitQueryRow(
        key: UnitKey(1, 10),
        name: ResolvedName(
          hasExplicit: true,
          explicitName: 'same',
          patternName: null,
          otaAlias: null,
        ),
        alias: null,
        lastHeard: 100,
        transmissions: 0,
        isMdc: false,
      );

      for (final direction in SortDirection.values) {
        final byName = <UnitQueryRow>[rowA, rowB, rowC]
          ..sort(
            (a, b) => compareUnitQueryRows(
              a,
              b,
              column: UnitSortColumn.name,
              direction: direction,
            ),
          );
        expect(byName.map((row) => row.key.toString()).toList(), <String>[
          '1:10',
          '3:20',
          '9:20',
        ]);

        final byTime = <UnitQueryRow>[rowA, rowB, rowC]
          ..sort(
            (a, b) => compareUnitQueryRows(
              a,
              b,
              column: UnitSortColumn.lastHeard,
              direction: direction,
            ),
          );
        expect(byTime.map((row) => row.key.toString()).toList(), <String>[
          '1:10',
          '3:20',
          '9:20',
        ]);
      }
    });

    test('rows expose the pattern name and last talkgroup', () {
      final row = queryUnits(
        catalogue,
        const UnitQuery(systemId: 7, searchText: '657'),
      ).single;
      expect(row.patternName, 'Pattern 57');
      expect(row.lastTalkgroupId, isNull);
      expect(row.lastTalkgroupName, isNull);

      final withTalkgroup = catalogue
          .withTalkgroups(7, <int, String>{101: 'Fire Dispatch'})
          .withRegistryUnits(
            7,
            const RegistryUnitsResult(
              rows: <RegistryUnitRow>[RegistryUnitRow(unit: 657, last: 9000)],
            ),
          );
      final detail = RegistryUnitResult.fromMessage(<String, dynamic>{
        'type': 'radioResult',
        'what': 'unit',
        'system': 'main',
        'unit': 657,
        'row': <String, dynamic>{'unit': 657, 'last': 9000, 'tx': 1},
        'recent': <Map<String, dynamic>>[
          <String, dynamic>{
            'tg': 101,
            'alphaTag': 'Dispatch',
            't': 9000,
            'secs': 2.0,
          },
        ],
      });
      final withDetail = withTalkgroup.withRegistryUnitResult(7, detail);
      final detailedRow = queryUnits(
        withDetail,
        const UnitQuery(systemId: 7, searchText: '657'),
      ).single;
      expect(detailedRow.lastTalkgroupId, 101);
      expect(detailedRow.lastTalkgroupName, 'Fire Dispatch');
    });

    test('display format does not affect query order', () {
      final hexRow = queryUnits(
        catalogue,
        const UnitQuery(systemId: 7, searchText: '0xFA3'),
      ).single;
      expect(hexRow.displayId(), '0xFA3');
      expect(hexRow.isMdc, isTrue);
      expect(hexRow.displayId(format: UnitIdFormat.decimal), '0xFA3');
    });
  });

  test('copyWith can clear the system id and isDefault tracks defaults', () {
    const query = UnitQuery(systemId: 7);
    expect(query.copyWith(nameFilter: UnitNameFilter.named).systemId, 7);
    expect(query.copyWith(clearSystemId: true).systemId, isNull);
    expect(UnitQuery.defaults.isDefault, isTrue);
    expect(query.isDefault, isFalse);
  });
}

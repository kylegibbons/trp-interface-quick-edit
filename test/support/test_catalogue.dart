import 'package:trp_quick_edit/domain/name_resolver.dart';
import 'package:trp_quick_edit/domain/unit_catalogue.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';

UnitCatalogue buildTestCatalogue({int extraUnits = 0}) {
  var catalogue = UnitCatalogue.empty.withSystems(
    SystemDirectory.empty.withConfig(<String, dynamic>{
      'systems': <Map<String, dynamic>>[
        <String, dynamic>{'id': 7, 'shortName': 'test', 'name': 'Test System'},
        <String, dynamic>{
          'id': 8,
          'shortName': 'other',
          'name': 'Other System',
        },
      ],
    }),
  );

  catalogue = catalogue.withUnitNames(7, <UnitNameRow>[
    const UnitNameRow(unit: '7', name: ''),
    const UnitNameRow(unit: '123', name: 'Medic 13'),
    const UnitNameRow(unit: '291', name: 'Engine 3'),
    const UnitNameRow(unit: '4003', name: 'MDC Unit'),
    const UnitNameRow(unit: '6*', name: 'Pattern \$1'),
  ]);

  catalogue = catalogue
      .withAlias(7, 123, 'OTA 123')
      .withAlias(7, 291, 'OTA 291')
      .withAlias(7, 657, 'Alpha 657')
      .withAlias(8, 123, 'Other 123')
      .withMdcUnits(7, <int>[4003]);

  final rows7 = <RegistryUnitRow>[
    const RegistryUnitRow(unit: 7, last: 500, tx: 1),
    const RegistryUnitRow(unit: 123, last: 1000, tx: 5),
    const RegistryUnitRow(unit: 291, last: 2000, tx: 2),
    const RegistryUnitRow(unit: 657, tx: 0),
    const RegistryUnitRow(unit: 4003, last: 1500, tx: 3),
    for (var i = 0; i < extraUnits; i += 1)
      RegistryUnitRow(unit: 1000 + i, last: 3000 + i, tx: i),
  ];
  catalogue = catalogue.withRegistryUnits(
    7,
    RegistryUnitsResult(shortName: 'test', total: rows7.length, rows: rows7),
  );
  catalogue = catalogue.withRegistryUnits(
    8,
    const RegistryUnitsResult(
      shortName: 'other',
      total: 1,
      rows: <RegistryUnitRow>[RegistryUnitRow(unit: 123, last: 2000, tx: 1)],
    ),
  );
  catalogue = catalogue.withTalkgroups(7, const <int, String>{
    101: 'Fire Dispatch',
    102: 'Ops',
  });
  catalogue = catalogue.withRegistryUnitMessage(<String, dynamic>{
    'type': 'radioResult',
    'what': 'unit',
    'system': 'test',
    'unit': 123,
    'row': <String, dynamic>{
      'unit': 123,
      'last': 1000,
      'tx': 5,
      'tgs': <List<int>>[
        <int>[101, 2],
        <int>[102, 1],
      ],
    },
    'recent': <Map<String, dynamic>>[
      <String, dynamic>{
        't': 900,
        'tg': 101,
        'alphaTag': 'Fire Dispatch',
        'secs': 2.0,
      },
    ],
    'tgs': <Map<String, dynamic>>[
      <String, dynamic>{'tg': 101, 'alphaTag': 'Fire Dispatch', 'n': 2},
      <String, dynamic>{'tg': 102, 'alphaTag': 'Ops', 'n': 1},
    ],
  });
  catalogue = catalogue.withRegistryUnitMessage(<String, dynamic>{
    'type': 'radioResult',
    'what': 'unit',
    'system': 'test',
    'unit': 291,
    'row': <String, dynamic>{'unit': 291, 'last': 2000, 'tx': 2},
    'recent': <Map<String, dynamic>>[
      <String, dynamic>{'t': 1900, 'tg': 102, 'alphaTag': 'Ops', 'secs': 1.0},
    ],
    'tgs': <Map<String, dynamic>>[
      <String, dynamic>{'tg': 102, 'alphaTag': 'Ops', 'n': 1},
    ],
  });
  return catalogue;
}

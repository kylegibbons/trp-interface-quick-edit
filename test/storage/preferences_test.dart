import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/unit_columns.dart';
import 'package:trp_quick_edit/domain/unit_format.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/domain/unit_query.dart';
import 'package:trp_quick_edit/storage/preferences.dart';

SystemDirectory directory({String mainName = 'main'}) {
  return SystemDirectory(
    byId: <int, SystemIdentity>{
      7: SystemIdentity(id: 7, shortName: mainName),
      8: const SystemIdentity(id: 8, shortName: 'secondary'),
    },
  );
}

class _BlockingStorage implements PreferenceStorage {
  final Completer<void> gate = Completer<void>();
  final List<String> values = <String>[];
  String? stored;

  @override
  String? readString(String key) => stored;

  @override
  Future<void> writeString(String key, String value) async {
    await gate.future;
    stored = value;
    values.add(value);
  }
}

void main() {
  final fullPreferences = AllUnitsPreferences(
    systemId: 7,
    nameStatus: UnitNameFilter.named,
    searchText: 'Medic',
    sortColumn: UnitSortColumn.lastHeard,
    sortDirection: SortDirection.descending,
    idFormat: UnitIdFormat.hex,
  );

  group('serialization', () {
    test('round-trips every field in one versioned value', () {
      final encoded = encodeAllUnitsPreferences(fullPreferences);
      final decoded = decodeAllUnitsPreferences(encoded, systems: directory());

      expect(decoded, fullPreferences);
      final json = jsonDecode(encoded) as Map<String, dynamic>;
      expect(json['version'], allUnitsPreferencesVersion);
      expect(json['systemId'], 7);
      expect(json['nameStatus'], 'named');
      expect(json['searchText'], 'Medic');
      expect(json['sortColumn'], 'lastHeard');
      expect(json['sortDirection'], 'desc');
      expect(json['idFormat'], 'hex');
      expect(json.containsKey('shortName'), isFalse);
    });

    test('defaults encode and decode to the same value', () {
      final encoded = encodeAllUnitsPreferences(AllUnitsPreferences.defaults);
      expect(decodeAllUnitsPreferences(encoded), AllUnitsPreferences.defaults);
      expect(decodeAllUnitsPreferences(null), AllUnitsPreferences.defaults);
      expect(decodeAllUnitsPreferences('   '), AllUnitsPreferences.defaults);
    });

    test('malformed JSON, wrong version and non-object values fall back', () {
      for (final raw in <String>[
        'not json',
        '[]',
        '"text"',
        '{"version":2,"systemId":7,"nameStatus":"named"}',
        '{"systemId":7}',
        '{}',
      ]) {
        expect(
          decodeAllUnitsPreferences(raw),
          AllUnitsPreferences.defaults,
          reason: raw,
        );
      }
    });

    test('invalid individual fields fall back while valid siblings stay', () {
      final decoded = decodeAllUnitsPreferences(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'systemId': '7',
          'nameStatus': 'bogus',
          'searchText': 42,
          'sortColumn': 'unknown',
          'sortDirection': 'sideways',
          'idFormat': 'octal',
        }),
      );
      expect(decoded, AllUnitsPreferences.defaults);

      final partial = decodeAllUnitsPreferences(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'systemId': -3,
          'nameStatus': 'unnamed',
          'searchText': 'ok',
          'sortColumn': 'name',
          'sortDirection': 'asc',
          'idFormat': 'hex',
        }),
      );
      expect(partial.systemId, isNull);
      expect(partial.nameStatus, UnitNameFilter.unnamed);
      expect(partial.searchText, 'ok');
      expect(partial.sortColumn, UnitSortColumn.name);
      expect(partial.sortDirection, SortDirection.ascending);
      expect(partial.idFormat, UnitIdFormat.hex);
    });

    test('a missing or unconfigured system id is ignored', () {
      final encoded = encodeAllUnitsPreferences(fullPreferences);
      final rebuilt = decodeAllUnitsPreferences(
        encoded,
        systems: SystemDirectory(
          byId: const <int, SystemIdentity>{
            8: SystemIdentity(id: 8, shortName: 'secondary'),
          },
        ),
      );
      expect(rebuilt.systemId, isNull);
      expect(rebuilt.nameStatus, UnitNameFilter.named);
      expect(rebuilt.searchText, 'Medic');
      expect(rebuilt.sortColumn, UnitSortColumn.lastHeard);
      expect(rebuilt.idFormat, UnitIdFormat.hex);
    });

    test('a renamed system keeps its stored id', () {
      final encoded = encodeAllUnitsPreferences(fullPreferences);
      final renamed = decodeAllUnitsPreferences(
        encoded,
        systems: directory(mainName: 'renamed'),
      );
      expect(renamed.systemId, 7);
      expect(renamed, fullPreferences);
    });

    test('round-trips column order and widths', () {
      final custom = fullPreferences.copyWith(
        columnOrder: <UnitColumn>[
          UnitColumn.transmissions,
          UnitColumn.id,
          UnitColumn.name,
        ],
        columnWidths: <UnitColumn, double>{UnitColumn.name: 300},
      );
      expect(custom.columnOrder, hasLength(UnitColumn.values.length));
      expect(custom.columnOrder.take(3), <UnitColumn>[
        UnitColumn.transmissions,
        UnitColumn.id,
        UnitColumn.name,
      ]);
      final encoded = encodeAllUnitsPreferences(custom);
      final json = jsonDecode(encoded) as Map<String, dynamic>;
      expect(json['columns'], isA<List<dynamic>>());
      expect((json['widths'] as Map<String, dynamic>)['name'], 300);

      final decoded = decodeAllUnitsPreferences(encoded, systems: directory());
      expect(decoded, custom);
      expect(decoded.columnWidths[UnitColumn.name], 300);
      expect(decoded.columnWidths[UnitColumn.id], UnitColumn.id.defaultWidth);
    });

    test('older preferences without column settings use defaults', () {
      final decoded = decodeAllUnitsPreferences(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'systemId': 7,
          'nameStatus': 'named',
          'searchText': 'Medic',
          'sortColumn': 'name',
          'sortDirection': 'asc',
          'idFormat': 'hex',
        }),
      );
      expect(decoded.columnOrder, defaultUnitColumnOrder);
      expect(decoded.columnWidths[UnitColumn.id], 80);
      expect(decoded.columnWidths[UnitColumn.name], 230);
      expect(decoded.searchText, 'Medic');
      expect(decoded.idFormat, UnitIdFormat.hex);
    });

    test('invalid columns and widths are normalized defensively', () {
      final decoded = decodeAllUnitsPreferences(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'columns': <Object?>['unknown', 'name', 42, 'name', 'id'],
          'widths': <String, Object?>{
            'name': 999,
            'id': 10,
            'source': 'wide',
            'bogus': 50,
            'transmissions': null,
          },
        }),
      );
      expect(decoded.columnOrder.take(2), <UnitColumn>[
        UnitColumn.name,
        UnitColumn.id,
      ]);
      expect(decoded.columnOrder.toSet(), UnitColumn.values.toSet());
      expect(decoded.columnOrder, hasLength(UnitColumn.values.length));
      expect(decoded.columnWidths[UnitColumn.name], UnitColumn.name.maxWidth);
      expect(decoded.columnWidths[UnitColumn.id], UnitColumn.id.minWidth);
      expect(
        decoded.columnWidths[UnitColumn.source],
        UnitColumn.source.defaultWidth,
      );
      expect(
        decoded.columnWidths[UnitColumn.transmissions],
        UnitColumn.transmissions.defaultWidth,
      );

      final nonMap = decodeAllUnitsPreferences(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'columns': 'name,id',
          'widths': <Object?>[1, 2],
        }),
      );
      expect(nonMap.columnOrder, defaultUnitColumnOrder);
      expect(nonMap.columnWidths, defaultUnitColumnWidths);
    });
  });

  group('query bridge', () {
    test('preferences and query convert without losing fields', () {
      final query = fullPreferences.toQuery();
      expect(query.systemId, 7);
      expect(query.nameFilter, UnitNameFilter.named);
      expect(query.searchText, 'Medic');
      expect(query.sortColumn, UnitSortColumn.lastHeard);
      expect(query.sortDirection, SortDirection.descending);

      final back = AllUnitsPreferences.fromQuery(
        query,
        idFormat: UnitIdFormat.hex,
      );
      expect(back, fullPreferences);
    });

    test('copyWith clears or replaces the system id', () {
      expect(fullPreferences.copyWith(systemId: 8).systemId, 8);
      expect(fullPreferences.copyWith(clearSystemId: true).systemId, isNull);
      expect(fullPreferences.copyWith().systemId, 7);
    });
  });

  group('store and storage', () {
    test('loads and saves through the single storage key', () async {
      final storage = MemoryPreferenceStorage();
      final store = AllUnitsPreferencesStore(storage, systems: directory());
      expect(store.load(), AllUnitsPreferences.defaults);

      await store.save(fullPreferences);
      expect(
        storage.readString(allUnitsPreferencesStorageKey),
        encodeAllUnitsPreferences(fullPreferences),
      );
      expect(store.load(), fullPreferences);
    });

    test('load ignores a system removed from the directory', () async {
      final storage = MemoryPreferenceStorage();
      await storage.writeString(
        allUnitsPreferencesStorageKey,
        encodeAllUnitsPreferences(fullPreferences),
      );
      final store = AllUnitsPreferencesStore(
        storage,
        systems: SystemDirectory(
          byId: const <int, SystemIdentity>{
            8: SystemIdentity(id: 8, shortName: 'secondary'),
          },
        ),
      );
      expect(store.load().systemId, isNull);
      expect(store.load().idFormat, UnitIdFormat.hex);
    });

    test('writes are queued in order and do not block the caller', () async {
      final storage = _BlockingStorage();
      final store = AllUnitsPreferencesStore(storage);

      final first = store.save(const AllUnitsPreferences(searchText: 'first'));
      final second = store.save(
        const AllUnitsPreferences(searchText: 'second'),
      );

      expect(storage.values, isEmpty);
      storage.gate.complete();
      await second;
      await first;
      await store.whenIdle;

      expect(storage.values.length, 2);
      expect(
        decodeAllUnitsPreferences(storage.values.first).searchText,
        'first',
      );
      expect(
        decodeAllUnitsPreferences(storage.values.last).searchText,
        'second',
      );
      expect(store.load().searchText, 'second');
    });
  });
}

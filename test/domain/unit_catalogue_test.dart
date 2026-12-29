import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/domain/calls.dart';
import 'package:trp_quick_edit/domain/name_resolver.dart';
import 'package:trp_quick_edit/domain/unit_catalogue.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/domain/unit_query.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

UnitCatalogue loadedCatalogue({bool withSummary = true}) {
  var catalogue = UnitCatalogue.empty.withConfigMessage(
    readFixture('greeting-config.json'),
  );
  if (withSummary) {
    catalogue = catalogue.withRegistrySummaryMessage(
      readFixture('radio-summary.json'),
    );
  }
  return catalogue;
}

void main() {
  group('system ids', () {
    test('config short names and status indexes map to stable ids', () {
      final directory = SystemDirectory.empty
          .withConfigMessage(readFixture('greeting-config.json'))
          .withStatusMessage(<String, dynamic>{
            'type': 'status',
            'status': <String, dynamic>{
              'systemNames': <String>['test'],
              'systemIds': <int>[7],
            },
          });

      expect(directory.idForShortName('test'), 7);
      expect(directory.shortNameForId(7), 'test');
      expect(directory.idForIndex(0), 7);
      expect(directory.resolve(index: 0), 7);
      expect(directory.resolve(shortName: 'test'), 7);
      expect(directory.idForShortName('missing'), isNull);
    });

    test('same numeric unit on two systems is two catalogue rows', () {
      final systems = SystemDirectory.empty.withConfig(<String, dynamic>{
        'systems': <Map<String, dynamic>>[
          <String, dynamic>{'id': 7, 'shortName': 'one'},
          <String, dynamic>{'id': 8, 'shortName': 'two'},
        ],
      });
      var catalogue = UnitCatalogue.empty
          .withSystems(systems)
          .withAlias(7, 100, 'First')
          .withAlias(8, 100, 'Second');

      expect(catalogue.aliasFor(const UnitKey(7, 100)), 'First');
      expect(catalogue.aliasFor(const UnitKey(8, 100)), 'Second');
      expect(
        catalogue.units.keys,
        containsAll(<UnitKey>[const UnitKey(7, 100), const UnitKey(8, 100)]),
      );
    });
  });

  group('names, aliases and MDC markers', () {
    test('greeting names resolve independently of unitNames.mode', () {
      var catalogue = loadedCatalogue()
          .withUnitNamesMessage(readFixture('greeting-unitNames.json'))
          .withMdcUnitsMessage(readFixture('greeting-mdcUnits.json'));

      const key = UnitKey(7, 7187);
      final named = catalogue.resolveName(key);
      expect(named.source, NameSource.explicit);
      expect(named.currentName, 'Medic 13');
      expect(catalogue.isMdc(key), isTrue);
      expect(catalogue.isMdc(const UnitKey(7, 4003)), isTrue);
      expect(catalogue.isMdc(const UnitKey(7, 1795)), isFalse);

      catalogue = catalogue.withAliasMessage(<String, dynamic>{
        'type': 'unitAlias',
        'system': 'test',
        'unit': 1795,
        'alias': 'Engine OTA',
      });
      const other = UnitKey(7, 1795);
      final otherName = catalogue.resolveName(other);
      expect(otherName.source, NameSource.explicit);
      expect(otherName.currentName, 'Engine 3');
      expect(otherName.otaAlias, 'Engine OTA');
      final preview = catalogue.previewInheritedName(other);
      expect(preview.source, NameSource.ota);
      expect(preview.currentName, 'Engine OTA');
    });

    test('units CSV keeps the newest line per unit', () {
      final aliases = parseUnitAliasesCsv('''
unit,alias,source,time,wacn,sys,tg
7187,Old,ota,100,,,
7187,New,ota,200,,,
1795,"Engine, 3",ota,150,,,
''');
      expect(aliases[7187], 'New');
      expect(aliases[1795], 'Engine, 3');

      final catalogue = loadedCatalogue().withAliasesCsv(7, '''
unit,alias,source,time,wacn,sys,tg
7187,Old,ota,100,,,
7187,New,ota,200,,,
''');
      expect(catalogue.aliasFor(const UnitKey(7, 7187)), 'New');
    });
  });

  group('registry merge and coverage', () {
    test('parses summary caps and treats bulk rows as a 7-day view', () {
      final summary = RegistrySummary.fromMessage(
        readFixture('radio-summary.json'),
      );
      expect(summary.caps.radios, 20000);
      expect(summary.caps.days, 365);
      expect(summary.caps.talkgroups, 5000);
      expect(summary.systems['test']?.units, 5);

      final ignoredHours = RegistrySummary.fromMessage(
        readFixture('radio-summary-hours-ignored.json'),
      );
      expect(ignoredHours.caps.radios, 20000);
      expect(ignoredHours.systems['test']?.units, 5);

      final defaultResult = RegistryUnitsResult.fromMessage(
        readFixture('radio-units-default.json'),
      );
      final catalogue = loadedCatalogue().withRegistryUnits(7, defaultResult);
      final coverage = catalogue.coverageFor(7)!;
      expect(coverage.loadedRows, 4);
      expect(coverage.total, 4);
      expect(coverage.hours, 24);
      expect(coverage.truncatedByLimit, isFalse);
      expect(coverage.hasUnlistedOlder, isTrue);
      expect(coverage.possiblyTruncated, isTrue);
      expect(coverage.isComplete, isFalse);
      expect(catalogue.unit(const UnitKey(7, 7187))?.transmissions, 4);
      expect(catalogue.unit(const UnitKey(7, 7187))?.lastHeard, 1798466615);
      expect(catalogue.unit(const UnitKey(7, 2001))?.lastTx, isNull);
    });

    test('limit truncation is flagged by comparing rows with total', () {
      final result = RegistryUnitsResult.fromMessage(
        readFixture('radio-units-limit1.json'),
      );
      final catalogue = loadedCatalogue().withRegistryUnits(7, result);
      final coverage = catalogue.coverageFor(7)!;
      expect(coverage.loadedRows, 1);
      expect(coverage.total, 4);
      expect(coverage.truncatedByLimit, isTrue);
      expect(coverage.hasUnlistedOlder, isTrue);
    });

    test('missing systems and missing summary data do not fail', () {
      final missingSystem = RegistryUnitsResult.fromMessage(
        readFixture('radio-missing-system.json'),
      );
      expect(missingSystem.error, 'which system?');
      final unknown = RegistryUnitsResult.fromMessage(
        readFixture('radio-unknown-system.json'),
      );
      expect(unknown.rows, isEmpty);
      expect(unknown.total, isNull);

      final catalogue = loadedCatalogue()
          .withRegistryUnits(
            7,
            RegistryUnitsResult.fromMessage(
              readFixture('radio-units-default.json'),
            ),
          )
          .withRegistryUnits(7, missingSystem);
      expect(catalogue.units[const UnitKey(7, 7187)]?.transmissions, 4);
      expect(catalogue.registryStates[7]?.error, 'which system?');

      final unknownCatalogue = UnitCatalogue.empty
          .withConfigMessage(readFixture('greeting-config.json'))
          .withRegistryUnits(7, unknown);
      final coverage = unknownCatalogue.coverageFor(7)!;
      expect(coverage.loadedRows, 0);
      expect(coverage.truncatedByLimit, isFalse);
      expect(coverage.hasUnlistedOlder, isFalse);

      final unitDetail = RegistryUnitResult.fromMessage(
        readFixture('radio-unit-7187.json'),
      );
      expect(unitDetail.row?.unit, 7187);
      expect(unitDetail.row?.tx, 4);
      final missingUnit = RegistryUnitResult.fromMessage(
        readFixture('radio-unit-missing.json'),
      );
      expect(missingUnit.row, isNull);
      final refreshed = loadedCatalogue().withRegistryUnitMessage(
        readFixture('radio-unit-7187.json'),
      );
      expect(refreshed.unit(const UnitKey(7, 7187))?.transmissions, 4);
      expect(
        refreshed.unit(const UnitKey(7, 7187))?.registry?.talkgroups,
        isNotEmpty,
      );
    });

    test('bulk load plan uses 168 hours and caps or summary.units', () {
      final capped = planRegistryBulkLoad(
        shortName: 'test',
        caps: const RadioCaps(radios: 20000),
        summaryUnits: 5,
      );
      expect(capped.hours, 168);
      expect(capped.limit, 20000);
      expect(capped.toQueryJson(), <String, dynamic>{
        'what': 'units',
        'system': 'test',
        'hours': 168,
        'limit': 20000,
      });

      final uncapped = planRegistryBulkLoad(
        shortName: 'test',
        caps: const RadioCaps(radios: null),
        summaryUnits: 5000,
      );
      expect(uncapped.limit, 5000);
      expect(
        planRegistryBulkLoad(
          shortName: 'test',
          caps: const RadioCaps(radios: null),
          summaryUnits: 0,
        ).limit,
        1,
      );
    });
  });

  group('calls and transmission counting', () {
    test('duplicate copies and repeated talkers count once', () {
      final history = readFixture('greeting-history.json');
      final entries = (history['entries'] as List)
          .map((entry) => CallEntry.fromJson(entry as Map<String, dynamic>))
          .toList();

      var catalogue = loadedCatalogue().withUnitNamesMessage(
        readFixture('greeting-unitNames.json'),
      );
      catalogue = catalogue.withCalls(entries);

      const key = UnitKey(7, 7187);
      expect(catalogue.unit(key)?.transmissions, 1);
      expect(catalogue.unit(const UnitKey(7, 1795))?.transmissions, 1);
      expect(catalogue.unit(key)?.lastHeard, 1798463741);
      expect(catalogue.isMdc(key), isTrue);
      expect(catalogue.aliasFor(key), 'OTA 7187');
      expect(catalogue.resolveName(key).currentName, 'Medic 13');

      // The duplicate copy path is not a new transmission.
      final copy = entries[2];
      final afterCopy = catalogue.withCall(copy);
      expect(afterCopy.unit(key)?.transmissions, 1);
      expect(afterCopy.unit(const UnitKey(7, 1795))?.transmissions, 1);
    });

    test('registry rows raise counts monotonically and never undo them', () {
      final result = RegistryUnitsResult.fromMessage(
        readFixture('radio-units-default.json'),
      );
      final history = readFixture('greeting-history.json');
      final concluded = CallEntry.fromJson(
        (history['entries'] as List)[1] as Map<String, dynamic>,
      );

      var catalogue = loadedCatalogue()
          .withRegistryUnits(7, result)
          .withCall(concluded);
      const key = UnitKey(7, 7187);
      expect(catalogue.unit(key)?.transmissions, 5);
      expect(catalogue.unit(const UnitKey(7, 1795))?.transmissions, 3);

      final olderRow = const RegistryUnitRow(
        unit: 7187,
        last: 100,
        lastTx: 100,
        tx: 2,
      );
      catalogue = catalogue.withRegistryUnit(7, olderRow);
      expect(catalogue.unit(key)?.transmissions, 5);
      expect(catalogue.unit(key)?.lastHeard, 1798466615);
    });

    test('late single-unit replies cannot overwrite a newer observation', () {
      final history = readFixture('greeting-history.json');
      final concluded = CallEntry.fromJson(
        (history['entries'] as List)[1] as Map<String, dynamic>,
      );
      var catalogue = loadedCatalogue();
      final request = catalogue.beginRequest();
      final afterCall = catalogue.withCall(concluded);
      expect(afterCall.unit(const UnitKey(7, 7187))?.transmissions, 1);

      final lateRow = const RegistryUnitRow(
        unit: 7187,
        last: 1000,
        lastTx: 1000,
        tx: 0,
      );
      catalogue = afterCall.withRegistryUnit(
        7,
        lateRow,
        startedAtRevision: request.revision,
      );
      expect(catalogue.unit(const UnitKey(7, 7187))?.transmissions, 1);
      expect(catalogue.unit(const UnitKey(7, 7187))?.lastHeard, 1798463741);

      // A stale reply also does not replace an already stored registry row.
      final registryCatalogue = loadedCatalogue().withRegistryUnit(7, lateRow);
      final secondRequest = registryCatalogue.beginRequest();
      final newerCatalogue = registryCatalogue.withRegistryUnit(
        7,
        const RegistryUnitRow(unit: 7187, last: 2000, lastTx: 2000, tx: 3),
      );
      final staleResult = newerCatalogue.withRegistryUnit(
        7,
        lateRow,
        startedAtRevision: secondRequest.revision,
      );
      expect(staleResult.unit(const UnitKey(7, 7187))?.transmissions, 3);
      expect(staleResult.unit(const UnitKey(7, 7187))?.lastHeard, 2000);
    });

    test('new greeting resets observed transmission ids', () {
      final history = readFixture('greeting-history.json');
      final entries = (history['entries'] as List)
          .map((entry) => CallEntry.fromJson(entry as Map<String, dynamic>))
          .toList();
      final catalogue = loadedCatalogue().withCall(entries[1]);
      expect(catalogue.observedTransmissions, isNotEmpty);

      final fresh = catalogue.resetSession();
      expect(fresh.observedTransmissions, isEmpty);
      expect(fresh.units, isEmpty);
      expect(
        fresh.withCall(entries[1]).unit(const UnitKey(7, 7187))?.transmissions,
        1,
      );

      final preserved = catalogue.resetSession(
        preserveUnits: const <UnitKey>[UnitKey(7, 7187)],
      );
      expect(preserved.observedTransmissions, isEmpty);
      expect(preserved.units.keys, <UnitKey>[const UnitKey(7, 7187)]);
      expect(preserved.nameRows, isEmpty);
    });

    test('late MDC markers stay set even when later rows omit them', () {
      var catalogue = loadedCatalogue()
          .withMdcUnits(7, const <int>[7187])
          .withRegistryUnit(
            7,
            const RegistryUnitRow(unit: 7187, tx: 1, last: 10),
          );
      expect(catalogue.isMdc(const UnitKey(7, 7187)), isTrue);
      catalogue = catalogue.withRegistryUnit(
        7,
        const RegistryUnitRow(unit: 7187, tx: 2, last: 20),
      );
      expect(catalogue.isMdc(const UnitKey(7, 7187)), isTrue);
    });
  });

  group('talkgroups and unit details', () {
    Map<String, dynamic> talkgroupsMessage() {
      return <String, dynamic>{
        'type': 'talkgroups',
        'system': 'test',
        'talkgroups': <Map<String, dynamic>>[
          <String, dynamic>{
            'number': 101,
            'alphaTag': 'Fire Dispatch',
            'description': 'Example Dispatch',
          },
          <String, dynamic>{
            'number': 102,
            'alphaTag': 'Ops',
            'description': 'Example Ops',
          },
        ],
      };
    }

    CallEntry callAt({
      required int talkgroupId,
      required String talkgroupTag,
      required int endSeconds,
      required List<int> units,
    }) {
      return CallEntry(
        path: 'call-$talkgroupId-$endSeconds',
        record: CallRecord(
          transmissionId: 'tx-$talkgroupId-$endSeconds',
          systemId: 7,
          startTimeMs: (endSeconds - 4) * 1000,
          stopTimeMs: endSeconds * 1000,
          callLengthMs: 4000,
          talkgroupId: talkgroupId,
          talkgroupTag: talkgroupTag,
          srcList: <CallSource>[
            for (final unit in units) CallSource(src: unit),
          ],
        ),
      );
    }

    test('parses greeting talkgroup names and uses them for display', () {
      final catalogue = loadedCatalogue().withTalkgroupsMessage(
        talkgroupsMessage(),
      );

      expect(catalogue.talkgroupName(7, 101), 'Fire Dispatch');
      expect(catalogue.talkgroupName(7, 102), 'Ops');
      expect(catalogue.talkgroupName(7, 999), isNull);
      expect(
        catalogue.resolveTalkgroupName(7, 999, fallback: 'Fallback'),
        'Fallback',
      );

      final history = readFixture('greeting-history.json');
      final entries = (history['entries'] as List)
          .map((entry) => CallEntry.fromJson(entry as Map<String, dynamic>))
          .toList();
      var withCall = catalogue.withCall(entries[1]);

      const key = UnitKey(7, 7187);
      expect(withCall.unit(key)!.lastTalkgroupId, 101);
      expect(withCall.unit(key)!.lastTalkgroupName, 'Dispatch');
      expect(withCall.unit(key)!.lastTalkgroupAt, 1798463741);
      final row = unitQueryRowFor(withCall, key);
      expect(row.lastTalkgroupId, 101);
      expect(row.lastTalkgroupName, 'Fire Dispatch');

      // Without a greeting name the call tag remains the fallback name.
      withCall = loadedCatalogue().withCall(entries[1]);
      expect(unitQueryRowFor(withCall, key).lastTalkgroupName, 'Dispatch');
    });

    test('calls update last talkgroup monotonically', () {
      var catalogue = loadedCatalogue().withTalkgroupsMessage(
        talkgroupsMessage(),
      );
      const key = UnitKey(7, 7187);

      catalogue = catalogue.withCall(
        callAt(
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          endSeconds: 500,
          units: const <int>[7187],
        ),
      );
      expect(catalogue.unit(key)!.lastTalkgroupId, 102);
      expect(catalogue.unit(key)!.lastTalkgroupAt, 500);

      // A late older call never replaces the newer talkgroup observation.
      catalogue = catalogue.withCall(
        callAt(
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          endSeconds: 400,
          units: const <int>[7187],
        ),
      );
      expect(catalogue.unit(key)!.lastTalkgroupId, 102);
      expect(catalogue.unit(key)!.lastTalkgroupAt, 500);

      catalogue = catalogue.withCall(
        callAt(
          talkgroupId: 101,
          talkgroupTag: 'Fire Dispatch',
          endSeconds: 600,
          units: const <int>[7187],
        ),
      );
      expect(catalogue.unit(key)!.lastTalkgroupId, 101);
      expect(catalogue.unit(key)!.lastTalkgroupName, 'Fire Dispatch');
      expect(catalogue.unit(key)!.lastTalkgroupAt, 600);
    });

    test('parses top-level recent, tgs and affiliations from unit details', () {
      final detail = RegistryUnitResult.fromMessage(
        readFixture('radio-unit-7187.json'),
      );
      expect(detail.unit, 7187);
      expect(detail.row?.unit, 7187);
      expect(detail.recent, hasLength(3));
      expect(detail.recent.last.talkgroup, 101);
      expect(detail.recent.last.name, 'Fire Dispatch');
      expect(detail.recent.last.at, 1798466615);
      expect(detail.recent.last.secs, 4.2);
      expect(detail.talkgroups, hasLength(2));
      expect(detail.talkgroups.first.talkgroup, 101);
      expect(detail.talkgroups.first.count, 3);
      expect(detail.talkgroups.first.name, 'Fire Dispatch');
      expect(detail.affiliations, hasLength(1));
      expect(detail.affiliations.single.talkgroup, 101);
      expect(detail.affiliations.single.at, 1798466535);

      final catalogue = loadedCatalogue().withRegistryUnitMessage(
        readFixture('radio-unit-7187.json'),
      );
      const key = UnitKey(7, 7187);
      final unit = catalogue.unit(key)!;
      expect(unit.lastTalkgroupId, 101);
      expect(unit.lastTalkgroupName, 'Fire Dispatch');
      expect(unit.lastTalkgroupAt, 1798466615);
      expect(unit.talkgroups, hasLength(2));
      expect(
        unit.talkgroups.firstWhere((item) => item.talkgroup == 101).count,
        3,
      );
      expect(unit.recent, hasLength(3));
      expect(unit.affiliations, hasLength(1));

      // Re-applying the same detail does not duplicate or lower anything.
      final again = catalogue.withRegistryUnitMessage(
        readFixture('radio-unit-7187.json'),
      );
      expect(again.unit(key)!.talkgroups, hasLength(2));
      expect(again.unit(key)!.recent, hasLength(3));
      expect(again.unit(key)!.affiliations, hasLength(1));

      final missing = loadedCatalogue().withRegistryUnitMessage(
        readFixture('radio-unit-missing.json'),
      );
      expect(missing.unit(const UnitKey(7, 9999)), isNull);
    });

    test('registry detail does not lower newer call observations', () {
      var catalogue = loadedCatalogue().withTalkgroupsMessage(
        talkgroupsMessage(),
      );
      const key = UnitKey(7, 7187);
      catalogue = catalogue.withCall(
        callAt(
          talkgroupId: 102,
          talkgroupTag: 'Ops',
          endSeconds: 2000000000,
          units: const <int>[7187],
        ),
      );
      expect(catalogue.unit(key)!.lastTalkgroupId, 102);

      catalogue = catalogue.withRegistryUnitMessage(
        readFixture('radio-unit-7187.json'),
      );
      expect(catalogue.unit(key)!.lastTalkgroupId, 102);
      expect(catalogue.unit(key)!.lastTalkgroupAt, 2000000000);
      expect(unitQueryRowFor(catalogue, key).lastTalkgroupName, 'Ops');
      expect(catalogue.unit(key)!.recent, hasLength(3));

      // A newer registry observation does replace the older call observation.
      final newerDetail = readFixture('radio-unit-7187.json');
      (newerDetail['recent'] as List).add(<String, dynamic>{
        'tg': 101,
        'alphaTag': 'Fire Dispatch',
        't': 2000000100,
        'secs': 1.0,
      });
      catalogue = catalogue.withRegistryUnitMessage(newerDetail);
      expect(catalogue.unit(key)!.lastTalkgroupId, 101);
      expect(catalogue.unit(key)!.lastTalkgroupAt, 2000000100);
    });

    test('new greeting clears talkgroup names and merged unit details', () {
      final catalogue = loadedCatalogue()
          .withTalkgroupsMessage(talkgroupsMessage())
          .withRegistryUnitMessage(readFixture('radio-unit-7187.json'));
      expect(catalogue.talkgroupNames, isNotEmpty);
      final reset = catalogue.resetSession();
      expect(reset.talkgroupNames, isEmpty);
      expect(reset.units, isEmpty);
    });
  });
}

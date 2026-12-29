import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/bridge_events.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/app/app_controller.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/storage/preferences.dart';

import '../support/fake_recorder_bridge.dart';
import '../support/test_catalogue.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

Map<String, dynamic> unitCallJson({
  required String path,
  required int startMs,
  int callNum = 1,
  int talkgroup = 101,
  String talkgroupTag = 'Fire Dispatch',
  List<int> units = const <int>[7187],
}) {
  return <String, dynamic>{
    'path': path,
    'audio': true,
    'json': true,
    'record': <String, dynamic>{
      'call_num': callNum,
      'transmission_id': 'test-$talkgroup-$startMs',
      'system_id': 7,
      'short_name': 'test',
      'start_time_ms': startMs,
      'stop_time_ms': startMs + 2000,
      'call_length_ms': 2000,
      'talkgroup': talkgroup,
      'talkgroup_tag': talkgroupTag,
      'srcList': <Map<String, dynamic>>[
        for (final unit in units) <String, dynamic>{'src': unit, 'pos': 0.0},
      ],
    },
  };
}

void main() {
  test(
    'controller connects, tracks greeting state and disposes the bridge',
    () async {
      final bridge = FakeRecorderBridge();
      final controller = AppController(bridge);
      var notifications = 0;
      controller.addListener(() => notifications += 1);

      controller.start();
      controller.start();
      expect(bridge.connectCalls, 1);

      final hello = RecorderHello.fromMessage(<String, dynamic>{
        'type': 'hello',
        'version': '0.9.0',
        'access': 'control',
        'capabilities': <String>['calls'],
      });
      bridge.setHello(hello);
      bridge.setConnection(
        connected: true,
        access: 'control',
        user: 'operator',
      );
      await pumpEventQueue();

      expect(controller.connection.connected, isTrue);
      expect(controller.connection.access, 'control');
      expect(controller.hello, same(hello));
      expect(controller.messageCount, 0);

      bridge.emitMessage(<String, dynamic>{
        'type': 'error',
        'message': 'permission denied',
      });
      await pumpEventQueue();
      expect(controller.lastError, 'permission denied');
      expect(controller.messageCount, 1);

      bridge.emit(const RecorderClosed('lost'));
      await pumpEventQueue();
      expect(controller.lastClosedReason, 'lost');
      expect(notifications, greaterThan(0));

      controller.dispose();
      expect(bridge.disposeCalls, 1);
    },
  );

  test(
    'greeting loads registry summary then a bulk units view per system',
    () async {
      final bridge = FakeRecorderBridge();
      bridge.radioQueryHandler = (query) {
        if (query['what'] == 'summary') {
          return readFixture('radio-summary.json');
        }
        if (query['what'] == 'units') {
          return readFixture('radio-units-hours-clamp-hi.json');
        }
        return <String, dynamic>{'type': 'radioResult', 'what': query['what']};
      };
      final controller = AppController(bridge);
      addTearDown(controller.dispose);
      controller.start();

      bridge.emitMessage(readFixture('greeting-config.json'));
      bridge.emitMessage(<String, dynamic>{
        'type': 'hello',
        'version': '0.9.0',
        'access': 'control',
      });
      for (var i = 0; i < 10; i += 1) {
        await pumpEventQueue();
      }

      expect(bridge.radioQueries[0], <String, dynamic>{'what': 'summary'});
      expect(bridge.radioQueries[1], <String, dynamic>{
        'what': 'units',
        'system': 'test',
        'hours': 168,
        'limit': 20000,
      });
      expect(controller.catalogue.systems.idForShortName('test'), 7);
      expect(controller.catalogue.units.length, 5);
      expect(controller.catalogue.coverageFor(7)?.isComplete, isTrue);
    },
  );

  test('unitNameEdited updates the catalogue and rejects a second save while '
      'one is in flight', () async {
    final bridge = FakeRecorderBridge();
    final controller = AppController(
      bridge,
      initialCatalogue: buildTestCatalogue(),
    );
    addTearDown(controller.dispose);
    controller.start();
    bridge.setConnection(connected: true, access: 'control');
    await pumpEventQueue();

    const key = UnitKey(7, 123);
    final save = controller.saveUnitName(key: key, name: 'New Name');
    expect(bridge.setUnitNameCalls, hasLength(1));
    expect(controller.editLocked, isTrue);
    expect(controller.savingUnitKey, key);

    await expectLater(
      controller.saveUnitName(key: key, name: 'Second'),
      throwsA(
        isA<UnitNameSaveException>().having(
          (error) => error.message,
          'message',
          contains('already saving'),
        ),
      ),
    );

    bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'New Name',
    });
    await save;
    await pumpEventQueue();
    expect(controller.editLocked, isFalse);
    expect(controller.catalogue.resolveName(key).currentName, 'New Name');
  });

  test('stored system filter survives configured systems and is discarded '
      'when unknown', () async {
    final storage = MemoryPreferenceStorage();
    await storage.writeString(
      allUnitsPreferencesStorageKey,
      encodeAllUnitsPreferences(const AllUnitsPreferences(systemId: 7)),
    );
    final bridge = FakeRecorderBridge();
    final controller = AppController(bridge, storage: storage);
    addTearDown(controller.dispose);
    controller.start();

    bridge.emitMessage(readFixture('greeting-config.json'));
    await pumpEventQueue();
    expect(controller.unitQuery.systemId, 7);

    final secondStorage = MemoryPreferenceStorage();
    await secondStorage.writeString(
      allUnitsPreferencesStorageKey,
      encodeAllUnitsPreferences(const AllUnitsPreferences(systemId: 999)),
    );
    final secondBridge = FakeRecorderBridge();
    final second = AppController(secondBridge, storage: secondStorage);
    addTearDown(second.dispose);
    second.start();
    secondBridge.emitMessage(readFixture('greeting-config.json'));
    await pumpEventQueue();
    expect(second.unitQuery.systemId, isNull);
    await pumpEventQueue();
    final stored = decodeAllUnitsPreferences(
      secondStorage.readString(allUnitsPreferencesStorageKey),
    );
    expect(stored.systemId, isNull);
  });

  test('talkgroups greeting resolves names and unit details load and paginate '
      'calls with deduplication', () async {
    final bridge = FakeRecorderBridge();
    bridge.radioQueryHandler = (query) {
      if (query['what'] == 'unit') {
        return readFixture('radio-unit-7187.json');
      }
      return <String, dynamic>{
        'type': 'radioResult',
        'what': query['what'],
        'system': query['system'],
      };
    };
    final controller = AppController(
      bridge,
      initialCatalogue: buildTestCatalogue(),
    );
    addTearDown(controller.dispose);
    controller.start();
    bridge.setConnection(connected: true, access: 'control');

    bridge.emitMessage(<String, dynamic>{
      'type': 'talkgroups',
      'system': 'test',
      'talkgroups': <Map<String, dynamic>>[
        <String, dynamic>{'number': 101, 'alphaTag': 'Fire Dispatch'},
        <String, dynamic>{'number': 102, 'alphaTag': 'Ops'},
      ],
    });
    await pumpEventQueue();
    expect(controller.catalogue.talkgroupName(7, 101), 'Fire Dispatch');

    const key = UnitKey(7, 7187);
    bridge.callsQueryHandler = (query) async {
      return CallsQueryResult(
        entries: <Map<String, dynamic>>[
          unitCallJson(path: 'call-new', startMs: 5000, callNum: 3),
          unitCallJson(path: 'call-new', startMs: 5000, callNum: 3),
          unitCallJson(
            path: 'call-mid',
            startMs: 4000,
            callNum: 2,
            talkgroup: 102,
            talkgroupTag: 'Ops',
          ),
        ],
        next: 'cursor-2',
      );
    };
    await controller.loadUnitDetails(key);

    expect(bridge.radioQueries, hasLength(1));
    expect(bridge.radioQueries.single, <String, dynamic>{
      'what': 'unit',
      'system': 'test',
      'key': 7187,
    });
    expect(bridge.callsQueries, hasLength(1));
    expect(bridge.callsQueries.single.system, 'test');
    expect(bridge.callsQueries.single.unit, 7187);
    expect(bridge.callsQueries.single.limit, 5);
    expect(bridge.callsQueries.single.cursor, isNull);

    var history = controller.unitCallHistoryFor(key);
    expect(history.loaded, isTrue);
    expect(history.loading, isFalse);
    expect(history.error, isNull);
    expect(history.cursor, 'cursor-2');
    expect(history.hasMore, isTrue);
    expect(history.canLoadMore, isTrue);
    expect(history.entries.map((entry) => entry.path).toList(), <String>[
      'call-new',
      'call-mid',
    ]);

    final completer = Completer<CallsQueryResult>();
    bridge.callsQueryHandler = (query) => completer.future;
    final more = controller.loadMoreUnitCalls(key);
    history = controller.unitCallHistoryFor(key);
    expect(history.loading, isTrue);
    expect(history.loadingMore, isTrue);
    expect(history.canLoadMore, isFalse);

    expect(bridge.callsQueries, hasLength(2));
    expect(bridge.callsQueries.last.system, 'test');
    expect(bridge.callsQueries.last.unit, 7187);
    expect(bridge.callsQueries.last.cursor, 'cursor-2');
    expect(bridge.callsQueries.last.limit, 5);

    completer.complete(
      CallsQueryResult(
        entries: <Map<String, dynamic>>[
          unitCallJson(
            path: 'call-mid',
            startMs: 4000,
            callNum: 2,
            talkgroup: 102,
            talkgroupTag: 'Ops',
          ),
          unitCallJson(path: 'call-old', startMs: 1000, callNum: 1),
        ],
      ),
    );
    await more;

    history = controller.unitCallHistoryFor(key);
    expect(history.loaded, isTrue);
    expect(history.loading, isFalse);
    expect(history.loadingMore, isFalse);
    expect(history.cursor, isNull);
    expect(history.hasMore, isFalse);
    expect(history.canLoadMore, isFalse);
    expect(history.entries.map((entry) => entry.path).toList(), <String>[
      'call-new',
      'call-mid',
      'call-old',
    ]);

    // Further load requests do nothing without a cursor.
    await controller.loadMoreUnitCalls(key);
    expect(bridge.callsQueries, hasLength(2));
  });

  test(
    'unit call history stores errors and retries without losing loaded pages',
    () async {
      final bridge = FakeRecorderBridge();
      final controller = AppController(
        bridge,
        initialCatalogue: buildTestCatalogue(),
      );
      addTearDown(controller.dispose);
      controller.start();
      bridge.setConnection(connected: true, access: 'control');
      const key = UnitKey(7, 7187);

      bridge.callsQueryHandler = (query) async {
        return const CallsQueryResult(error: 'call store off');
      };
      await controller.loadUnitDetails(key);
      var history = controller.unitCallHistoryFor(key);
      expect(history.loaded, isFalse);
      expect(history.loading, isFalse);
      expect(history.error, 'call store off');
      expect(history.entries, isEmpty);

      bridge.callsQueryHandler = (query) async {
        return CallsQueryResult(
          entries: <Map<String, dynamic>>[
            unitCallJson(path: 'call-1', startMs: 2000),
          ],
          next: 'cursor-2',
        );
      };
      await controller.loadUnitDetails(key);
      history = controller.unitCallHistoryFor(key);
      expect(history.loaded, isTrue);
      expect(history.error, isNull);
      expect(history.entries, hasLength(1));
      expect(history.cursor, 'cursor-2');

      bridge.callsQueryHandler = (query) async {
        return const CallsQueryResult(error: 'older calls off');
      };
      await controller.loadMoreUnitCalls(key);
      history = controller.unitCallHistoryFor(key);
      expect(history.loaded, isTrue);
      expect(history.loading, isFalse);
      expect(history.loadingMore, isFalse);
      expect(history.error, 'older calls off');
      expect(history.cursor, 'cursor-2');
      expect(history.hasMore, isTrue);
      expect(history.entries, hasLength(1));

      // A failed page keeps the cursor, so loading more can be retried.
      bridge.callsQueryHandler = (query) async {
        return CallsQueryResult(
          entries: <Map<String, dynamic>>[
            unitCallJson(path: 'call-2', startMs: 1000),
          ],
        );
      };
      await controller.loadMoreUnitCalls(key);
      history = controller.unitCallHistoryFor(key);
      expect(history.error, isNull);
      expect(history.cursor, isNull);
      expect(history.hasMore, isFalse);
      expect(history.entries.map((entry) => entry.path).toList(), <String>[
        'call-1',
        'call-2',
      ]);
    },
  );

  test(
    'disconnect invalidates unit call history and stale responses',
    () async {
      final bridge = FakeRecorderBridge();
      final controller = AppController(
        bridge,
        initialCatalogue: buildTestCatalogue(),
      );
      addTearDown(controller.dispose);
      controller.start();
      bridge.setConnection(connected: true, access: 'control');
      const key = UnitKey(7, 7187);

      final completer = Completer<CallsQueryResult>();
      bridge.callsQueryHandler = (query) => completer.future;
      final pending = controller.loadUnitDetails(key);
      await pumpEventQueue();
      expect(controller.unitCallHistoryFor(key).loading, isTrue);

      bridge.setConnection(connected: false);
      await pumpEventQueue();
      expect(controller.unitCallHistoryFor(key).loading, isFalse);
      expect(controller.unitCallHistoryFor(key).entries, isEmpty);
      expect(controller.unitCallHistories, isEmpty);

      completer.complete(
        CallsQueryResult(
          entries: <Map<String, dynamic>>[
            unitCallJson(path: 'stale', startMs: 1000),
          ],
          next: 'stale-cursor',
        ),
      );
      await pending;
      expect(controller.unitCallHistoryFor(key).entries, isEmpty);
      expect(controller.unitCallHistoryFor(key).cursor, isNull);

      bridge.setConnection(connected: true, access: 'control');
      await pumpEventQueue();
      bridge.callsQueryHandler = (query) async {
        return CallsQueryResult(
          entries: <Map<String, dynamic>>[
            unitCallJson(path: 'fresh', startMs: 2000),
          ],
          next: 'fresh-cursor',
        );
      };
      await controller.loadUnitDetails(key);
      final history = controller.unitCallHistoryFor(key);
      expect(history.loaded, isTrue);
      expect(history.entries.map((entry) => entry.path).toList(), <String>[
        'fresh',
      ]);
      expect(history.cursor, 'fresh-cursor');

      // A greeting reset also clears the cache.
      bridge.emitMessage(readFixture('greeting-config.json'));
      await pumpEventQueue();
      expect(controller.unitCallHistoryFor(key).entries, isEmpty);
      expect(controller.unitCallHistories, isEmpty);
    },
  );
}

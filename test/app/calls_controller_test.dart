import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/api/recorder_bridge.dart';
import 'package:trp_quick_edit/app/app_controller.dart';
import 'package:trp_quick_edit/domain/calls.dart';
import 'package:trp_quick_edit/domain/talkgroups.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/storage/avoided_talkgroups.dart';
import 'package:trp_quick_edit/storage/preferences.dart';

import '../support/fake_recorder_bridge.dart';
import '../support/test_catalogue.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

Map<String, dynamic> makeHistoryEntry({
  required String path,
  required int startMs,
  int callNum = 1,
  String? transmissionId,
  List<int> units = const <int>[123],
  int talkgroup = 101,
  String talkgroupTag = 'Dispatch',
}) {
  return <String, dynamic>{
    'path': path,
    'audio': true,
    'json': true,
    'record': <String, dynamic>{
      'call_num': callNum,
      'transmission_id': transmissionId ?? 'test-$talkgroup-$startMs',
      'system_id': 7,
      'short_name': 'test',
      'start_time_ms': startMs,
      'stop_time_ms': startMs + 2000,
      'call_length_ms': 2000,
      'talkgroup': talkgroup,
      'talkgroup_tag': talkgroupTag,
      'srcList': <Map<String, dynamic>>[
        for (var index = 0; index < units.length; index += 1)
          <String, dynamic>{
            'src': units[index],
            'pos': index.toDouble(),
            'signal_system': '',
            'tag_ota': '',
          },
      ],
    },
  };
}

AppController startController(
  FakeRecorderBridge bridge, {
  PreferenceStorage? storage,
}) {
  final controller = AppController(
    bridge,
    storage: storage,
    initialCatalogue: buildTestCatalogue(),
  );
  addTearDown(controller.dispose);
  controller.start();
  bridge.setConnection(connected: true, access: 'control');
  return controller;
}

void main() {
  test('greeting history fills completed calls, next cursor and dropped calls '
      'and updates the catalogue once per transmission', () async {
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge);

    final history = readFixture('greeting-history.json');
    bridge.emitMessage(<String, dynamic>{
      ...history,
      'next': 'cursor-next',
      'dropped': <Map<String, dynamic>>[
        <String, dynamic>{
          'callNum': 99,
          'system': 'test',
          'talkgroup': 102,
          'alphaTag': 'Ops',
          'stage': 'notSaved',
          'why': 'short',
        },
      ],
    });
    await pumpEventQueue();

    expect(controller.calls.active, isEmpty);
    expect(controller.calls.completed.visible, hasLength(3));
    expect(
      controller.calls.completed.visible.map((entry) => entry.path).first,
      'test/2026/12/28/102-1798464335_851037500',
    );
    expect(controller.calls.completed.cursor, 'cursor-next');
    expect(controller.calls.completed.hasMore, isTrue);
    expect(controller.calls.dropped, hasLength(1));
    expect(controller.calls.dropped.single.alphaTag, 'Ops');
    expect(controller.calls.dropped.single.why, 'short');

    // The two copies share a transmission_id and count once for unit 7187.
    final unit = controller.catalogue.unit(const UnitKey(7, 7187));
    expect(unit, isNotNull);
    expect(unit!.transmissions, 1);
    expect(
      controller.catalogue.resolveName(const UnitKey(7, 7187)).otaAlias,
      'OTA 7187',
    );
  });

  test('status keeps recording calls only and concluded replaces the active '
      'entry before listeners run', () async {
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge);

    bridge.emitMessage(<String, dynamic>{
      'type': 'status',
      'status': <String, dynamic>{
        'nowS': 120.5,
        'calls': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 5,
            'system': 0,
            'system_id': 7,
            'short_name': 'test',
            'state': 'recording',
            'startS': 100,
            'talkgroup': 101,
            'alphaTag': 'Dispatch',
            'transmission_id': 'test-101-123000',
            'sources': <int>[123, 123],
          },
          <String, dynamic>{
            'id': 6,
            'system': 0,
            'system_id': 7,
            'state': 'monitoring',
            'startS': 101,
            'talkgroup': 102,
            'reason': 'encrypted',
            'sources': <int>[291],
          },
        ],
      },
    });
    await pumpEventQueue();

    expect(controller.statusNowS, 120.5);
    expect(controller.calls.active, hasLength(1));
    expect(controller.calls.active.single.callId, 5);
    expect(controller.calls.active.single.sources, <int>[123, 123]);

    var sawUpdatedSnapshot = false;
    controller.addListener(() {
      if (controller.calls.completed.pending.isNotEmpty) {
        sawUpdatedSnapshot =
            controller.calls.active.isEmpty &&
            controller.catalogue
                    .resolveName(const UnitKey(7, 123))
                    .currentName ==
                'Medic 13' &&
            controller.catalogue.unit(const UnitKey(7, 123))!.transmissions ==
                6;
      }
    });

    final concluded = makeHistoryEntry(
      path: 'test/2026/12/28/101-123000',
      startMs: 123000,
      callNum: 5,
      transmissionId: 'test-101-123000',
      units: const <int>[123],
    );
    bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': concluded,
    });
    await pumpEventQueue();

    expect(sawUpdatedSnapshot, isTrue);
    expect(controller.calls.active, isEmpty);
    expect(controller.calls.completed.visible, isEmpty);
    expect(controller.calls.completed.pending, hasLength(1));
    expect(
      controller.calls.completed.pending.single.path,
      'test/2026/12/28/101-123000',
    );
    expect(controller.catalogue.unit(const UnitKey(7, 123))!.transmissions, 6);

    controller.loadNewCalls();
    expect(controller.calls.completed.pending, isEmpty);
    expect(controller.calls.completed.visible, hasLength(1));
    expect(
      controller.calls.completed.visible.single.path,
      'test/2026/12/28/101-123000',
    );

    // A duplicate conclusion does not add another completed row or count.
    bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': concluded,
    });
    await pumpEventQueue();
    expect(controller.calls.completed.pending, isEmpty);
    expect(controller.calls.completed.visible, hasLength(1));
    expect(controller.catalogue.unit(const UnitKey(7, 123))!.transmissions, 6);
  });

  test('loadOlderCalls pages through greeting history then the query cursor, '
      'deduplicates pages and keeps the list on errors', () async {
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge);

    final entries = <Map<String, dynamic>>[
      for (var index = 0; index < 250; index += 1)
        makeHistoryEntry(
          path: 'call-$index',
          startMs: 1000000 - index,
          callNum: index + 1,
        ),
    ];
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': entries,
      'next': 'cursor-1',
      'dropped': <Object>[],
    });
    await pumpEventQueue();

    expect(controller.calls.completed.visible, hasLength(100));
    expect(controller.calls.completed.historyQueue, hasLength(150));

    await controller.loadOlderCalls();
    expect(controller.calls.completed.visible, hasLength(200));
    expect(bridge.callsQueries, isEmpty);
    await controller.loadOlderCalls();
    expect(controller.calls.completed.visible, hasLength(250));
    expect(bridge.callsQueries, isEmpty);

    bridge.callsQueryHandler = (query) async {
      return CallsQueryResult(
        entries: <Map<String, dynamic>>[
          // A duplicate of an existing row and one genuinely older page row.
          makeHistoryEntry(
            path: 'call-249',
            startMs: 1000000 - 249,
            callNum: 250,
          ),
          makeHistoryEntry(path: 'older-1', startMs: 1, callNum: 251),
        ],
        next: 'cursor-2',
      );
    };
    await controller.loadOlderCalls();
    expect(bridge.callsQueries, hasLength(1));
    expect(bridge.callsQueries.single.cursor, 'cursor-1');
    expect(bridge.callsQueries.single.limit, 100);
    expect(controller.calls.completed.visible, hasLength(251));
    expect(controller.calls.completed.cursor, 'cursor-2');
    expect(
      controller.calls.completed.visible.map((entry) => entry.path),
      contains('older-1'),
    );

    final loadedPaths = controller.calls.completed.visible
        .map((entry) => entry.path)
        .toList();
    bridge.callsQueryHandler = (query) async {
      return const CallsQueryResult(error: 'the call store is off');
    };
    await controller.loadOlderCalls();
    expect(controller.calls.completed.loadingOlder, isFalse);
    expect(controller.calls.completed.cursor, 'cursor-2');
    expect(controller.calls.completed.olderError, 'the call store is off');
    expect(
      controller.calls.completed.visible.map((entry) => entry.path).toList(),
      loadedPaths,
    );

    bridge.callsQueryHandler = (query) async {
      throw const RecorderBridgeException('Connection closed');
    };
    await controller.loadOlderCalls();
    expect(controller.calls.completed.cursor, 'cursor-2');
    expect(controller.calls.completed.olderError, 'Connection closed');
    expect(controller.calls.completed.visible, hasLength(251));
  });

  test('callDropped removes its active call and adds a dropped notice without '
      'removing completed calls', () async {
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge);
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeHistoryEntry(path: 'existing', startMs: 5000, callNum: 1),
      ],
    });
    bridge.emitMessage(<String, dynamic>{
      'type': 'status',
      'status': <String, dynamic>{
        'nowS': 10,
        'calls': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 9,
            'system_id': 7,
            'state': 'recording',
            'startS': 5,
            'sources': <int>[123],
          },
        ],
      },
    });
    await pumpEventQueue();
    expect(controller.calls.active, hasLength(1));

    bridge.emitMessage(<String, dynamic>{
      'type': 'callDropped',
      'callNum': 9,
      'system': 'test',
      'talkgroup': 101,
      'alphaTag': 'Dispatch',
      'stage': 'notSaved',
      'why': 'writeFailed',
      'detail': 'disk full',
    });
    await pumpEventQueue();

    expect(controller.calls.active, isEmpty);
    expect(controller.calls.completed.visible, hasLength(1));
    expect(controller.calls.dropped, hasLength(1));
    expect(controller.calls.dropped.single.callNum, 9);
    expect(controller.calls.dropped.single.why, 'writeFailed');
  });

  test('avoiding talkgroups filters visible, pending and future pages and '
      'persists across controllers', () async {
    final storage = MemoryPreferenceStorage();
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge, storage: storage);
    const fireKey = TalkgroupKey(7, 101);
    const opsKey = TalkgroupKey(7, 102);

    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeHistoryEntry(
          path: 'fire-old',
          startMs: 1000,
          talkgroup: 101,
          talkgroupTag: 'Fire Dispatch',
        ),
        makeHistoryEntry(
          path: 'ops-old',
          startMs: 2000,
          talkgroup: 102,
          talkgroupTag: 'Ops',
        ),
      ],
      'next': 'cursor-1',
    });
    await pumpEventQueue();
    expect(controller.calls.completed.visible, hasLength(2));
    expect(controller.knownTalkgroups, contains(fireKey));
    expect(controller.talkgroupLabel(fireKey), 'Fire Dispatch');

    controller.avoidTalkgroup(fireKey);
    expect(controller.avoidedTalkgroups, contains(fireKey));
    expect(
      controller.calls.completed.visible.map((entry) => entry.path),
      <String>['ops-old'],
    );
    await pumpEventQueue();
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      <TalkgroupKey>{fireKey},
    );

    // A conclusion for an avoided talkgroup is still counted in the catalogue
    // and clears any active call, but is not listed or pending.
    bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeHistoryEntry(
        path: 'fire-live',
        startMs: 3000,
        talkgroup: 101,
        talkgroupTag: 'Fire Dispatch',
      ),
    });
    await pumpEventQueue();
    expect(controller.calls.completed.pending, isEmpty);
    expect(
      controller.calls.completed.visible.map((entry) => entry.path),
      <String>['ops-old'],
    );

    // An avoided talkgroup from a query page is filtered too.
    bridge.callsQueryHandler = (query) async {
      return CallsQueryResult(
        entries: <Map<String, dynamic>>[
          makeHistoryEntry(
            path: 'fire-page',
            startMs: 500,
            talkgroup: 101,
            talkgroupTag: 'Fire Dispatch',
          ),
          makeHistoryEntry(
            path: 'ops-page',
            startMs: 400,
            talkgroup: 102,
            talkgroupTag: 'Ops',
          ),
        ],
      );
    };
    await controller.loadOlderCalls();
    expect(
      controller.calls.completed.visible.map((entry) => entry.path),
      <String>['ops-old', 'ops-page'],
    );

    // A fresh controller on the same storage applies the persisted avoid list
    // to the next greeting.
    final reloadedBridge = FakeRecorderBridge();
    final reloaded = startController(reloadedBridge, storage: storage);
    reloadedBridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeHistoryEntry(
          path: 'fire-reloaded',
          startMs: 4000,
          talkgroup: 101,
          talkgroupTag: 'Fire Dispatch',
        ),
        makeHistoryEntry(
          path: 'ops-reloaded',
          startMs: 3000,
          talkgroup: 102,
          talkgroupTag: 'Ops',
        ),
      ],
    });
    await pumpEventQueue();
    expect(reloaded.avoidedTalkgroups, <TalkgroupKey>{fireKey});
    expect(
      reloaded.calls.completed.visible.map((entry) => entry.path),
      <String>['ops-reloaded'],
    );

    reloaded.allowTalkgroup(fireKey);
    expect(reloaded.avoidedTalkgroups, isEmpty);
    expect(
      reloaded.calls.completed.visible.map((entry) => entry.path),
      <String>['ops-reloaded'],
    );
    await pumpEventQueue();
    expect(
      decodeAvoidedTalkgroups(storage.readString(avoidedTalkgroupsStorageKey)),
      isEmpty,
    );
    expect(opsKey.talkgroupId, 102);
  });

  test(
    'loadNewCalls applies the 100-call cap until older calls are requested',
    () async {
      final bridge = FakeRecorderBridge();
      final controller = startController(bridge);
      bridge.emitMessage(<String, dynamic>{
        'type': 'history',
        'entries': <Map<String, dynamic>>[
          for (var index = 0; index < 100; index += 1)
            makeHistoryEntry(
              path: 'call-$index',
              startMs: 100000 - index,
              callNum: index + 1,
            ),
        ],
      });
      await pumpEventQueue();
      expect(controller.calls.completed.visible, hasLength(100));

      bridge.emitMessage(<String, dynamic>{
        'type': 'concluded',
        'entry': makeHistoryEntry(
          path: 'live-new',
          startMs: 200000,
          callNum: 200,
        ),
      });
      await pumpEventQueue();
      expect(controller.calls.completed.visible, hasLength(100));
      expect(controller.calls.completed.pending, hasLength(1));

      controller.loadNewCalls();
      expect(controller.calls.completed.pending, isEmpty);
      expect(controller.calls.completed.visible, hasLength(100));
      expect(controller.calls.completed.visible.first.path, 'live-new');
      expect(controller.calls.completed.historyQueue, isNotEmpty);

      await controller.loadOlderCalls();
      expect(controller.calls.completed.requestedMoreCalls, isTrue);
      expect(controller.calls.completed.visible.length, greaterThan(100));
    },
  );

  test('a fresh greeting replaces calls and resets pagination', () async {
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge);
    bridge.setHello(
      RecorderHello.fromMessage(<String, dynamic>{
        'type': 'hello',
        'version': '0.9.0',
        'access': 'control',
      }),
    );
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeHistoryEntry(path: 'old', startMs: 1000),
      ],
      'next': 'old-cursor',
    });
    await pumpEventQueue();
    expect(controller.calls.completed.visible, hasLength(1));

    bridge.setConnection(connected: false);
    await pumpEventQueue();
    expect(controller.calls.completed.visible, hasLength(1));

    bridge.emitMessage(<String, dynamic>{
      'type': 'config',
      'config': <String, dynamic>{
        'systems': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 7,
            'shortName': 'test',
            'name': 'Test System',
          },
        ],
      },
    });
    await pumpEventQueue();
    expect(controller.calls.completed.visible, isEmpty);
    expect(controller.calls.completed.cursor, isNull);

    bridge.setConnection(connected: true, access: 'control');
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeHistoryEntry(path: 'new', startMs: 2000),
      ],
      'next': 'new-cursor',
    });
    await pumpEventQueue();
    expect(
      controller.calls.completed.visible.map((entry) => entry.path),
      <String>['new'],
    );
    expect(controller.calls.completed.cursor, 'new-cursor');
  });

  test(
    'catalogue labels follow live updates and loaded state resets',
    () async {
      final bridge = FakeRecorderBridge();
      final controller = startController(bridge);
      expect(controller.catalogueLoaded, isTrue);
      const key = TalkgroupKey(7, 101);
      expect(controller.talkgroupLabel(key), 'Fire Dispatch');
      expect(controller.systemShortName(7), 'test');
      expect(controller.systemShortName(99), 'System 99');
      expect(
        controller.talkgroupLabel(const TalkgroupKey(7, 999)),
        'Talkgroup 999',
      );

      final untagged = CallEntry.fromJson(<String, dynamic>{
        'path': 'untagged',
        'record': <String, dynamic>{
          'system_id': 7,
          'short_name': 'test',
          'start_time_ms': 1000,
          'talkgroup': 101,
          'srcList': <Map<String, dynamic>>[],
        },
      });
      expect(controller.callTalkgroupLabel(untagged), 'Fire Dispatch');

      bridge.emitMessage(<String, dynamic>{
        'type': 'talkgroups',
        'system': 'test',
        'talkgroups': <Map<String, dynamic>>[
          <String, dynamic>{'number': 101, 'alphaTag': 'Fire Ops'},
        ],
      });
      await pumpEventQueue();
      expect(controller.talkgroupLabel(key), 'Fire Ops');
      expect(controller.callTalkgroupLabel(untagged), 'Fire Ops');

      bridge.setConnection(connected: false);
      await pumpEventQueue();
      bridge.emitMessage(<String, dynamic>{
        'type': 'config',
        'config': <String, dynamic>{
          'systems': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 7,
              'shortName': 'test',
              'name': 'Test System',
            },
          ],
        },
      });
      await pumpEventQueue();
      expect(controller.catalogueLoaded, isFalse);

      bridge.emitMessage(<String, dynamic>{
        'type': 'talkgroups',
        'system': 'test',
        'talkgroups': <Map<String, dynamic>>[
          <String, dynamic>{'number': 101, 'alphaTag': 'Fire Updated'},
        ],
      });
      await pumpEventQueue();
      expect(controller.catalogueLoaded, isTrue);
      expect(controller.talkgroupLabel(key), 'Fire Updated');

      final freshBridge = FakeRecorderBridge();
      final fresh = AppController(freshBridge);
      addTearDown(fresh.dispose);
      expect(fresh.catalogueLoaded, isFalse);
    },
  );

  test(
    'hide named calls is session-only and survives greeting resets',
    () async {
      final bridge = FakeRecorderBridge();
      final controller = startController(bridge);
      expect(controller.hideNamedCalls, isFalse);
      controller.toggleHideNamedCalls();
      expect(controller.hideNamedCalls, isTrue);

      bridge.setConnection(connected: false);
      await pumpEventQueue();
      bridge.emitMessage(<String, dynamic>{
        'type': 'config',
        'config': <String, dynamic>{
          'systems': <Map<String, dynamic>>[
            <String, dynamic>{'id': 7, 'shortName': 'test'},
          ],
        },
      });
      await pumpEventQueue();
      expect(controller.catalogueLoaded, isFalse);
      expect(controller.hideNamedCalls, isTrue);

      bridge.emitMessage(<String, dynamic>{
        'type': 'talkgroups',
        'system': 'test',
        'talkgroups': <Map<String, dynamic>>[
          <String, dynamic>{'number': 101, 'alphaTag': 'Fire Dispatch'},
        ],
      });
      await pumpEventQueue();
      expect(controller.catalogueLoaded, isTrue);
      expect(controller.hideNamedCalls, isTrue);

      controller.setHideNamedCalls(false);
      expect(controller.hideNamedCalls, isFalse);
    },
  );

  test('clearCalls drops a stale in-flight older page and keeps pending calls '
      'until the next Load N Calls', () async {
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge);
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        for (var index = 0; index < 100; index += 1)
          makeHistoryEntry(
            path: 'call-$index',
            startMs: 100000 - index,
            callNum: index + 1,
          ),
      ],
      'next': 'cursor-1',
    });
    await pumpEventQueue();

    final completer = Completer<CallsQueryResult>();
    bridge.callsQueryHandler = (query) => completer.future;
    final loading = controller.loadOlderCalls();
    await pumpEventQueue();
    expect(controller.calls.completed.loadingOlder, isTrue);

    bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeHistoryEntry(
        path: 'pending-before',
        startMs: 500000,
        callNum: 500,
      ),
    });
    await pumpEventQueue();
    expect(controller.calls.completed.pending, hasLength(1));

    controller.clearCalls();
    expect(controller.calls.completed.visible, isEmpty);
    expect(controller.calls.completed.historyQueue, isEmpty);
    expect(controller.calls.completed.cursor, isNull);
    expect(controller.calls.completed.loadingOlder, isFalse);
    expect(controller.calls.completed.olderError, isNull);
    expect(controller.calls.completed.pending, hasLength(1));

    completer.complete(
      CallsQueryResult(
        entries: <Map<String, dynamic>>[
          makeHistoryEntry(path: 'stale-older', startMs: 1, callNum: 999),
        ],
        next: 'cursor-2',
      ),
    );
    await loading;
    expect(controller.calls.completed.visible, isEmpty);
    expect(controller.calls.completed.cursor, isNull);
    expect(controller.calls.completed.olderError, isNull);

    // Pending calls keep arriving and stay hidden until Load N Calls.
    bridge.emitMessage(<String, dynamic>{
      'type': 'concluded',
      'entry': makeHistoryEntry(
        path: 'pending-after',
        startMs: 600000,
        callNum: 501,
      ),
    });
    await pumpEventQueue();
    expect(controller.calls.completed.visible, isEmpty);
    expect(
      controller.calls.completed.pending.map((entry) => entry.path),
      containsAll(<String>['pending-before', 'pending-after']),
    );

    controller.loadNewCalls();
    expect(controller.calls.completed.pending, isEmpty);
    expect(
      controller.calls.completed.visible.map((entry) => entry.path),
      containsAll(<String>['pending-before', 'pending-after']),
    );
  });

  test('clearCalls stops playback for calls no longer present and keeps other '
      'state', () async {
    final storage = MemoryPreferenceStorage();
    final bridge = FakeRecorderBridge();
    final controller = startController(bridge, storage: storage);
    bridge.emitMessage(<String, dynamic>{
      'type': 'history',
      'entries': <Map<String, dynamic>>[
        makeHistoryEntry(path: 'playing', startMs: 5000, callNum: 1),
      ],
      'dropped': <Map<String, dynamic>>[
        <String, dynamic>{
          'callNum': 42,
          'system': 'test',
          'talkgroup': 101,
          'alphaTag': 'Dispatch',
          'stage': 'notSaved',
          'why': 'short',
        },
      ],
    });
    await pumpEventQueue();
    const key = TalkgroupKey(7, 102);
    controller.avoidTalkgroup(key);
    final entry = controller.calls.completed.visible.single;
    controller.playback.play(entry);
    expect(controller.playback.activePath, 'playing');
    expect(controller.playback.isPlaying, isTrue);

    controller.clearCalls();
    expect(controller.playback.activePath, isNull);
    expect(controller.playback.isPlaying, isFalse);
    expect(bridge.audioCalls.last['command'], 'stop');
    expect(controller.calls.completed.visible, isEmpty);
    expect(controller.calls.dropped, hasLength(1));
    expect(controller.avoidedTalkgroups, contains(key));
    expect(controller.catalogue.units, isNotEmpty);
  });
}

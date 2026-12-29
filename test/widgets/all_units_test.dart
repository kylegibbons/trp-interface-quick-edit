import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/app/app_controller.dart';
import 'package:trp_quick_edit/app/app_shell.dart';
import 'package:trp_quick_edit/domain/unit_columns.dart';
import 'package:trp_quick_edit/domain/unit_format.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/domain/unit_query.dart';
import 'package:trp_quick_edit/features/all_units/all_units_view.dart';
import 'package:trp_quick_edit/storage/preferences.dart';

import '../support/fake_recorder_bridge.dart';
import '../support/test_catalogue.dart';

void setSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> pumpEvents(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

Map<String, dynamic> makeUnitCallJson({
  required String path,
  required int startMs,
  int callNum = 1,
  int talkgroup = 101,
  String talkgroupTag = 'Fire Dispatch',
  List<int> units = const <int>[123],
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
      'stop_time_ms': startMs + 4000,
      'call_length_ms': 4000,
      'talkgroup': talkgroup,
      'talkgroup_tag': talkgroupTag,
      'srcList': <Map<String, dynamic>>[
        for (final unit in units) <String, dynamic>{'src': unit, 'pos': 0.0},
      ],
    },
  };
}

class TestHarness {
  TestHarness({
    required this.controller,
    required this.bridge,
    required this.storage,
  });

  final AppController controller;
  final FakeRecorderBridge bridge;
  final MemoryPreferenceStorage storage;
}

Future<TestHarness> pumpAllUnits(
  WidgetTester tester, {
  MemoryPreferenceStorage? storage,
  int extraUnits = 0,
  bool connected = true,
  String? access = 'control',
  SessionInfo? session,
}) async {
  final bridge = FakeRecorderBridge();
  if (session != null) {
    bridge.sessionResult = session;
  }
  final actualStorage = storage ?? MemoryPreferenceStorage();
  final controller = AppController(
    bridge,
    storage: actualStorage,
    initialCatalogue: buildTestCatalogue(extraUnits: extraUnits),
  );
  addTearDown(controller.dispose);
  controller.start();
  if (connected) {
    bridge.setConnection(connected: true, access: access);
  }
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: AllUnitsView(controller: controller)),
    ),
  );
  await tester.pump();
  return TestHarness(
    controller: controller,
    bridge: bridge,
    storage: actualStorage,
  );
}

void main() {
  testWidgets('shows unit rows with names, sources, aliases and counts', (
    tester,
  ) async {
    final harness = await pumpAllUnits(tester);
    final rows = harness.controller.filteredUnits;
    expect(rows.map((row) => row.key.unit).toList(), <int>[
      7,
      123,
      123,
      291,
      657,
      4003,
    ]);

    expect(find.byKey(const Key('unit-table-header')), findsOneWidget);
    expect(find.byKey(const Key('unit-row-7-123')), findsOneWidget);
    expect(find.text('Pattern name'), findsOneWidget);
    expect(find.text('Last talkgroup'), findsOneWidget);
    expect(find.text('Medic 13'), findsOneWidget);
    expect(find.text('explicit'), findsWidgets);
    expect(find.text('OTA 123'), findsOneWidget);
    expect(find.text('Test System'), findsWidgets);
    expect(find.text('Other System'), findsOneWidget);
    expect(find.text('Alpha 657'), findsOneWidget);
    expect(find.text('pattern'), findsOneWidget);
    expect(find.text('OTA'), findsOneWidget);
    // The Name cell only shows explicit names; inherited names have columns.
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-name-7-7')))).data,
      '',
    );
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-name-7-657')))).data,
      '',
    );
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-pattern-name-7-657'))))
          .data,
      'Pattern 57',
    );
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-last-talkgroup-7-123'))))
          .data,
      'Fire Dispatch',
    );
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-id-7-4003')))).data,
      '0xFA3',
    );
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-name-7-4003')))).data,
      'MDC Unit',
    );
  });

  testWidgets('sorts by ID, name and last heard and toggles direction', (
    tester,
  ) async {
    setSurface(tester, const Size(1400, 1000));
    final harness = await pumpAllUnits(tester);
    final controller = harness.controller;

    List<int> ids() => controller.filteredUnits.map((r) => r.key.unit).toList();

    expect(controller.unitQuery.sortColumn, UnitSortColumn.id);
    expect(controller.unitQuery.sortDirection, SortDirection.ascending);
    expect(ids(), <int>[7, 123, 123, 291, 657, 4003]);

    await tester.tap(find.byKey(const Key('header-id')));
    await tester.pump();
    expect(controller.unitQuery.sortDirection, SortDirection.descending);
    expect(ids(), <int>[4003, 657, 291, 123, 123, 7]);

    await tester.tap(find.byKey(const Key('header-name')));
    await tester.pump();
    expect(controller.unitQuery.sortColumn, UnitSortColumn.name);
    expect(controller.unitQuery.sortDirection, SortDirection.ascending);
    expect(
      controller.filteredUnits.map((r) => r.key.toString()).toList(),
      <String>['7:7', '8:123', '7:657', '7:291', '7:4003', '7:123'],
    );

    await tester.tap(find.byKey(const Key('header-pattern-name')));
    await tester.pump();
    expect(controller.unitQuery.sortColumn, UnitSortColumn.patternName);
    expect(controller.filteredUnits.last.key.toString(), '7:657');

    await tester.tap(find.byKey(const Key('header-pattern-name')));
    await tester.pump();
    expect(controller.unitQuery.sortDirection, SortDirection.descending);
    expect(controller.filteredUnits.first.key.toString(), '7:657');

    await tester.tap(find.byKey(const Key('header-last-talkgroup')));
    await tester.pump();
    expect(controller.unitQuery.sortColumn, UnitSortColumn.lastTalkgroup);
    expect(controller.filteredUnits.last.key.toString(), '7:291');

    await tester.tap(find.byKey(const Key('header-last-heard')));
    await tester.pump();
    expect(controller.unitQuery.sortColumn, UnitSortColumn.lastHeard);
    expect(ids().first, 7);
    // Missing last-heard stays last.
    expect(ids().last, 657);

    await tester.tap(find.byKey(const Key('header-last-heard')));
    await tester.pump();
    expect(controller.unitQuery.sortDirection, SortDirection.descending);
    expect(ids().first, 123);
    expect(ids().last, 657);
  });

  testWidgets('filters by system, explicit name status and search', (
    tester,
  ) async {
    final harness = await pumpAllUnits(tester);
    final controller = harness.controller;

    controller.setSystemFilter(8);
    await tester.pump();
    expect(controller.filteredUnits.map((r) => r.key.toString()), <String>[
      '8:123',
    ]);
    expect(find.byKey(const Key('unit-row-8-123')), findsOneWidget);
    expect(find.byKey(const Key('unit-row-7-123')), findsNothing);

    controller.setSystemFilter(null);
    controller.setNameFilter(UnitNameFilter.named);
    await tester.pump();
    expect(controller.filteredUnits.every((r) => r.name.hasExplicit), isTrue);

    controller.setNameFilter(UnitNameFilter.unnamed);
    await tester.pump();
    expect(
      controller.filteredUnits.map((r) => r.key.toString()).toSet(),
      <String>{'7:657', '8:123'},
    );

    controller.setNameFilter(UnitNameFilter.all);
    controller.setSearchText('ota');
    await tester.pump();
    expect(
      controller.filteredUnits.map((r) => r.key.toString()).toSet(),
      <String>{'7:123', '7:291'},
    );

    // Numeric search matches both decimal and HEX spellings; 0x restricts.
    controller.setSearchText('291');
    await tester.pump();
    expect(
      controller.filteredUnits.map((r) => r.key.toString()),
      contains('7:291'),
    );
    controller.setSearchText('0x291');
    await tester.pump();
    expect(controller.filteredUnits.single.key.toString(), '7:657');
    controller.setSearchText('0xfa3');
    await tester.pump();
    expect(controller.filteredUnits.single.key.toString(), '7:4003');
    controller.setSearchText('fire dispatch');
    await tester.pump();
    expect(controller.filteredUnits.single.key.toString(), '7:123');

    // The search field drives the same query.
    await tester.enterText(find.byKey(const Key('search-field')), 'Medic');
    await tester.pump();
    expect(controller.unitQuery.searchText, 'Medic');
    expect(controller.filteredUnits.single.key.toString(), '7:123');
  });

  testWidgets('decimal/HEX toggle formats IDs, MDC stays HEX and persists', (
    tester,
  ) async {
    final storage = MemoryPreferenceStorage();
    final harness = await pumpAllUnits(tester, storage: storage);
    final controller = harness.controller;

    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-id-7-123')))).data,
      '123',
    );
    await tester.tap(find.text('HEX'));
    await tester.pump();
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-id-7-123')))).data,
      '0x7B',
    );
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-id-7-4003')))).data,
      '0xFA3',
    );
    expect(controller.idFormat, UnitIdFormat.hex);

    final decoded = decodeAllUnitsPreferences(
      storage.readString(allUnitsPreferencesStorageKey),
    );
    expect(decoded.idFormat, UnitIdFormat.hex);
  });

  testWidgets('preferences load from storage and system filter ignores '
      'unconfigured ids', (tester) async {
    final storage = MemoryPreferenceStorage();
    await storage.writeString(
      allUnitsPreferencesStorageKey,
      encodeAllUnitsPreferences(
        const AllUnitsPreferences(
          systemId: 999,
          nameStatus: UnitNameFilter.named,
          searchText: 'Med',
          sortColumn: UnitSortColumn.name,
          sortDirection: SortDirection.descending,
          idFormat: UnitIdFormat.hex,
        ),
      ),
    );
    final harness = await pumpAllUnits(tester, storage: storage);
    final controller = harness.controller;
    expect(controller.allUnitsPreferences.systemId, isNull);
    expect(controller.allUnitsPreferences.nameStatus, UnitNameFilter.named);
    expect(controller.allUnitsPreferences.searchText, 'Med');
    expect(controller.unitQuery.sortColumn, UnitSortColumn.name);
    expect(controller.unitQuery.sortDirection, SortDirection.descending);
    expect(controller.idFormat, UnitIdFormat.hex);
    expect(find.text('Medic 13'), findsOneWidget);
  });

  testWidgets('incoming name edits update rows immediately', (tester) async {
    final harness = await pumpAllUnits(tester);
    final bridge = harness.bridge;

    bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 657,
      'name': 'Updated Alias',
    });
    await tester.pump();
    await tester.pump();
    expect(
      (tester.widget<Text>(find.byKey(const Key('unit-name-7-657')))).data,
      'Updated Alias',
    );
    expect(find.text('Updated Alias'), findsOneWidget);
  });

  testWidgets('row list builds lazily and keeps headers visible while '
      'scrolling', (tester) async {
    final harness = await pumpAllUnits(tester, extraUnits: 500);
    expect(harness.controller.filteredUnits.length, 506);
    // Only the visible slice of rows is built.
    expect(
      find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'unit-row-7-',
                ),
          )
          .evaluate()
          .length,
      lessThan(100),
    );
    expect(find.byKey(const Key('unit-table-header')), findsOneWidget);

    await tester.drag(
      find.byKey(const Key('unit-list')),
      const Offset(0, -300),
    );
    await tester.pump();
    expect(find.byKey(const Key('unit-table-header')), findsOneWidget);
  });

  testWidgets('phone width keeps table structure with horizontal scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpAllUnits(tester);
    expect(find.byKey(const Key('unit-table-header')), findsOneWidget);
    expect(find.byKey(const Key('unit-row-7-123')), findsOneWidget);

    final scrollable = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('unit-table-horizontal')),
    );
    final position = scrollable.controller!.position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(
      find.byKey(const Key('unit-table-horizontal')),
      const Offset(-300, 0),
    );
    await tester.pump();
    expect(scrollable.controller!.offset, greaterThan(0));
  });

  testWidgets(
    'phone edit sheet pauses playing unit call and resumes on cancel',
    (tester) async {
      setSurface(tester, const Size(400, 1200));
      final harness = await pumpAllUnits(tester);
      harness.bridge.callsQueryHandler = (query) async {
        return CallsQueryResult(
          entries: <Map<String, dynamic>>[
            makeUnitCallJson(
              path: 'phone-sheet-call',
              startMs: 1000,
              units: const <int>[123],
            ),
          ],
        );
      };

      await tester.tap(find.byKey(const Key('unit-id-7-123')));
      await pumpEvents(tester);
      final playFinder = find.byKey(const Key('call-play-phone-sheet-call'));
      await tester.ensureVisible(playFinder);
      await tester.pump();
      await tester.tap(playFinder);
      await tester.pump();
      expect(
        harness.controller.playback.isPlayingPath('phone-sheet-call'),
        isTrue,
      );

      final nameCell = find.byKey(const Key('unit-name-cell-7-123'));
      await tester.ensureVisible(nameCell);
      await tester.pump();
      await tester.tap(nameCell);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unit-editor-sheet')), findsOneWidget);
      expect(harness.controller.playback.isPlaying, isFalse);

      await tester.tap(find.byKey(const Key('editor-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unit-editor-sheet')), findsNothing);
      expect(
        harness.controller.playback.isPlayingPath('phone-sheet-call'),
        isTrue,
      );
    },
  );

  testWidgets('shell at phone width shows the All Units tab without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final harness = await pumpAllUnits(tester);
    await tester.pumpWidget(AppShell(controller: harness.controller));
    await tester.pump();
    await tester.pump();
    expect(find.text('All Units'), findsOneWidget);
    await tester.tap(find.text('All Units'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-table-header')), findsOneWidget);
    expect(find.byKey(const Key('unit-row-7-123')), findsOneWidget);
  });

  testWidgets('disconnected and listen access show notices and disable '
      'editing', (tester) async {
    final harness = await pumpAllUnits(
      tester,
      access: 'listen',
      session: const SessionInfo(auth: true, access: 'listen', user: null),
    );
    await tester.pumpWidget(AppShell(controller: harness.controller));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('access-notice')), findsOneWidget);
    expect(find.byKey(const Key('signin-link')), findsOneWidget);
    expect(find.text('/signin'), findsOneWidget);

    await tester.tap(find.text('All Units'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unit-name-cell-7-123')));
    await tester.pump();
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);

    harness.bridge.setConnection(connected: false);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('connection-notice')), findsOneWidget);
    expect(find.byKey(const Key('access-notice')), findsNothing);
  });

  testWidgets('columns resize, reorder and persist across reload', (
    tester,
  ) async {
    setSurface(tester, const Size(1400, 1000));
    final storage = MemoryPreferenceStorage();
    final harness = await pumpAllUnits(tester, storage: storage);
    final controller = harness.controller;

    expect(controller.allUnitsPreferences.columnOrder, defaultUnitColumnOrder);
    final defaultWidth = defaultUnitColumnOrder.fold<double>(
      0,
      (sum, column) => sum + column.defaultWidth,
    );
    expect(
      tester.widget<SizedBox>(find.byKey(const Key('unit-table-canvas'))).width,
      defaultWidth,
    );

    await tester.drag(
      find.byKey(const Key('column-resize-name')),
      const Offset(50, 0),
    );
    await tester.pump();
    final resizedWidth =
        controller.allUnitsPreferences.columnWidths[UnitColumn.name]!;
    expect(resizedWidth, greaterThan(UnitColumn.name.defaultWidth));
    expect(resizedWidth, lessThanOrEqualTo(UnitColumn.name.maxWidth));
    final expectedWidth =
        defaultWidth + (resizedWidth - UnitColumn.name.defaultWidth);
    expect(
      tester.widget<SizedBox>(find.byKey(const Key('unit-table-canvas'))).width,
      closeTo(expectedWidth, 0.01),
    );

    await tester.drag(
      find.byKey(const Key('column-resize-id')),
      const Offset(-1000, 0),
    );
    await tester.pump();
    expect(
      controller.allUnitsPreferences.columnWidths[UnitColumn.id],
      UnitColumn.id.minWidth,
    );

    await dragHeaderColumn(tester, UnitColumn.name, UnitColumn.patternName);
    expect(
      controller.allUnitsPreferences.columnOrder.take(3).toList(),
      <UnitColumn>[UnitColumn.id, UnitColumn.patternName, UnitColumn.name],
    );
    expect(
      tester.getTopLeft(find.byKey(const Key('header-column-patternName'))).dx,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('header-column-name'))).dx,
      ),
    );

    await tester.pump();
    await tester.pump();
    final decoded = decodeAllUnitsPreferences(
      storage.readString(allUnitsPreferencesStorageKey),
    );
    expect(decoded.columnOrder, controller.allUnitsPreferences.columnOrder);
    expect(
      decoded.columnWidths[UnitColumn.name],
      controller.allUnitsPreferences.columnWidths[UnitColumn.name],
    );
    expect(decoded.columnWidths[UnitColumn.id], UnitColumn.id.minWidth);

    final reloaded = await pumpAllUnits(tester, storage: storage);
    expect(
      reloaded.controller.allUnitsPreferences.columnOrder,
      controller.allUnitsPreferences.columnOrder,
    );
    expect(
      reloaded.controller.allUnitsPreferences.columnWidths[UnitColumn.name],
      resizedWidth,
    );
    expect(
      reloaded.controller.allUnitsPreferences.columnWidths[UnitColumn.id],
      UnitColumn.id.minWidth,
    );
    expect(
      tester.getTopLeft(find.byKey(const Key('header-column-patternName'))).dx,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('header-column-name'))).dx,
      ),
    );
  });

  testWidgets(
    'rows expand one at a time and name or header taps do not toggle',
    (tester) async {
      setSurface(tester, const Size(1400, 1400));
      final harness = await pumpAllUnits(tester);

      await tester.tap(find.byKey(const Key('unit-system-7-123')));
      await pumpEvents(tester);
      expect(find.byKey(const Key('unit-details-7-123')), findsOneWidget);

      await tester.tap(find.byKey(const Key('unit-system-7-291')));
      await pumpEvents(tester);
      expect(find.byKey(const Key('unit-details-7-123')), findsNothing);
      expect(find.byKey(const Key('unit-details-7-291')), findsOneWidget);

      await tester.tap(find.byKey(const Key('unit-system-7-291')));
      await pumpEvents(tester);
      expect(find.byKey(const Key('unit-details-7-291')), findsNothing);

      // Header controls do not collapse an expanded row.
      await tester.tap(find.byKey(const Key('unit-system-7-291')));
      await pumpEvents(tester);
      await tester.tap(find.byKey(const Key('header-id')));
      await tester.pump();
      expect(find.byKey(const Key('unit-details-7-291')), findsOneWidget);
      expect(
        harness.controller.unitQuery.sortDirection,
        SortDirection.descending,
      );

      // The inline name editor does not toggle expansion.
      await tester.tap(find.byKey(const Key('unit-name-cell-7-291')));
      await tester.pump();
      expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
      expect(find.byKey(const Key('unit-details-7-291')), findsOneWidget);
    },
  );

  testWidgets('clicking a name cell while collapsed opens the editor only', (
    tester,
  ) async {
    await pumpAllUnits(tester);
    await tester.tap(find.byKey(const Key('unit-name-cell-7-123')));
    await tester.pump();
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(find.byKey(const Key('unit-details-7-123')), findsNothing);
  });

  testWidgets(
    'expanded details show talkgroups, calls, pagination and playback',
    (tester) async {
      setSurface(tester, const Size(1200, 1600));
      final harness = await pumpAllUnits(tester);
      final bridge = harness.bridge;
      final controller = harness.controller;

      bridge.radioQueryHandler = (query) {
        if (query['what'] == 'unit') {
          return <String, dynamic>{
            'type': 'radioResult',
            'what': 'unit',
            'system': 'test',
            'unit': 123,
            'row': <String, dynamic>{'unit': 123, 'last': 1000, 'tx': 5},
            'recent': <Map<String, dynamic>>[
              <String, dynamic>{
                'tg': 101,
                'alphaTag': 'Fire Dispatch',
                't': 950,
                'secs': 2.0,
              },
            ],
            'tgs': <Map<String, dynamic>>[
              <String, dynamic>{'tg': 101, 'alphaTag': 'Fire Dispatch', 'n': 3},
              <String, dynamic>{'tg': 102, 'alphaTag': 'Ops', 'n': 1},
            ],
          };
        }
        return <String, dynamic>{
          'type': 'radioResult',
          'what': query['what'],
          'system': query['system'],
        };
      };

      final callNew = makeUnitCallJson(
        path: 'unit-call-new',
        startMs: 5000,
        callNum: 2,
      );
      final callOld = makeUnitCallJson(
        path: 'unit-call-old',
        startMs: 4000,
        callNum: 1,
        talkgroup: 102,
        talkgroupTag: 'Ops',
        units: const <int>[123, 291],
      );
      var page = 0;
      bridge.callsQueryHandler = (query) async {
        page += 1;
        if (page == 1) {
          return CallsQueryResult(
            entries: <Map<String, dynamic>>[callNew, callOld],
            next: 'page-2',
          );
        }
        return CallsQueryResult(
          entries: <Map<String, dynamic>>[
            callNew,
            makeUnitCallJson(
              path: 'unit-call-older',
              startMs: 3000,
              callNum: 0,
              units: const <int>[123],
            ),
          ],
        );
      };

      await tester.tap(find.byKey(const Key('unit-system-7-123')));
      await pumpEvents(tester);

      expect(bridge.radioQueries.last, <String, dynamic>{
        'what': 'unit',
        'system': 'test',
        'key': 123,
      });
      expect(bridge.callsQueries, hasLength(1));
      expect(bridge.callsQueries.single.system, 'test');
      expect(bridge.callsQueries.single.unit, 123);
      expect(bridge.callsQueries.single.cursor, isNull);
      expect(bridge.callsQueries.single.limit, 5);

      expect(find.byKey(const Key('unit-details-7-123')), findsOneWidget);
      expect(find.text('Last talkgroup: Fire Dispatch'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('unit-details-talkgroup-7-123-101')),
            )
            .data,
        'Fire Dispatch · 3',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('unit-details-talkgroup-7-123-102')),
            )
            .data,
        'Ops · 1',
      );
      expect(
        find.byKey(const Key('call-timeline-view-unit-call-new')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('call-timeline-view-unit-call-old')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('unit-details-load-more-7-123')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('call-play-unit-call-new')));
      await tester.pump();
      expect(bridge.audioCalls.last, <String, dynamic>{
        'command': 'play',
        'callId': 'unit-call-new',
        'url': bridge.callUrlResult,
      });
      expect(controller.playback.isPlayingPath('unit-call-new'), isTrue);

      await tester.tap(find.byKey(const Key('call-play-unit-call-new')));
      await tester.pump();
      expect(bridge.audioCalls.last, <String, dynamic>{'command': 'pause'});
      expect(controller.playback.isPlaying, isFalse);

      await tester.tap(
        find.byKey(const Key('call-timeline-axis-unit-call-new')),
      );
      await tester.pump();
      expect(bridge.audioCalls.last['command'], 'seek');

      await tester.ensureVisible(
        find.byKey(const Key('unit-details-load-more-7-123')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('unit-details-load-more-7-123')));
      await pumpEvents(tester);

      expect(bridge.callsQueries, hasLength(2));
      expect(bridge.callsQueries.last.system, 'test');
      expect(bridge.callsQueries.last.unit, 123);
      expect(bridge.callsQueries.last.cursor, 'page-2');
      expect(bridge.callsQueries.last.limit, 5);
      expect(
        find.byKey(const Key('call-timeline-view-unit-call-older')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('unit-details-load-more-7-123')),
        findsNothing,
      );
      expect(
        controller
            .unitCallHistoryFor(const UnitKey(7, 123))
            .entries
            .map((entry) => entry.path)
            .toList(),
        <String>['unit-call-new', 'unit-call-old', 'unit-call-older'],
      );
    },
  );

  testWidgets('expanded details show empty and error states', (tester) async {
    setSurface(tester, const Size(1200, 1200));
    final harness = await pumpAllUnits(tester);
    harness.bridge.callsQueryHandler = (query) async {
      if (query.unit == 123) {
        return const CallsQueryResult();
      }
      return const CallsQueryResult(error: 'call store off');
    };

    await tester.tap(find.byKey(const Key('unit-system-7-123')));
    await pumpEvents(tester);
    expect(
      find.byKey(const Key('unit-details-calls-empty-7-123')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('unit-system-7-291')));
    await pumpEvents(tester);
    expect(find.byKey(const Key('unit-details-error-7-291')), findsOneWidget);
    expect(find.text('call store off'), findsOneWidget);
    expect(find.byKey(const Key('unit-details-7-123')), findsNothing);
  });

  testWidgets(
    'expanded details ignore stale responses for another row and reset',
    (tester) async {
      setSurface(tester, const Size(1200, 1200));
      final harness = await pumpAllUnits(tester);
      final bridge = harness.bridge;
      final pending = <int, Completer<CallsQueryResult>>{};
      bridge.callsQueryHandler = (query) {
        final completer = Completer<CallsQueryResult>();
        pending[query.unit!] = completer;
        return completer.future;
      };

      await tester.tap(find.byKey(const Key('unit-system-7-123')));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('unit-details-loading-7-123')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('unit-system-7-291')));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('unit-details-loading-7-291')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('unit-details-7-123')), findsNothing);

      pending[123]!.complete(
        CallsQueryResult(
          entries: <Map<String, dynamic>>[
            makeUnitCallJson(path: 'stale-123', startMs: 2000),
          ],
          next: 'stale-cursor',
        ),
      );
      await pumpEvents(tester);
      expect(
        find.byKey(const Key('call-timeline-view-stale-123')),
        findsNothing,
      );
      expect(find.byKey(const Key('unit-details-7-291')), findsOneWidget);

      pending[291]!.complete(
        CallsQueryResult(
          entries: <Map<String, dynamic>>[
            makeUnitCallJson(
              path: 'fresh-291',
              startMs: 3000,
              units: const <int>[291],
            ),
          ],
        ),
      );
      await pumpEvents(tester);
      expect(
        find.byKey(const Key('call-timeline-view-fresh-291')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('unit-system-7-657')));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('unit-details-loading-7-657')),
        findsOneWidget,
      );

      bridge.setConnection(connected: false);
      await tester.pump();
      await tester.pump();
      pending[657]!.complete(
        CallsQueryResult(
          entries: <Map<String, dynamic>>[
            makeUnitCallJson(
              path: 'after-reset',
              startMs: 4000,
              units: const <int>[657],
            ),
          ],
          next: 'reset-cursor',
        ),
      );
      await pumpEvents(tester);
      expect(
        find.byKey(const Key('call-timeline-view-after-reset')),
        findsNothing,
      );
      expect(
        harness.controller.unitCallHistoryFor(const UnitKey(7, 657)).entries,
        isEmpty,
      );
    },
  );
}

Future<void> dragHeaderColumn(
  WidgetTester tester,
  UnitColumn from,
  UnitColumn to,
) async {
  final start = tester.getCenter(
    find.byKey(Key('column-drag-${from.storageId}')),
  );
  final end = tester.getCenter(
    find.byKey(Key('header-column-${to.storageId}')),
  );
  final gesture = await tester.startGesture(start);
  await tester.pump();
  await gesture.moveTo(Offset(start.dx + 20, start.dy));
  await tester.pump();
  await gesture.moveTo(end);
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

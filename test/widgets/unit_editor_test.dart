import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/app/app_controller.dart';
import 'package:trp_quick_edit/app/app_shell.dart';
import 'package:trp_quick_edit/domain/unit_key.dart';
import 'package:trp_quick_edit/features/all_units/all_units_view.dart';

import '../support/fake_recorder_bridge.dart';
import '../support/test_catalogue.dart';

class TestHarness {
  TestHarness({
    required this.controller,
    required this.bridge,
    required this.key,
  });

  final AppController controller;
  final FakeRecorderBridge bridge;
  final UnitKey key;
}

Future<TestHarness> pumpEditableTable(
  WidgetTester tester, {
  Duration saveTimeout = const Duration(seconds: 5),
  bool connected = true,
  String? access = 'control',
}) async {
  final bridge = FakeRecorderBridge();
  final controller = AppController(
    bridge,
    initialCatalogue: buildTestCatalogue(),
    saveTimeout: saveTimeout,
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
    key: const UnitKey(7, 123),
  );
}

Future<void> openEditor(WidgetTester tester, UnitKey key) async {
  await tester.tap(
    find.byKey(Key('unit-name-cell-${key.systemId}-${key.unit}')),
  );
  await tester.pump();
  await tester.pump();
  expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
}

Future<void> pumpEvents(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('check saves once, shows pending state, blocks other editors '
      'and closes on matching unitNameEdited', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);

    // Inherited preview and OTA hint are visible alongside the explicit name.
    expect(find.textContaining('If cleared: OTA 123'), findsOneWidget);
    expect(find.text('OTA alias: OTA 123'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('editor-field')), 'New Name');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();

    expect(harness.bridge.setUnitNameCalls, hasLength(1));
    expect(harness.bridge.setUnitNameCalls.single, <String, dynamic>{
      'system': 'test',
      'unit': 123,
      'name': 'New Name',
    });
    expect(find.byKey(const Key('editor-saving-progress')), findsOneWidget);
    expect(find.byKey(const Key('unit-pending-7-123')), findsOneWidget);
    expect(harness.controller.editLocked, isTrue);

    // While the save is in flight another row cannot open an editor.
    await tester.tap(find.byKey(const Key('unit-name-cell-7-291')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(find.byKey(const Key('editor-field')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'New Name',
    );

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'New Name',
    });
    await pumpEvents(tester);

    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    expect(harness.controller.editLocked, isFalse);
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-123'))).data,
      'New Name',
    );
    expect(
      harness.controller.catalogue.resolveName(harness.key).source.name,
      'explicit',
    );

    // The lock is released.
    await openEditor(tester, const UnitKey(7, 291));
  });

  testWidgets('unchanged value and trimmed same value are no-ops', (
    tester,
  ) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, isEmpty);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);

    await openEditor(tester, harness.key);
    await tester.enterText(
      find.byKey(const Key('editor-field')),
      '  Medic 13  ',
    );
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, isEmpty);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
  });

  testWidgets('empty value removes the explicit override and inherited name '
      'shows through', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), '   ');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls.single['name'], '');

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': '',
    });
    await pumpEvents(tester);

    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-123'))).data,
      '',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-source-7-123'))).data,
      'OTA',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-alias-7-123'))).data,
      'OTA 123',
    );
  });

  testWidgets('X claims the pointer down before blur and sends nothing', (
    tester,
  ) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Draft');

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('editor-cancel'))),
    );
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, isEmpty);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    await gesture.up();
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, isEmpty);
  });

  testWidgets('Escape cancels without sending and restores confirmed value', (
    tester,
  ) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, isEmpty);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-123'))).data,
      'Medic 13',
    );

    // Reopening starts from the confirmed explicit value, not the draft.
    await openEditor(tester, harness.key);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Medic 13',
    );
  });

  testWidgets('Tab inside the editor does not commit', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, isEmpty);
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
  });

  testWidgets('moving focus outside commits once; clicking outside commits '
      'once', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Outside');
    await tester.tap(find.byKey(const Key('search-field')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, hasLength(1));
    expect(harness.bridge.setUnitNameCalls.single['name'], 'Outside');

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'Outside',
    });
    await pumpEvents(tester);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);

    // An explicit focus loss without a pointer also commits exactly once.
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'LostFocus');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, hasLength(2));
    expect(harness.bridge.setUnitNameCalls.last['name'], 'LostFocus');
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'LostFocus',
    });
    await pumpEvents(tester);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
  });

  testWidgets('protocol error shows a dialog, keeps draft, and allows retry '
      'or cancel', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Bad Name');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'error',
      'message': 'permission denied',
    });
    await pumpEvents(tester);

    expect(find.byKey(const Key('edit-error-dialog')), findsOneWidget);
    expect(find.byKey(const Key('edit-error-message')), findsOneWidget);
    expect(find.text('permission denied'), findsWidgets);
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(find.byKey(const Key('editor-error')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Bad Name',
    );

    await tester.tap(find.byKey(const Key('edit-error-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-error-dialog')), findsNothing);

    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, hasLength(2));

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'Bad Name',
    });
    await pumpEvents(tester);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-123'))).data,
      'Bad Name',
    );
  });

  testWidgets('failure can be cancelled without sending again', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Bad Name');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'error',
      'message': 'nope',
    });
    await pumpEvents(tester);
    await tester.tap(find.byKey(const Key('edit-error-ok')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pump();
    await pumpEvents(tester);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    expect(harness.bridge.setUnitNameCalls, hasLength(1));
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-123'))).data,
      'Medic 13',
    );
  });

  testWidgets('five second timeout fails the save and a late success updates '
      'confirmed data without dismissing the failed editor', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Slow Name');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(find.byKey(const Key('editor-saving-progress')), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await pumpEvents(tester);

    expect(find.byKey(const Key('edit-error-dialog')), findsOneWidget);
    expect(find.textContaining('Timed out'), findsWidgets);
    await tester.tap(find.byKey(const Key('edit-error-ok')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Slow Name',
    );

    // A late success still updates the confirmed catalogue.
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'Late Confirmed',
    });
    await pumpEvents(tester);
    expect(
      harness.controller.catalogue.resolveName(harness.key).currentName,
      'Late Confirmed',
    );
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(find.byKey(const Key('editor-error')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Slow Name',
    );
  });

  testWidgets('disconnect during a save fails it at once, keeps the draft and '
      'never resends on reconnect', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Draft');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, hasLength(1));

    harness.bridge.setConnection(connected: false);
    await pumpEvents(tester);
    expect(find.byKey(const Key('edit-error-dialog')), findsOneWidget);
    expect(find.textContaining('Disconnected'), findsWidgets);
    await tester.tap(find.byKey(const Key('edit-error-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Draft',
    );

    harness.bridge.setConnection(connected: true, access: 'control');
    await pumpEvents(tester);
    expect(harness.bridge.setUnitNameCalls, hasLength(1));
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
  });

  testWidgets('reconnect greeting reset keeps an open editor draft mounted', (
    tester,
  ) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'Kept Draft');

    harness.bridge.setConnection(connected: false);
    await pumpEvents(tester);
    harness.bridge.setConnection(connected: true, access: 'control');

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'config',
      'config': <String, dynamic>{
        'systems': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 7,
            'shortName': 'test',
            'name': 'Test System',
          },
          <String, dynamic>{
            'id': 8,
            'shortName': 'other',
            'name': 'Other System',
          },
        ],
      },
    });
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNames',
      'system': 'test',
      'unitNames': <Map<String, dynamic>>[
        <String, dynamic>{'unit': '7', 'name': ''},
        <String, dynamic>{'unit': '123', 'name': 'Medic 13'},
        <String, dynamic>{'unit': '291', 'name': 'Engine 3'},
      ],
    });
    await pumpEvents(tester);

    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'Kept Draft',
    );
    expect(harness.bridge.setUnitNameCalls, isEmpty);
  });

  testWidgets('incoming edits update other rows and the confirmed side without '
      'overwriting an open draft', (tester) async {
    final harness = await pumpEditableTable(tester);
    await openEditor(tester, harness.key);
    await tester.enterText(find.byKey(const Key('editor-field')), 'My Draft');

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 291,
      'name': 'Remote Engine',
    });
    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'Remote Medic',
    });
    await pumpEvents(tester);

    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-291'))).data,
      'Remote Engine',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-field')))
          .controller!
          .text,
      'My Draft',
    );
    expect(
      harness.controller.catalogue.resolveName(harness.key).currentName,
      'Remote Medic',
    );
  });

  testWidgets('phone width opens a full-width sheet with the shared editor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final harness = await pumpEditableTable(tester);
    await tester.tap(find.byKey(const Key('unit-name-cell-7-123')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('unit-editor-sheet')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('unit-editor-sheet'))).width,
      400,
    );
    expect(find.byKey(const Key('unit-name-editor')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('editor-field')), 'Sheet Name');
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pump();
    expect(harness.bridge.setUnitNameCalls, hasLength(1));
    expect(harness.bridge.setUnitNameCalls.single['name'], 'Sheet Name');

    harness.bridge.emitMessage(<String, dynamic>{
      'type': 'unitNameEdited',
      'system': 'test',
      'unit': 123,
      'name': 'Sheet Name',
    });
    await pumpEvents(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unit-editor-sheet')), findsNothing);
    expect(find.byKey(const Key('unit-name-editor')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('unit-name-7-123'))).data,
      'Sheet Name',
    );
  });

  testWidgets('listen access notices explain anonymous and listen-only states '
      'and hide when control is available', (tester) async {
    final bridge = FakeRecorderBridge();
    final controller = AppController(
      bridge,
      initialCatalogue: buildTestCatalogue(),
    );
    addTearDown(controller.dispose);
    controller.start();
    bridge.setConnection(connected: true, access: 'listen');
    await tester.pumpWidget(AppShell(controller: controller));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('access-notice')), findsOneWidget);
    expect(find.textContaining('Current access: listen'), findsOneWidget);
    expect(find.textContaining('anonymous'), findsOneWidget);
    expect(find.byKey(const Key('signin-link')), findsNothing);

    // Reconnect as control; the notice disappears.
    bridge.setConnection(connected: true, access: 'control');
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('access-notice')), findsNothing);
  });

  testWidgets('listen notice distinguishes auth off interface-only limit and '
      'signed-in listen interface', (tester) async {
    final bridge = FakeRecorderBridge();
    final controller = AppController(
      bridge,
      initialCatalogue: buildTestCatalogue(),
    );
    addTearDown(controller.dispose);
    controller.start();
    bridge.sessionResult = const SessionInfo(
      auth: false,
      access: 'listen',
      user: null,
    );
    bridge.setConnection(connected: true, access: 'listen');
    await tester.pumpWidget(AppShell(controller: controller));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Signing in is off'), findsOneWidget);
    expect(find.textContaining('interface owner'), findsOneWidget);
    expect(find.byKey(const Key('signin-link')), findsNothing);

    bridge.sessionResult = const SessionInfo(
      auth: true,
      access: 'listen',
      user: 'operator',
      appSignIn: false,
    );
    bridge.setConnection(connected: true, access: 'listen');
    // Reconnect starts a greeting and refreshes the session.
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('signed in as operator'), findsOneWidget);
    expect(find.textContaining('listen-only'), findsOneWidget);
    expect(find.byKey(const Key('signin-link')), findsOneWidget);
  });
}

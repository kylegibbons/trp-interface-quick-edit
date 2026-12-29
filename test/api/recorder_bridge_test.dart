import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/bridge_events.dart';
import 'package:trp_quick_edit/api/models.dart';
import 'package:trp_quick_edit/api/recorder_bridge.dart';

import '../support/fake_bridge_transport.dart';

Map<String, dynamic> readFixture(String name) {
  final source = File('test/fixtures/$name').readAsStringSync();
  return jsonDecode(source) as Map<String, dynamic>;
}

void main() {
  late FakeBridgeTransport transport;
  late RecorderBridgeClient bridge;
  late List<RecorderEvent> events;

  setUp(() {
    transport = FakeBridgeTransport();
    bridge = RecorderBridgeClient(transport);
    events = <RecorderEvent>[];
    bridge.events.listen(events.add);
  });

  tearDown(() {
    bridge.dispose();
  });

  test('connect and disconnect are forwarded to the transport', () {
    bridge.connect();
    bridge.disconnect();
    expect(transport.connectCalls, 1);
    expect(transport.disconnectCalls, 1);
    expect(bridge.connection.connected, isFalse);
  });

  test(
    'greeting hello exposes access and user and updates connection',
    () async {
      final hello = readFixture('greeting-hello.json');
      transport.emitMessage(hello);
      transport.emit(<String, dynamic>{
        'type': 'connection',
        'connected': true,
        'access': 'control',
        'user': null,
      });
      await pumpEventQueue();

      expect(bridge.hello, isNotNull);
      expect(bridge.hello!.version, '0.9.0');
      expect(bridge.hello!.api, 1);
      expect(bridge.hello!.access, 'control');
      expect(bridge.hello!.user, isNull);
      expect(bridge.hello!.capabilities, contains('calls'));
      expect(bridge.connection.connected, isTrue);
      expect(bridge.connection.access, 'control');
      expect(bridge.connection.user, isNull);

      expect(events, hasLength(2));
      expect(events[0], isA<RecorderMessageReceived>());
      expect((events[0] as RecorderMessageReceived).type, 'hello');
      expect(events[1], isA<RecorderConnectionChanged>());

      final helloWithUser = <String, dynamic>{
        ...hello,
        'access': 'listen',
        'user': 'operator',
      };
      transport.emitMessage(helloWithUser);
      transport.emit(<String, dynamic>{
        'type': 'connection',
        'connected': true,
        'access': 'listen',
        'user': 'operator',
      });
      await pumpEventQueue();

      expect(bridge.hello!.access, 'listen');
      expect(bridge.hello!.user, 'operator');
      expect(bridge.connection.access, 'listen');
      expect(bridge.connection.user, 'operator');
    },
  );

  test('reports disconnect and reconnect while keeping event order', () async {
    transport.emit(<String, dynamic>{
      'type': 'connection',
      'connected': true,
      'access': 'control',
      'user': null,
    });
    transport.emitMessage(<String, dynamic>{
      'type': 'hello',
      ...readFixture('greeting-hello.json'),
    });
    transport.emit(<String, dynamic>{'type': 'closed', 'reason': 'lost'});
    transport.emit(<String, dynamic>{'type': 'connection', 'connected': false});
    transport.emit(<String, dynamic>{
      'type': 'connection',
      'connected': true,
      'access': 'control',
      'user': 'operator',
    });
    await pumpEventQueue();

    expect(bridge.connection.connected, isTrue);
    expect(bridge.connection.user, 'operator');
    expect(
      events.whereType<RecorderConnectionChanged>().map(
        (event) => event.connected,
      ),
      <bool>[true, false, true],
    );
    expect(events.whereType<RecorderClosed>().single.reason, 'lost');
    // hello is still available after a reconnect greeting.
    expect(bridge.hello, isNotNull);
  });

  test('messages are forwarded in arrival order', () async {
    for (final index in <int>[1, 2, 3]) {
      transport.emitMessage(<String, dynamic>{
        'type': 'unitAlias',
        'system': 'test',
        'unit': index,
        'alias': 'Unit $index',
      });
    }
    await pumpEventQueue();
    final messages = events
        .whereType<RecorderMessageReceived>()
        .map((event) => event.message['unit'])
        .toList();
    expect(messages, <int>[1, 2, 3]);
  });

  test('callsQuery assigns local ids and completes matching results', () async {
    final future = bridge.callsQuery(
      const CallsQuery(limit: 1, system: 'test', path: 'test/path'),
    );
    expect(transport.callsQueries, hasLength(1));
    final sent = transport.callsQueries.single;
    expect(sent.id, '1');
    expect(sent.query, <String, dynamic>{
      'system': 'test',
      'path': 'test/path',
      'limit': 1,
    });

    final fixture = readFixture('calls-result-page.json');
    final resultMessage = <String, dynamic>{...fixture, 'id': sent.id};
    transport.emitMessage(resultMessage);
    final result = await future;
    await pumpEventQueue();

    expect(result.entries, hasLength(1));
    expect(result.entries.single['path'], contains('102-'));
    expect(result.next, isNotNull);
    expect(result.error, isNull);
    expect(
      events.whereType<RecorderMessageReceived>().any(
        (event) => event.type == 'callsResult',
      ),
      isTrue,
    );

    // A second query gets a distinct id. A result for another id is ignored.
    final second = bridge.callsQuery(const CallsQuery(limit: 2));
    expect(transport.callsQueries[1].id, '2');
    transport.emitMessage(<String, dynamic>{
      'type': 'callsResult',
      'id': '999',
      'entries': <Object>[],
    });
    transport.emitMessage(<String, dynamic>{
      'type': 'callsResult',
      'id': '2',
      'entries': <Object>[],
      'error': 'the call store is off',
    });
    final secondResult = await second;
    expect(secondResult.entries, isEmpty);
    expect(secondResult.error, 'the call store is off');
  });

  test('radioQuery assigns ids and completes with raw radioResult', () async {
    final future = bridge.radioQuery(<String, dynamic>{
      'what': 'units',
      'system': 'test',
      'hours': 168,
    });
    expect(transport.radioQueries, hasLength(1));
    final sent = transport.radioQueries.single;
    expect(sent.query, <String, dynamic>{
      'what': 'units',
      'system': 'test',
      'hours': 168,
    });
    final fixture = readFixture('radio-units-1h.json');
    transport.emitMessage(<String, dynamic>{...fixture, 'id': sent.id});
    final result = await future;
    expect(result['what'], 'units');
    expect((result['rows'] as List).isNotEmpty, isTrue);
  });

  test('pending query fails when the connection drops', () async {
    final future = bridge.callsQuery(const CallsQuery(limit: 10));
    final expectation = expectLater(
      future,
      throwsA(isA<RecorderBridgeException>()),
    );
    transport.emit(<String, dynamic>{
      'type': 'connection',
      'connected': true,
      'access': 'control',
    });
    transport.emit(<String, dynamic>{'type': 'connection', 'connected': false});
    await expectation;
  });

  test('session parses the /api/session response', () async {
    transport.sessionValue = readFixture(
      'session-auth-on-listen-signed-in.json',
    );
    final session = await bridge.session();
    expect(session.auth, isTrue);
    expect(session.access, 'listen');
    expect(session.user, 'operator');
    expect(session.passkeys, isFalse);
    expect(session.appSignIn, isFalse);
    expect(session.passkeyOrigin, 'http://localhost:8080');
  });

  test('session transport errors propagate', () async {
    transport.sessionError = StateError('offline');
    await expectLater(bridge.session(), throwsA(isA<StateError>()));
  });

  test('setUnitName, callUrl and audio commands reach the transport', () {
    bridge.setUnitName(system: 'test', unit: 7187, name: 'Medic 13');
    expect(transport.setUnitNameCalls.single, <String, dynamic>{
      'system': 'test',
      'unit': 7187,
      'name': 'Medic 13',
    });

    final entry = <String, dynamic>{
      'path': 'test/2026/12/28/101-1798463735_851012500',
      'audio': true,
    };
    transport.callUrlResult = 'http://localhost:8080/calls/test.wav';
    expect(bridge.callUrl(entry), 'http://localhost:8080/calls/test.wav');
    expect(
      bridge.callUrl(entry, format: 'm4a'),
      'http://localhost:8080/calls/test.wav',
    );
    expect(transport.callUrlCalls, hasLength(2));
    expect(transport.callUrlFormats, <String>['wav', 'm4a']);

    bridge.playAudio(callId: 'call-1', url: '/calls/test.wav');
    bridge.pauseAudio();
    bridge.seekAudio(2.5);
    bridge.seekAudio(1.0, play: false);
    bridge.stopAudio();
    expect(transport.audioCalls, <Map<String, dynamic>>[
      <String, dynamic>{
        'command': 'play',
        'callId': 'call-1',
        'url': '/calls/test.wav',
      },
      <String, dynamic>{'command': 'pause'},
      <String, dynamic>{'command': 'seek', 'seconds': 2.5, 'play': true},
      <String, dynamic>{'command': 'seek', 'seconds': 1.0, 'play': false},
      <String, dynamic>{'command': 'stop'},
    ]);
  });

  test('audio events become typed events', () async {
    transport.emit(<String, dynamic>{
      'type': 'audio',
      'kind': 'loadedmetadata',
      'callId': 'call-1',
      'position': 0,
      'duration': 5.0,
    });
    transport.emit(<String, dynamic>{
      'type': 'audio',
      'kind': 'timeupdate',
      'callId': 'call-1',
      'position': 1.25,
      'duration': 5.0,
    });
    transport.emit(<String, dynamic>{
      'type': 'audio',
      'kind': 'error',
      'callId': 'call-1',
      'position': 0,
      'duration': null,
      'error': 'no audio',
    });
    transport.emit(<String, dynamic>{
      'type': 'audio',
      'kind': 'something-new',
      'callId': 'call-1',
    });
    await pumpEventQueue();

    final audio = events.whereType<RecorderAudioChanged>().toList();
    expect(audio, hasLength(4));
    expect(audio[0].kind, RecorderAudioKind.loadedMetadata);
    expect(audio[0].duration, 5.0);
    expect(audio[1].kind, RecorderAudioKind.timeUpdate);
    expect(audio[1].position, 1.25);
    expect(audio[2].kind, RecorderAudioKind.error);
    expect(audio[2].error, 'no audio');
    expect(audio[3].kind, RecorderAudioKind.unknown);
  });

  test('malformed and unknown bridge events are ignored', () async {
    transport.emitRaw('not json');
    transport.emitRaw('[]');
    transport.emit(<String, dynamic>{'type': 'something-else'});
    await pumpEventQueue();
    expect(events, isEmpty);
  });
}

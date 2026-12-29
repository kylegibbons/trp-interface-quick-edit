import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/api/bridge_events.dart';
import 'package:trp_quick_edit/app/playback_controller.dart';
import 'package:trp_quick_edit/domain/calls.dart';

import '../support/fake_recorder_bridge.dart';

CallEntry makeEntry(String path, {bool audio = true, int startMs = 0}) {
  return CallEntry(
    path: path,
    audioAvailable: audio,
    record: CallRecord(
      systemId: 7,
      shortName: 'test',
      startTimeMs: startMs,
      callLengthMs: 5000,
    ),
  );
}

void main() {
  test(
    'missing audio and element load errors disable playback and seeking',
    () {
      final bridge = FakeRecorderBridge();
      final playback = PlaybackController(bridge);
      addTearDown(playback.dispose);

      final missing = makeEntry('missing', audio: false);
      expect(playback.isAvailable(missing), isFalse);
      playback.play(missing);
      playback.seek(missing, 2);
      expect(bridge.audioCalls, isEmpty);
      expect(bridge.callUrlCalls, isEmpty);

      final broken = makeEntry('broken');
      playback.play(broken);
      expect(playback.isPlayingPath('broken'), isTrue);
      playback.handleAudioEvent(
        const RecorderAudioChanged(
          kind: RecorderAudioKind.error,
          callId: 'broken',
          error: 'HTTP 404',
        ),
      );
      expect(playback.hasFailed('broken'), isTrue);
      expect(playback.isAvailable(broken), isFalse);
      expect(playback.isPlaying, isFalse);
      expect(playback.error, 'HTTP 404');

      bridge.audioCalls.clear();
      playback.seek(broken, 1);
      playback.togglePlay(broken);
      expect(bridge.audioCalls, isEmpty);
    },
  );

  test('play, pause, resume and seek drive the bridge audio commands', () {
    final bridge = FakeRecorderBridge();
    bridge.callUrlResult = '/calls/one.wav';
    final playback = PlaybackController(bridge);
    addTearDown(playback.dispose);

    final entry = makeEntry('one');
    playback.play(entry);
    expect(bridge.callUrlCalls, hasLength(1));
    expect(bridge.callUrlFormats.single, 'wav');
    expect(bridge.audioCalls, <Map<String, dynamic>>[
      <String, dynamic>{
        'command': 'play',
        'callId': 'one',
        'url': '/calls/one.wav',
      },
    ]);
    expect(playback.isPlayingPath('one'), isTrue);
    expect(playback.positionSeconds, 0);

    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.loadedMetadata,
        callId: 'one',
        duration: 5,
      ),
    );
    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.timeUpdate,
        callId: 'one',
        position: 1.5,
        duration: 5,
      ),
    );
    expect(playback.durationSeconds, 5);
    expect(playback.positionSeconds, 1.5);

    playback.pause();
    expect(playback.isPlayingPath('one'), isFalse);
    expect(bridge.audioCalls.last, <String, dynamic>{'command': 'pause'});

    // Resuming uses the stored position rather than restarting the call.
    playback.play(entry);
    expect(bridge.audioCalls.last, <String, dynamic>{
      'command': 'seek',
      'seconds': 1.5,
      'play': true,
    });
    expect(playback.isPlayingPath('one'), isTrue);

    playback.seek(entry, 3.25);
    expect(playback.positionSeconds, 3.25);
    expect(bridge.audioCalls.last, <String, dynamic>{
      'command': 'seek',
      'seconds': 3.25,
      'play': true,
    });

    playback.seek(entry, -4);
    expect(playback.positionSeconds, 0);

    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.ended,
        callId: 'one',
        position: 5,
        duration: 5,
      ),
    );
    expect(playback.isPlaying, isFalse);
    playback.play(entry);
    expect(bridge.audioCalls.last, <String, dynamic>{
      'command': 'seek',
      'seconds': 0,
      'play': true,
    });
  });

  test('starting another call stops the previous call and pending seeks clamp '
      'to the loaded duration', () {
    final bridge = FakeRecorderBridge();
    final playback = PlaybackController(bridge);
    addTearDown(playback.dispose);

    final first = makeEntry('one');
    final second = makeEntry('two');
    playback.play(first);
    playback.play(second);
    expect(bridge.audioCalls.map((call) => call['command']).toList(), <String>[
      'play',
      'stop',
      'play',
    ]);
    expect(bridge.audioCalls.last['callId'], 'two');
    expect(playback.activePath, 'two');

    // A late stop/error from the previous call is ignored.
    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.stopped,
        callId: 'one',
      ),
    );
    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.error,
        callId: 'one',
        error: 'stale',
      ),
    );
    expect(playback.activePath, 'two');
    expect(playback.isActive('two'), isTrue);

    final third = makeEntry('three');
    playback.seek(third, 9);
    expect(bridge.audioCalls.map((call) => call['command']).toList(), <String>[
      'play',
      'stop',
      'play',
      'stop',
      'play',
      'seek',
    ]);
    expect(bridge.audioCalls.last['seconds'], 9);

    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.loadedMetadata,
        callId: 'three',
        duration: 4,
      ),
    );
    expect(playback.positionSeconds, 4);
    expect(bridge.audioCalls.last, <String, dynamic>{
      'command': 'seek',
      'seconds': 4.0,
      'play': true,
    });
  });

  test('edit pause pauses playing audio and resumes the same call', () {
    final bridge = FakeRecorderBridge();
    final playback = PlaybackController(bridge);
    addTearDown(playback.dispose);

    final entry = makeEntry('one');
    playback.play(entry);
    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.timeUpdate,
        callId: 'one',
        position: 2,
        duration: 5,
      ),
    );
    expect(playback.pauseForEdit(), isTrue);
    expect(playback.isPlayingPath('one'), isFalse);
    expect(bridge.audioCalls.last, <String, dynamic>{'command': 'pause'});

    bridge.audioCalls.clear();
    playback.resumeAfterEdit();
    expect(playback.isPlayingPath('one'), isTrue);
    expect(bridge.audioCalls.single, <String, dynamic>{
      'command': 'seek',
      'seconds': 2.0,
      'play': true,
    });
  });

  test('edit pause does not resume a call that was already paused', () {
    final bridge = FakeRecorderBridge();
    final playback = PlaybackController(bridge);
    addTearDown(playback.dispose);

    final entry = makeEntry('one');
    playback.play(entry);
    playback.pause();
    bridge.audioCalls.clear();
    expect(playback.pauseForEdit(), isFalse);
    playback.resumeAfterEdit();
    expect(playback.isPlaying, isFalse);
    expect(bridge.audioCalls, isEmpty);
  });

  test('edit pause resume is cancelled by stop, end, error and disconnect', () {
    final bridge = FakeRecorderBridge();
    final playback = PlaybackController(bridge);
    addTearDown(playback.dispose);
    final entry = makeEntry('one');

    playback.play(entry);
    playback.pauseForEdit();
    playback.handleAudioEvent(
      const RecorderAudioChanged(kind: RecorderAudioKind.ended, callId: 'one'),
    );
    playback.resumeAfterEdit();
    expect(playback.isPlaying, isFalse);

    playback.play(entry);
    playback.pauseForEdit();
    playback.cancelEditPause();
    bridge.audioCalls.clear();
    playback.resumeAfterEdit();
    expect(playback.isPlaying, isFalse);
    expect(bridge.audioCalls, isEmpty);

    playback.play(entry);
    playback.pauseForEdit();
    playback.handleAudioEvent(
      const RecorderAudioChanged(
        kind: RecorderAudioKind.error,
        callId: 'one',
        error: 'HTTP 404',
      ),
    );
    bridge.audioCalls.clear();
    playback.resumeAfterEdit();
    expect(playback.isPlaying, isFalse);
    expect(bridge.audioCalls, isEmpty);
  });

  test('call URL failure marks the call unavailable', () {
    final bridge = _ThrowingUrlBridge();
    final playback = PlaybackController(bridge);
    addTearDown(playback.dispose);

    final entry = makeEntry('bad-url');
    playback.play(entry);
    expect(playback.hasFailed('bad-url'), isTrue);
    expect(playback.isAvailable(entry), isFalse);
    expect(bridge.audioCalls, isEmpty);
  });
}

class _ThrowingUrlBridge extends FakeRecorderBridge {
  @override
  String callUrl(Map<String, dynamic> entry, {String format = 'wav'}) {
    throw StateError('bridge disconnected');
  }
}

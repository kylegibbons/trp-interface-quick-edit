import 'package:flutter/foundation.dart';

import '../api/bridge_events.dart';
import '../api/recorder_bridge.dart';
import '../domain/calls.dart';

/// Owns the shared bridge audio element's playback state for completed calls.
///
/// Only one call plays at a time. Starting another call stops the previous one,
/// playback and seeking are disabled when a call's audio is missing or the
/// element reported an error, and a load error keeps the timeline usable.
class PlaybackController extends ChangeNotifier {
  PlaybackController(this._bridge);

  final RecorderBridge _bridge;

  String? _activePath;
  bool _playing = false;
  double _positionSeconds = 0;
  double? _durationSeconds;
  double? _pendingSeekSeconds;
  String? _error;
  String? _editPausedPath;
  final Set<String> _failedPaths = <String>{};

  /// Path of the call currently loaded in the bridge audio element.
  String? get activePath => _activePath;

  /// Whether the active call is playing.
  bool get isPlaying => _playing;

  /// Current position of the active call in seconds.
  double get positionSeconds => _positionSeconds;

  /// Duration reported by the audio element, when known.
  double? get durationSeconds => _durationSeconds;

  /// Last audio element error for the active call.
  String? get error => _error;

  /// Paths whose audio failed to load in this session.
  Set<String> get failedPaths => Set<String>.unmodifiable(_failedPaths);

  bool isActive(String path) => _activePath == path;

  bool isPlayingPath(String path) => _activePath == path && _playing;

  bool hasFailed(String path) => _failedPaths.contains(path);

  /// Whether [entry] has usable audio: the entry flag and no element error.
  bool isAvailable(CallEntry entry) {
    return entry.audioAvailable && !_failedPaths.contains(entry.path);
  }

  void togglePlay(CallEntry entry) {
    if (!isAvailable(entry)) {
      return;
    }
    if (isPlayingPath(entry.path)) {
      pause();
    } else {
      play(entry);
    }
  }

  /// Starts [entry], or resumes it when it is already the active call.
  void play(CallEntry entry) {
    if (!isAvailable(entry)) {
      return;
    }
    if (_activePath == entry.path) {
      if (_playing) {
        return;
      }
      final duration = _durationSeconds;
      var target = _positionSeconds;
      if (duration != null && duration > 0 && target >= duration) {
        target = 0;
      }
      _positionSeconds = target;
      _error = null;
      _playing = true;
      _editPausedPath = null;
      _seek(target, play: true);
      notifyListeners();
      return;
    }
    _startCall(entry);
  }

  /// Pauses a playing call for an edit sheet and remembers that this sheet
  /// owns the pause. Returns whether playback was paused.
  bool pauseForEdit() {
    if (!_playing || _activePath == null) {
      return false;
    }
    _editPausedPath = _activePath;
    pause();
    return true;
  }

  /// Resumes playback paused by [pauseForEdit], unless the call ended,
  /// changed, failed or was stopped while the editor was open.
  void resumeAfterEdit() {
    final path = _editPausedPath;
    _editPausedPath = null;
    if (path == null || _activePath != path || _playing) {
      return;
    }
    if (_failedPaths.contains(path)) {
      return;
    }
    final duration = _durationSeconds;
    var target = _positionSeconds;
    if (duration != null && duration > 0 && target >= duration) {
      target = 0;
    }
    _positionSeconds = target;
    _error = null;
    _playing = true;
    _seek(target, play: true);
    notifyListeners();
  }

  /// Clears a pending edit pause/resume without starting playback.
  void cancelEditPause() {
    _editPausedPath = null;
  }

  /// Pauses the active call, keeping its position for a later resume.
  void pause() {
    if (_activePath == null || !_playing) {
      return;
    }
    _playing = false;
    try {
      _bridge.pauseAudio();
    } on Object catch (error) {
      _error = '$error';
    }
    notifyListeners();
  }

  /// Stops the active call and clears its loaded state.
  void stop() {
    if (_activePath == null) {
      return;
    }
    try {
      _bridge.stopAudio();
    } on Object catch (error) {
      _error = '$error';
    }
    _activePath = null;
    _playing = false;
    _positionSeconds = 0;
    _durationSeconds = null;
    _pendingSeekSeconds = null;
    _editPausedPath = null;
    notifyListeners();
  }

  /// Seeks [entry] to [seconds] and starts playback.
  ///
  /// A different call is stopped first; seeking a loaded call updates the
  /// position immediately.
  void seek(CallEntry entry, double seconds) {
    if (!isAvailable(entry)) {
      return;
    }
    final target = seconds.isFinite ? (seconds < 0 ? 0.0 : seconds) : 0.0;
    if (_activePath != entry.path) {
      _startCall(entry, startAtSeconds: target);
      return;
    }
    _positionSeconds = target;
    _pendingSeekSeconds = null;
    _playing = true;
    _error = null;
    _seek(target, play: true);
    notifyListeners();
  }

  void _startCall(CallEntry entry, {double? startAtSeconds}) {
    if (_activePath != null && _activePath != entry.path) {
      try {
        _bridge.stopAudio();
      } on Object {
        // Stopping a previous call is best effort.
      }
      _activePath = null;
      _playing = false;
      _positionSeconds = 0;
      _durationSeconds = null;
      _pendingSeekSeconds = null;
    }
    final String url;
    try {
      url = _bridge.callUrl(entry.urlJson);
    } on Object catch (error) {
      _failedPaths.add(entry.path);
      _error = '$error';
      _playing = false;
      notifyListeners();
      return;
    }
    _activePath = entry.path;
    _playing = true;
    _positionSeconds = startAtSeconds ?? 0;
    _durationSeconds = null;
    _error = null;
    _pendingSeekSeconds = startAtSeconds;
    _editPausedPath = null;
    try {
      _bridge.playAudio(callId: entry.path, url: url);
      if (startAtSeconds != null) {
        _seek(startAtSeconds, play: true);
      }
    } on Object catch (error) {
      _error = '$error';
      _playing = false;
    }
    notifyListeners();
  }

  void _seek(double seconds, {required bool play}) {
    try {
      _bridge.seekAudio(seconds, play: play);
    } on Object catch (error) {
      _error = '$error';
      _playing = false;
    }
  }

  void handleAudioEvent(RecorderAudioChanged event) {
    final callId = event.callId;
    if (callId != null && _activePath != null && callId != _activePath) {
      return;
    }
    if (_activePath == null) {
      return;
    }
    switch (event.kind) {
      case RecorderAudioKind.loadedMetadata:
        if (event.duration != null && event.duration! > 0) {
          _durationSeconds = event.duration;
        }
        final pending = _pendingSeekSeconds;
        if (pending != null) {
          _pendingSeekSeconds = null;
          _positionSeconds = _clampPosition(
            pending,
            event.duration ?? _durationSeconds,
          );
          _seek(_positionSeconds, play: true);
        } else {
          _positionSeconds = _clampPosition(
            event.position,
            event.duration ?? _durationSeconds,
          );
        }
        notifyListeners();
      case RecorderAudioKind.durationChange:
        if (event.duration != null && event.duration! > 0) {
          _durationSeconds = event.duration;
        }
        notifyListeners();
      case RecorderAudioKind.timeUpdate:
      case RecorderAudioKind.seeking:
      case RecorderAudioKind.seeked:
        if (event.duration != null && event.duration! > 0) {
          _durationSeconds = event.duration;
        }
        _positionSeconds = _clampPosition(
          event.position,
          event.duration ?? _durationSeconds,
        );
        notifyListeners();
      case RecorderAudioKind.play:
      case RecorderAudioKind.playing:
        _playing = true;
        _error = null;
        notifyListeners();
      case RecorderAudioKind.pause:
        _playing = false;
        _positionSeconds = _clampPosition(
          event.position,
          event.duration ?? _durationSeconds,
        );
        notifyListeners();
      case RecorderAudioKind.ended:
        _playing = false;
        _editPausedPath = null;
        _positionSeconds = _durationSeconds ?? event.position;
        notifyListeners();
      case RecorderAudioKind.stopped:
        _playing = false;
        _editPausedPath = null;
        _activePath = null;
        _positionSeconds = 0;
        _durationSeconds = null;
        _pendingSeekSeconds = null;
        notifyListeners();
      case RecorderAudioKind.error:
        final failedPath = callId ?? _activePath!;
        _failedPaths.add(failedPath);
        _playing = false;
        _editPausedPath = null;
        _error = event.error ?? 'audio error';
        notifyListeners();
      case RecorderAudioKind.unknown:
        break;
    }
  }

  double _clampPosition(double value, double? duration) {
    if (!value.isFinite || value < 0) {
      return 0;
    }
    if (duration != null && duration > 0 && value > duration) {
      return duration;
    }
    return value;
  }
}

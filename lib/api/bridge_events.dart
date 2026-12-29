import 'dart:convert';

import 'models.dart';

/// Typed events produced by the recorder bridge.
sealed class RecorderEvent {
  const RecorderEvent();
}

/// The connection opened (at `hello`) or closed.
final class RecorderConnectionChanged extends RecorderEvent {
  const RecorderConnectionChanged({
    required this.connected,
    this.access,
    this.user,
  });

  final bool connected;
  final String? access;
  final String? user;
}

/// A recorder message, forwarded in arrival order.
final class RecorderMessageReceived extends RecorderEvent {
  const RecorderMessageReceived(this.message, {this.type});

  final Map<String, dynamic> message;
  final String? type;
}

/// The client closed its connection and stopped reconnecting.
final class RecorderClosed extends RecorderEvent {
  const RecorderClosed(this.reason);

  final String? reason;
}

/// An event from the bridge's single audio element.
final class RecorderAudioChanged extends RecorderEvent {
  const RecorderAudioChanged({
    required this.kind,
    this.callId,
    this.position = 0,
    this.duration,
    this.error,
  });

  final RecorderAudioKind kind;
  final String? callId;
  final double position;
  final double? duration;
  final String? error;
}

enum RecorderAudioKind {
  loadedMetadata('loadedmetadata'),
  durationChange('durationchange'),
  timeUpdate('timeupdate'),
  play('play'),
  playing('playing'),
  pause('pause'),
  ended('ended'),
  seeking('seeking'),
  seeked('seeked'),
  stopped('stopped'),
  error('error'),
  unknown('unknown');

  const RecorderAudioKind(this.wireName);

  final String wireName;

  static RecorderAudioKind fromWireName(Object? value) {
    for (final kind in RecorderAudioKind.values) {
      if (kind.wireName == value) {
        return kind;
      }
    }
    return RecorderAudioKind.unknown;
  }
}

/// Parses one JSON event emitted by `web/bridge.js`.
RecorderEvent? parseBridgeEvent(String eventJson) {
  final decoded = jsonDecodeMap(eventJson);
  if (decoded == null) {
    return null;
  }
  switch (decoded['type']) {
    case 'connection':
      return RecorderConnectionChanged(
        connected: asBool(decoded['connected']),
        access: asString(decoded['access']),
        user: asString(decoded['user']),
      );
    case 'message':
      final message = asStringMap(decoded['message']);
      return RecorderMessageReceived(message, type: asString(message['type']));
    case 'closed':
      return RecorderClosed(asString(decoded['reason']));
    case 'audio':
      return RecorderAudioChanged(
        kind: RecorderAudioKind.fromWireName(decoded['kind']),
        callId: asString(decoded['callId']),
        position: asDouble(decoded['position']) ?? 0,
        duration: asDouble(decoded['duration']),
        error: asString(decoded['error']),
      );
    default:
      return null;
  }
}

Map<String, dynamic>? jsonDecodeMap(String source) {
  try {
    final decoded = jsonDecode(source);
    if (decoded is Map) {
      return asStringMap(decoded);
    }
  } on Object {
    return null;
  }
  return null;
}

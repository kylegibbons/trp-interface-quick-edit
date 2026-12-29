/// Wire-level models exchanged with the recorder.
///
/// These models stay close to the recorder's JSON so the domain layer can
/// apply the product rules (system ids, unit names, call identity) later.
library;

Map<String, dynamic> asStringMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return <String, dynamic>{};
}

String? asString(Object? value) {
  return value is String ? value : null;
}

int? asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}

double? asDouble(Object? value) {
  if (value is double) {
    return value;
  }
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    return double.tryParse(value);
  }
  return null;
}

bool asBool(Object? value, {bool fallback = false}) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    return value == 'true' || value == '1';
  }
  return fallback;
}

/// The recorder's `hello` message: sent last in each greeting.
class RecorderHello {
  const RecorderHello({
    this.version,
    this.platform,
    this.computer,
    this.startedAt,
    this.api,
    this.configPath,
    this.access,
    this.user,
    this.capabilities = const <String>[],
    this.raw = const <String, dynamic>{},
  });

  factory RecorderHello.fromMessage(Map<String, dynamic> message) {
    final capabilitiesValue = message['capabilities'];
    final capabilities = capabilitiesValue is List
        ? capabilitiesValue.whereType<String>().toList(growable: false)
        : const <String>[];
    return RecorderHello(
      version: asString(message['version']),
      platform: asString(message['platform']),
      computer: asString(message['computer']),
      startedAt: asInt(message['startedAt']),
      api: asInt(message['api']),
      configPath: asString(message['configPath']),
      access: asString(message['access']),
      user: asString(message['user']),
      capabilities: List<String>.unmodifiable(capabilities),
      raw: Map<String, dynamic>.unmodifiable(message),
    );
  }

  final String? version;
  final String? platform;
  final String? computer;
  final int? startedAt;
  final int? api;
  final String? configPath;

  /// `"control"`, `"listen"` or null before a greeting.
  final String? access;

  /// Signed-in user name, or null when no user is attached to the connection.
  final String? user;

  final List<String> capabilities;
  final Map<String, dynamic> raw;

  bool get isControl => access == 'control';
  bool get isListen => access == 'listen';
}

/// The `GET /api/session` answer.
class SessionInfo {
  const SessionInfo({
    this.auth = false,
    this.access,
    this.user,
    this.proxy = false,
    this.passkeys = false,
    this.passkeyOrigin,
    this.appSignIn = false,
    this.raw = const <String, dynamic>{},
  });

  factory SessionInfo.fromJson(Map<String, dynamic> json) {
    return SessionInfo(
      auth: asBool(json['auth']),
      access: asString(json['access']),
      user: asString(json['user']),
      proxy: asBool(json['proxy']),
      passkeys: asBool(json['passkeys']),
      passkeyOrigin: asString(json['passkeyOrigin']),
      appSignIn: asBool(json['appSignIn']),
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  final bool auth;
  final String? access;
  final String? user;
  final bool proxy;
  final bool passkeys;
  final String? passkeyOrigin;
  final bool appSignIn;
  final Map<String, dynamic> raw;

  bool get canControl => access == 'control';
}

/// A `callsQuery` request. Only non-null fields are sent.
class CallsQuery {
  const CallsQuery({
    this.system,
    this.talkgroup,
    this.unit,
    this.from,
    this.to,
    this.path,
    this.cursor,
    this.limit,
  });

  final String? system;
  final int? talkgroup;
  final int? unit;
  final int? from;
  final int? to;
  final String? path;
  final String? cursor;
  final int? limit;

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{};
    if (system != null) json['system'] = system;
    if (talkgroup != null) json['talkgroup'] = talkgroup;
    if (unit != null) json['unit'] = unit;
    if (from != null) json['from'] = from;
    if (to != null) json['to'] = to;
    if (path != null) json['path'] = path;
    if (cursor != null) json['cursor'] = cursor;
    if (limit != null) json['limit'] = limit;
    return json;
  }
}

/// The `callsResult` answer to a [CallsQuery].
class CallsQueryResult {
  const CallsQueryResult({
    this.entries = const <Map<String, dynamic>>[],
    this.next,
    this.error,
  });

  factory CallsQueryResult.fromMessage(Map<String, dynamic> message) {
    final rawEntries = message['entries'];
    final entries = <Map<String, dynamic>>[];
    if (rawEntries is List) {
      for (final entry in rawEntries) {
        if (entry is Map) {
          entries.add(asStringMap(entry));
        }
      }
    }
    return CallsQueryResult(
      entries: List<Map<String, dynamic>>.unmodifiable(entries),
      next: asString(message['next']),
      error: asString(message['error']),
    );
  }

  final List<Map<String, dynamic>> entries;
  final String? next;
  final String? error;
}

/// Snapshot of the bridge connection.
class RecorderConnectionSnapshot {
  const RecorderConnectionSnapshot({
    this.connected = false,
    this.access,
    this.user,
  });

  final bool connected;
  final String? access;
  final String? user;

  bool get canControl => connected && access == 'control';
}

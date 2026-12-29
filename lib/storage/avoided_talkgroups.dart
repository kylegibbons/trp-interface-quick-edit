import 'dart:async';
import 'dart:convert';

import '../domain/talkgroups.dart';
import 'preferences.dart';

const int avoidedTalkgroupsPreferencesVersion = 1;

/// Browser-storage key holding the persisted avoided talkgroups.
const String avoidedTalkgroupsStorageKey = 'trp-quick-edit.avoided-talkgroups';

String encodeAvoidedTalkgroups(Iterable<TalkgroupKey> keys) {
  final sorted = Set<TalkgroupKey>.of(keys).toList()..sort();
  return jsonEncode(<String, dynamic>{
    'version': avoidedTalkgroupsPreferencesVersion,
    'talkgroups': <Map<String, int>>[
      for (final key in sorted)
        <String, int>{'systemId': key.systemId, 'talkgroupId': key.talkgroupId},
    ],
  });
}

/// Parses stored avoided talkgroups defensively.
///
/// Missing, malformed or wrong-version data yields an empty set. Invalid
/// entries are skipped, valid duplicates collapse, and negative ids are
/// ignored.
Set<TalkgroupKey> decodeAvoidedTalkgroups(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return <TalkgroupKey>{};
  }
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return <TalkgroupKey>{};
  }
  if (decoded is! Map) {
    return <TalkgroupKey>{};
  }
  final json = decoded.map((key, value) => MapEntry(key.toString(), value));
  if (json['version'] != avoidedTalkgroupsPreferencesVersion) {
    return <TalkgroupKey>{};
  }
  final rawTalkgroups = json['talkgroups'];
  if (rawTalkgroups is! List) {
    return <TalkgroupKey>{};
  }
  final result = <TalkgroupKey>{};
  for (final raw in rawTalkgroups) {
    if (raw is! Map) {
      continue;
    }
    final entry = raw.map((key, value) => MapEntry(key.toString(), value));
    final systemId = _nonNegativeInt(entry['systemId']);
    final talkgroupId = _nonNegativeInt(entry['talkgroupId']);
    if (systemId == null || talkgroupId == null) {
      continue;
    }
    result.add(TalkgroupKey(systemId, talkgroupId));
  }
  return result;
}

int? _nonNegativeInt(Object? value) {
  int? parsed;
  if (value is int) {
    parsed = value;
  } else if (value is num && value.isFinite) {
    parsed = value.toInt();
  } else if (value is String) {
    parsed = int.tryParse(value.trim());
  }
  if (parsed == null || parsed < 0) {
    return null;
  }
  return parsed;
}

/// Loads and saves the versioned avoided talkgroup list.
class AvoidedTalkgroupsStore {
  AvoidedTalkgroupsStore(this.storage);

  final PreferenceStorage storage;
  Future<void> _writeQueue = Future<void>.value();

  Set<TalkgroupKey> load() {
    return decodeAvoidedTalkgroups(
      storage.readString(avoidedTalkgroupsStorageKey),
    );
  }

  /// Schedules a non-blocking write; writes stay ordered across rapid changes.
  Future<void> save(Iterable<TalkgroupKey> keys) {
    final encoded = encodeAvoidedTalkgroups(keys);
    _writeQueue = _writeQueue.then((_) async {
      try {
        await storage.writeString(avoidedTalkgroupsStorageKey, encoded);
      } catch (_) {
        // Storage can be unavailable or full; avoiding still works in-session.
      }
    });
    return _writeQueue;
  }

  Future<void> get whenIdle => _writeQueue;
}

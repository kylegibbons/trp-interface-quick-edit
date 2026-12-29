import 'calls.dart';
import 'unit_key.dart';

/// Stable identity of a talkgroup: the recorder's system id and numeric
/// talkgroup id. The same talkgroup number on two systems is two talkgroups.
class TalkgroupKey implements Comparable<TalkgroupKey> {
  const TalkgroupKey(this.systemId, this.talkgroupId);

  final int systemId;
  final int talkgroupId;

  @override
  int compareTo(TalkgroupKey other) {
    final system = systemId.compareTo(other.systemId);
    if (system != 0) {
      return system;
    }
    return talkgroupId.compareTo(other.talkgroupId);
  }

  @override
  bool operator ==(Object other) {
    return other is TalkgroupKey &&
        other.systemId == systemId &&
        other.talkgroupId == talkgroupId;
  }

  @override
  int get hashCode => Object.hash(systemId, talkgroupId);

  @override
  String toString() => '$systemId:$talkgroupId';
}

/// Resolves the stable avoid key for a completed call, or null when the call
/// has no talkgroup or no resolvable system.
TalkgroupKey? talkgroupKeyForCall(CallEntry entry, SystemDirectory systems) {
  final systemId = entry.record.systemIdIn(systems);
  final talkgroupId = entry.record.talkgroupId;
  if (systemId == null || talkgroupId == null) {
    return null;
  }
  return TalkgroupKey(systemId, talkgroupId);
}

import 'calls.dart';
import 'unit_catalogue.dart';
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

/// Display label for a completed call: trimmed `talkgroup_tag`, then the
/// catalogue name for the call's system/id, then `Talkgroup <id>`.
String talkgroupLabelForCall(CallEntry entry, UnitCatalogue catalogue) {
  final tag = entry.record.talkgroupTag.trim();
  final talkgroupId = entry.record.talkgroupId;
  final systemId = entry.record.systemIdIn(catalogue.systems);
  final known = talkgroupId == null || systemId == null
      ? null
      : catalogue.talkgroupName(systemId, talkgroupId);
  if (tag.isNotEmpty) {
    if (known != null && _looksLikeFrequencyTag(tag)) {
      return known;
    }
    return tag;
  }
  if (talkgroupId == null) {
    return 'Unknown talkgroup';
  }
  if (known != null) {
    return known;
  }
  return 'Talkgroup $talkgroupId';
}

bool _looksLikeFrequencyTag(String tag) {
  final match = RegExp(
    r'^(?:talkgroup\s+)?(\d+(?:\.\d+)?)\s*(?:mhz|khz|hz)?$',
    caseSensitive: false,
  ).firstMatch(tag.trim());
  if (match == null) {
    return false;
  }
  final number = match.group(1)!;
  if (number.contains('.')) {
    return true;
  }
  final value = int.tryParse(number);
  return value != null && value >= 10000;
}

/// Catalogue-only talkgroup label for avoids and dialogs.
String talkgroupLabelForKey(UnitCatalogue catalogue, TalkgroupKey key) {
  final known = catalogue.talkgroupName(key.systemId, key.talkgroupId);
  if (known != null) {
    return known;
  }
  return 'Talkgroup ${key.talkgroupId}';
}

/// Catalogue-only system label for avoids and dialogs.
String systemLabelForKey(UnitCatalogue catalogue, TalkgroupKey key) {
  final shortName = catalogue.systems.byId[key.systemId]?.shortName.trim();
  if (shortName != null && shortName.isNotEmpty) {
    return shortName;
  }
  return 'System ${key.systemId}';
}

/// Whether every source unit on [entry] resolves to an explicit own-row name
/// on a known system. Empty sources, unknown systems, pattern names and
/// OTA-only names do not count.
bool isCallAllExplicitlyNamed(CallEntry entry, UnitCatalogue catalogue) {
  final sources = entry.record.srcList;
  if (sources.isEmpty) {
    return false;
  }
  final systemId = entry.record.systemIdIn(catalogue.systems);
  if (systemId == null || !catalogue.systems.byId.containsKey(systemId)) {
    return false;
  }
  for (final source in sources) {
    final key = UnitKey(systemId, source.src);
    if (!catalogue.resolveName(key).hasExplicit) {
      return false;
    }
  }
  return true;
}

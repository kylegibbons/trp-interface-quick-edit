import 'values.dart';

/// Stable identity of a unit: the recorder's system id and numeric unit id.
class UnitKey implements Comparable<UnitKey> {
  const UnitKey(this.systemId, this.unit);

  final int systemId;
  final int unit;

  @override
  int compareTo(UnitKey other) {
    final system = systemId.compareTo(other.systemId);
    if (system != 0) {
      return system;
    }
    return unit.compareTo(other.unit);
  }

  @override
  bool operator ==(Object other) {
    return other is UnitKey && other.systemId == systemId && other.unit == unit;
  }

  @override
  int get hashCode => Object.hash(systemId, unit);

  @override
  String toString() => '$systemId:$unit';
}

/// One configured system, keyed in the app by its stable [id].
class SystemIdentity {
  const SystemIdentity({required this.id, required this.shortName, this.name});

  final int id;
  final String shortName;
  final String? name;
}

/// Maps config short names and run-local engine indexes to stable system ids.
class SystemDirectory {
  SystemDirectory({
    Map<int, SystemIdentity> byId = const <int, SystemIdentity>{},
    Map<int, int> byIndex = const <int, int>{},
  }) : byId = Map<int, SystemIdentity>.unmodifiable(byId),
       byIndex = Map<int, int>.unmodifiable(byIndex),
       _idsByShortName = Map<String, int>.unmodifiable(<String, int>{
         for (final identity in byId.values) identity.shortName: identity.id,
       });

  static final SystemDirectory empty = SystemDirectory();

  final Map<int, SystemIdentity> byId;

  /// Engine run-local system number -> stable system id.
  final Map<int, int> byIndex;

  final Map<String, int> _idsByShortName;

  int? idForShortName(String? shortName) {
    if (shortName == null) {
      return null;
    }
    return _idsByShortName[shortName.trim()];
  }

  int? idForIndex(int? index) {
    if (index == null) {
      return null;
    }
    return byIndex[index];
  }

  String? shortNameForId(int systemId) => byId[systemId]?.shortName;

  /// Resolves a system reference on a call or row. A direct system id wins,
  /// then a short name, then the run-local status index.
  int? resolve({int? systemId, String? shortName, int? index}) {
    if (systemId != null) {
      return systemId;
    }
    final byName = idForShortName(shortName);
    if (byName != null) {
      return byName;
    }
    return idForIndex(index);
  }

  /// Adds or updates systems from a `config` message or config object.
  SystemDirectory withConfigMessage(Map<String, dynamic> message) {
    final config = message['type'] == 'config'
        ? mapValue(message['config'])
        : message;
    return withConfig(config);
  }

  SystemDirectory withConfig(Map<String, dynamic> config) {
    final next = Map<int, SystemIdentity>.of(byId);
    var changed = false;

    void addSystem(Object? value) {
      final system = mapValue(value);
      final id = intValue(system['id']);
      final shortName = stringValue(system['shortName'])?.trim();
      if (id == null || shortName == null || shortName.isEmpty) {
        return;
      }
      final identity = SystemIdentity(
        id: id,
        shortName: shortName,
        name: stringValue(system['name']),
      );
      final existing = next[id];
      if (existing == null ||
          existing.shortName != identity.shortName ||
          existing.name != identity.name) {
        next[id] = identity;
        changed = true;
      }
    }

    for (final system in listValue(config['systems'])) {
      addSystem(system);
    }
    for (final system in listValue(config['conventional'])) {
      addSystem(system);
    }
    if (!changed) {
      return this;
    }
    return SystemDirectory(byId: next, byIndex: byIndex);
  }

  /// Adds status index mappings and any status-provided short names.
  SystemDirectory withStatusMessage(Map<String, dynamic> message) {
    final status = message['type'] == 'status'
        ? mapValue(message['status'])
        : message;
    return withStatus(status);
  }

  SystemDirectory withStatus(Map<String, dynamic> status) {
    final names = status['systemNames'];
    final ids = status['systemIds'];
    final nextById = Map<int, SystemIdentity>.of(byId);
    final nextByIndex = Map<int, int>.of(byIndex);
    var changed = false;

    void addMapping(Object? rawIndex, Object? rawId, Object? rawName) {
      final index = intValue(rawIndex);
      final id = intValue(rawId);
      if (index == null || id == null) {
        return;
      }
      if (nextByIndex[index] != id) {
        nextByIndex[index] = id;
        changed = true;
      }
      final shortName = stringValue(rawName)?.trim();
      if (shortName != null && shortName.isNotEmpty) {
        final existing = nextById[id];
        if (existing == null) {
          nextById[id] = SystemIdentity(id: id, shortName: shortName);
          changed = true;
        } else if (existing.shortName != shortName) {
          nextById[id] = SystemIdentity(
            id: id,
            shortName: shortName,
            name: existing.name,
          );
          changed = true;
        }
      }
    }

    if (names is List && ids is List) {
      final length = names.length < ids.length ? names.length : ids.length;
      for (var index = 0; index < length; index += 1) {
        addMapping(index, ids[index], names[index]);
      }
    } else if (names is Map && ids is Map) {
      for (final entry in names.entries) {
        addMapping(entry.key, ids[entry.key], entry.value);
      }
    }

    // Some status shapes include each system's id and short name directly.
    for (final system in listValue(status['systems'])) {
      final map = mapValue(system);
      final id = intValue(map['id']);
      final shortName = stringValue(map['shortName'])?.trim();
      if (id != null &&
          shortName != null &&
          shortName.isNotEmpty &&
          nextById[id] == null) {
        nextById[id] = SystemIdentity(id: id, shortName: shortName);
        changed = true;
      }
    }

    if (!changed) {
      return this;
    }
    return SystemDirectory(byId: nextById, byIndex: nextByIndex);
  }

  @override
  bool operator ==(Object other) {
    if (other is! SystemDirectory) {
      return false;
    }
    if (byId.length != other.byId.length ||
        byIndex.length != other.byIndex.length) {
      return false;
    }
    for (final entry in byId.entries) {
      final candidate = other.byId[entry.key];
      if (candidate == null ||
          candidate.shortName != entry.value.shortName ||
          candidate.name != entry.value.name) {
        return false;
      }
    }
    for (final entry in byIndex.entries) {
      if (other.byIndex[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAll(
      byId.entries.map(
        (entry) =>
            Object.hash(entry.key, entry.value.shortName, entry.value.name),
      ),
    ),
    Object.hashAll(
      byIndex.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}

import 'dart:convert';
import 'dart:math' as math;

import 'calls.dart';
import 'name_resolver.dart';
import 'unit_key.dart';
import 'values.dart';

const int registryBulkWindowHours = 168;

class RegistryTalkgroupCount {
  const RegistryTalkgroupCount({
    required this.talkgroup,
    required this.count,
    this.name = '',
  });

  final int talkgroup;
  final int count;
  final String name;

  String get alphaTag => name;
}

/// A top-level `recent` row from a `radioQuery {what:"unit"}` answer.
class RegistryTalkgroupRecent {
  const RegistryTalkgroupRecent({
    required this.talkgroup,
    this.name = '',
    this.at,
    this.secs,
  });

  factory RegistryTalkgroupRecent.fromJson(Map<String, dynamic> json) {
    return RegistryTalkgroupRecent(
      talkgroup:
          intValue(json['tg']) ??
          intValue(json['talkgroup']) ??
          intValue(json['talkgroup_id']) ??
          0,
      name: _talkgroupNameFromJson(json),
      at: intValue(json['t']),
      secs: doubleValue(json['secs']),
    );
  }

  final int talkgroup;
  final String name;
  final int? at;
  final double? secs;

  int get tg => talkgroup;
  String get alphaTag => name;
  int? get t => at;
}

/// A top-level `affiliations` row from a `radioQuery {what:"unit"}` answer.
class RegistryTalkgroupAffiliation {
  const RegistryTalkgroupAffiliation({
    required this.talkgroup,
    this.name = '',
    this.at,
  });

  factory RegistryTalkgroupAffiliation.fromJson(Map<String, dynamic> json) {
    return RegistryTalkgroupAffiliation(
      talkgroup:
          intValue(json['tg']) ??
          intValue(json['talkgroup']) ??
          intValue(json['talkgroup_id']) ??
          0,
      name: _talkgroupNameFromJson(json),
      at: intValue(json['t']),
    );
  }

  final int talkgroup;
  final String name;
  final int? at;

  int get tg => talkgroup;
  String get alphaTag => name;
  int? get t => at;
}

String _talkgroupNameFromJson(Map<String, dynamic> json) {
  for (final key in const <String>[
    'alphaTag',
    'alpha_tag',
    'name',
    'tag',
    'description',
    'talkgroupTag',
    'talkgroup_tag',
  ]) {
    final value = stringValue(json[key])?.trim();
    if (value != null && value.isNotEmpty) {
      return value;
    }
  }
  return '';
}

List<RegistryTalkgroupCount> _parseTalkgroupCounts(Object? rawList) {
  final talkgroups = <RegistryTalkgroupCount>[];
  for (final raw in listValue(rawList)) {
    if (raw is List && raw.length >= 2) {
      final tg = intValue(raw[0]);
      final count = intValue(raw[1]);
      if (tg != null && count != null) {
        talkgroups.add(RegistryTalkgroupCount(talkgroup: tg, count: count));
      }
    } else if (raw is Map) {
      final map = mapValue(raw);
      final tg =
          intValue(map['tg']) ??
          intValue(map['talkgroup']) ??
          intValue(map['talkgroup_id']) ??
          intValue(map['number']);
      final count =
          intValue(map['n']) ??
          intValue(map['count']) ??
          intValue(map['calls']);
      if (tg != null && count != null) {
        talkgroups.add(
          RegistryTalkgroupCount(
            talkgroup: tg,
            count: count,
            name: _talkgroupNameFromJson(map),
          ),
        );
      }
    }
  }
  return talkgroups;
}

class RegistryPartner {
  const RegistryPartner({required this.unit, required this.count});

  final int unit;
  final int count;
}

/// One `radioQuery {what:"units"}` row (and the `row` of a `unit` answer).
class RegistryUnitRow {
  const RegistryUnitRow({
    required this.unit,
    this.alias = '',
    this.first,
    this.last,
    this.lastTx,
    this.tx = 0,
    this.txSecs = 0,
    this.aff,
    this.affT,
    this.reg,
    this.talkgroups = const <RegistryTalkgroupCount>[],
    this.partners = const <RegistryPartner>[],
    this.isNew = false,
  });

  factory RegistryUnitRow.fromJson(Map<String, dynamic> json) {
    final talkgroups = _parseTalkgroupCounts(json['tgs']);
    final partners = <RegistryPartner>[];
    for (final raw in listValue(json['partners'])) {
      if (raw is List && raw.length >= 2) {
        final unit = intValue(raw[0]);
        final count = intValue(raw[1]);
        if (unit != null && count != null) {
          partners.add(RegistryPartner(unit: unit, count: count));
        }
      } else if (raw is Map) {
        final map = mapValue(raw);
        final unit = intValue(map['unit']);
        final count = intValue(map['n']) ?? intValue(map['count']);
        if (unit != null && count != null) {
          partners.add(RegistryPartner(unit: unit, count: count));
        }
      }
    }
    return RegistryUnitRow(
      unit: intValue(json['unit']) ?? 0,
      alias: stringValue(json['alias']) ?? '',
      first: intValue(json['first']),
      last: intValue(json['last']),
      lastTx: intValue(json['lastTx']),
      tx: math.max(0, intValue(json['tx']) ?? 0),
      txSecs: math.max(0, doubleValue(json['txSecs']) ?? 0),
      aff: intValue(json['aff']),
      affT: intValue(json['affT']),
      reg: boolValue(json['reg']),
      talkgroups: List<RegistryTalkgroupCount>.unmodifiable(talkgroups),
      partners: List<RegistryPartner>.unmodifiable(partners),
      isNew: boolValue(json['new']) ?? false,
    );
  }

  final int unit;

  /// The recorder's mode-combined display alias. Not used as a name source.
  final String alias;
  final int? first;
  final int? last;
  final int? lastTx;
  final int tx;
  final double txSecs;
  final int? aff;
  final int? affT;
  final bool? reg;
  final List<RegistryTalkgroupCount> talkgroups;
  final List<RegistryPartner> partners;
  final bool isNew;
}

class RadioCaps {
  const RadioCaps({this.talkgroups, this.radios, this.days});

  factory RadioCaps.fromJson(Map<String, dynamic> json) {
    int? cap(Object? value) {
      final parsed = intValue(value);
      return parsed != null && parsed > 0 ? parsed : null;
    }

    return RadioCaps(
      talkgroups: cap(json['talkgroups']),
      radios: cap(json['radios']),
      days: cap(json['days']),
    );
  }

  final int? talkgroups;
  final int? radios;
  final int? days;
}

class SystemRegistrySummary {
  const SystemRegistrySummary({
    this.since,
    this.talkgroups = 0,
    this.tgs24h = 0,
    this.units = 0,
    this.units1h = 0,
    this.units24h = 0,
    this.newUnits24h = 0,
    this.unknownTgs24h = 0,
    this.baseline = false,
  });

  factory SystemRegistrySummary.fromJson(Map<String, dynamic> json) {
    return SystemRegistrySummary(
      since: intValue(json['since']),
      talkgroups: intValue(json['talkgroups']) ?? 0,
      tgs24h: intValue(json['tgs24h']) ?? 0,
      units: intValue(json['units']) ?? 0,
      units1h: intValue(json['units1h']) ?? 0,
      units24h: intValue(json['units24h']) ?? 0,
      newUnits24h: intValue(json['newUnits24h']) ?? 0,
      unknownTgs24h: intValue(json['unknownTgs24h']) ?? 0,
      baseline: boolValue(json['baseline']) ?? false,
    );
  }

  final int? since;
  final int talkgroups;
  final int tgs24h;
  final int units;
  final int units1h;
  final int units24h;
  final int newUnits24h;
  final int unknownTgs24h;
  final bool baseline;
}

/// The `radioQuery {what:"summary"}` answer. Systems stay keyed by short name
/// until a [SystemDirectory] resolves them to stable ids.
class RegistrySummary {
  const RegistrySummary({
    this.caps = const RadioCaps(),
    this.systems = const <String, SystemRegistrySummary>{},
  });

  factory RegistrySummary.fromMessage(Map<String, dynamic> message) {
    final caps = RadioCaps.fromJson(
      message['caps'] is Map
          ? mapValue(message['caps'])
          : const <String, dynamic>{},
    );
    final systems = <String, SystemRegistrySummary>{};
    final rawSystems = mapValue(message['systems']);
    for (final entry in rawSystems.entries) {
      systems[entry.key] = SystemRegistrySummary.fromJson(
        mapValue(entry.value),
      );
    }
    return RegistrySummary(
      caps: caps,
      systems: Map<String, SystemRegistrySummary>.unmodifiable(systems),
    );
  }

  final RadioCaps caps;
  final Map<String, SystemRegistrySummary> systems;
}

/// A `radioQuery {what:"units"}` answer.
class RegistryUnitsResult {
  const RegistryUnitsResult({
    this.shortName,
    this.hours,
    this.total,
    this.rows = const <RegistryUnitRow>[],
    this.error,
  });

  factory RegistryUnitsResult.fromMessage(Map<String, dynamic> message) {
    final rows = <RegistryUnitRow>[];
    for (final raw in listValue(message['rows'])) {
      if (raw is Map) {
        final map = mapValue(raw);
        if (intValue(map['unit']) != null) {
          rows.add(RegistryUnitRow.fromJson(map));
        }
      }
    }
    return RegistryUnitsResult(
      shortName: stringValue(message['system']),
      hours: intValue(message['hours']),
      total: intValue(message['total']),
      rows: List<RegistryUnitRow>.unmodifiable(rows),
      error: stringValue(message['error']),
    );
  }

  final String? shortName;
  final int? hours;
  final int? total;
  final List<RegistryUnitRow> rows;
  final String? error;
}

/// A `radioQuery {what:"unit"}` answer. `row` is null for an unknown unit.
class RegistryUnitResult {
  const RegistryUnitResult({
    this.shortName,
    this.unit,
    this.row,
    this.recent = const <RegistryTalkgroupRecent>[],
    this.talkgroups = const <RegistryTalkgroupCount>[],
    this.affiliations = const <RegistryTalkgroupAffiliation>[],
    this.error,
  });

  factory RegistryUnitResult.fromMessage(Map<String, dynamic> message) {
    final rawRow = message['row'];
    final rowMap = rawRow is Map ? mapValue(rawRow) : null;
    final row = rowMap != null && intValue(rowMap['unit']) != null
        ? RegistryUnitRow.fromJson(rowMap)
        : null;
    final recent = <RegistryTalkgroupRecent>[];
    for (final raw in listValue(message['recent'])) {
      if (raw is Map) {
        final map = mapValue(raw);
        if (map['tg'] != null || map['talkgroup'] != null) {
          recent.add(RegistryTalkgroupRecent.fromJson(map));
        }
      }
    }
    final affiliations = <RegistryTalkgroupAffiliation>[];
    for (final raw in listValue(message['affiliations'])) {
      if (raw is Map) {
        final map = mapValue(raw);
        if (map['tg'] != null || map['talkgroup'] != null) {
          affiliations.add(RegistryTalkgroupAffiliation.fromJson(map));
        }
      }
    }
    return RegistryUnitResult(
      shortName: stringValue(message['system']),
      unit: intValue(message['unit']),
      row: row,
      recent: List<RegistryTalkgroupRecent>.unmodifiable(recent),
      talkgroups: List<RegistryTalkgroupCount>.unmodifiable(
        _parseTalkgroupCounts(message['tgs']),
      ),
      affiliations: List<RegistryTalkgroupAffiliation>.unmodifiable(
        affiliations,
      ),
      error: stringValue(message['error']),
    );
  }

  final String? shortName;
  final int? unit;
  final RegistryUnitRow? row;
  final List<RegistryTalkgroupRecent> recent;
  final List<RegistryTalkgroupCount> talkgroups;
  final List<RegistryTalkgroupAffiliation> affiliations;
  final String? error;

  /// Alias matching the top-level `tgs` wire field.
  List<RegistryTalkgroupCount> get tgs => talkgroups;
}

/// What a bulk registry load covered and what it could not enumerate.
class RegistryCoverage {
  const RegistryCoverage({
    required this.loadedRows,
    this.total,
    this.hours,
    this.retainedUnits,
  });

  final int loadedRows;

  /// Rows matching the query's time window before `limit`.
  final int? total;
  final int? hours;

  /// `summary.units`: every retained row, including older than the query window.
  final int? retainedUnits;

  bool get truncatedByLimit => total != null && loadedRows < total!;

  bool get hasUnlistedOlder {
    final retained = retainedUnits;
    if (retained == null) {
      return false;
    }
    return retained > (total ?? loadedRows);
  }

  bool get isComplete => !truncatedByLimit && !hasUnlistedOlder;

  bool get possiblyTruncated => truncatedByLimit || hasUnlistedOlder;
}

class RegistrySystemState {
  const RegistrySystemState({this.summary, this.coverage, this.error});

  final SystemRegistrySummary? summary;
  final RegistryCoverage? coverage;
  final String? error;

  RegistrySystemState copyWith({
    SystemRegistrySummary? summary,
    RegistryCoverage? coverage,
    String? error,
    bool clearError = false,
  }) {
    return RegistrySystemState(
      summary: summary ?? this.summary,
      coverage: coverage ?? this.coverage,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Query plan for the startup bulk registry load: the retained window query
/// is capped at 168 hours by the recorder, so it is a last-7-days view.
class RegistryBulkPlan {
  const RegistryBulkPlan({
    required this.shortName,
    required this.hours,
    required this.limit,
  });

  final String shortName;
  final int hours;
  final int limit;

  Map<String, dynamic> toQueryJson() {
    return <String, dynamic>{
      'what': 'units',
      'system': shortName,
      'hours': hours,
      'limit': limit,
    };
  }
}

RegistryBulkPlan planRegistryBulkLoad({
  required String shortName,
  RadioCaps caps = const RadioCaps(),
  int? summaryUnits,
}) {
  final cap = caps.radios;
  final limit = cap != null && cap > 0 ? cap : math.max(summaryUnits ?? 0, 1);
  return RegistryBulkPlan(
    shortName: shortName,
    hours: registryBulkWindowHours,
    limit: limit,
  );
}

FirstUnitQuery buildUnitQuery({required String shortName, required int unit}) {
  return FirstUnitQuery(
    shortName: shortName,
    unit: unit,
    toQueryJson: <String, dynamic>{
      'what': 'unit',
      'system': shortName,
      'key': unit,
    },
  );
}

class FirstUnitQuery {
  const FirstUnitQuery({
    required this.shortName,
    required this.unit,
    required this.toQueryJson,
  });

  final String shortName;
  final int unit;
  final Map<String, dynamic> toQueryJson;
}

/// A merged catalogue unit. Counts and last-heard are monotonic.
class CatalogueUnit {
  const CatalogueUnit({
    required this.key,
    this.registry,
    this.firstHeard,
    this.lastHeard,
    this.lastTx,
    this.transmissions = 0,
    this.txSecs = 0,
    this.dataRevision = 0,
    this.lastTalkgroupId,
    this.lastTalkgroupName,
    this.lastTalkgroupAt,
    this.talkgroups = const <RegistryTalkgroupCount>[],
    this.recent = const <RegistryTalkgroupRecent>[],
    this.affiliations = const <RegistryTalkgroupAffiliation>[],
  });

  final UnitKey key;
  final RegistryUnitRow? registry;
  final int? firstHeard;
  final int? lastHeard;
  final int? lastTx;
  final int transmissions;
  final double txSecs;

  /// Catalogue revision of the newest local observation/row applied.
  final int dataRevision;

  /// Talkgroup of the newest observation (call or registry recent row).
  final int? lastTalkgroupId;

  /// Name carried by that observation, if any.
  final String? lastTalkgroupName;

  /// Unix seconds of the newest talkgroup observation.
  final int? lastTalkgroupAt;

  /// Talkgroups the unit has been seen on, with merged counts and names.
  final List<RegistryTalkgroupCount> talkgroups;
  final List<RegistryTalkgroupRecent> recent;
  final List<RegistryTalkgroupAffiliation> affiliations;

  CatalogueUnit copyWith({
    RegistryUnitRow? registry,
    int? firstHeard,
    int? lastHeard,
    int? lastTx,
    int? transmissions,
    double? txSecs,
    int? dataRevision,
    int? lastTalkgroupId,
    String? lastTalkgroupName,
    bool clearLastTalkgroupName = false,
    int? lastTalkgroupAt,
    List<RegistryTalkgroupCount>? talkgroups,
    List<RegistryTalkgroupRecent>? recent,
    List<RegistryTalkgroupAffiliation>? affiliations,
  }) {
    return CatalogueUnit(
      key: key,
      registry: registry ?? this.registry,
      firstHeard: firstHeard ?? this.firstHeard,
      lastHeard: lastHeard ?? this.lastHeard,
      lastTx: lastTx ?? this.lastTx,
      transmissions: transmissions ?? this.transmissions,
      txSecs: txSecs ?? this.txSecs,
      dataRevision: dataRevision ?? this.dataRevision,
      lastTalkgroupId: lastTalkgroupId ?? this.lastTalkgroupId,
      lastTalkgroupName: clearLastTalkgroupName
          ? null
          : (lastTalkgroupName ?? this.lastTalkgroupName),
      lastTalkgroupAt: lastTalkgroupAt ?? this.lastTalkgroupAt,
      talkgroups: talkgroups ?? this.talkgroups,
      recent: recent ?? this.recent,
      affiliations: affiliations ?? this.affiliations,
    );
  }
}

class TransmissionKey {
  const TransmissionKey(this.systemId, this.transmissionId);

  final int systemId;
  final String transmissionId;

  @override
  bool operator ==(Object other) {
    return other is TransmissionKey &&
        other.systemId == systemId &&
        other.transmissionId == transmissionId;
  }

  @override
  int get hashCode => Object.hash(systemId, transmissionId);

  @override
  String toString() => '$systemId:$transmissionId';
}

class CatalogueRequest {
  const CatalogueRequest(this.revision);

  final int revision;
}

/// Immutable merge of registry rows, name rows, aliases, MDC markers and calls.
class UnitCatalogue {
  UnitCatalogue({
    SystemDirectory? systems,
    Map<int, List<UnitNameRow>>? nameRows,
    Map<int, Map<int, String>>? aliases,
    Map<int, Map<int, String>>? talkgroupNames,
    Map<int, Set<int>>? mdcUnits,
    Map<UnitKey, CatalogueUnit>? units,
    Set<TransmissionKey>? observedTransmissions,
    Map<int, RegistrySystemState>? registryStates,
    this.revision = 0,
  }) : systems = systems ?? SystemDirectory.empty,
       talkgroupNames = Map<int, Map<int, String>>.unmodifiable(
         <int, Map<int, String>>{
           for (final entry
               in (talkgroupNames ?? const <int, Map<int, String>>{}).entries)
             entry.key: Map<int, String>.unmodifiable(entry.value),
         },
       ),
       nameRows = Map<int, List<UnitNameRow>>.unmodifiable(
         <int, List<UnitNameRow>>{
           for (final entry
               in (nameRows ?? const <int, List<UnitNameRow>>{}).entries)
             entry.key: List<UnitNameRow>.unmodifiable(entry.value),
         },
       ),
       aliases = Map<int, Map<int, String>>.unmodifiable(
         <int, Map<int, String>>{
           for (final entry
               in (aliases ?? const <int, Map<int, String>>{}).entries)
             entry.key: Map<int, String>.unmodifiable(entry.value),
         },
       ),
       mdcUnits = Map<int, Set<int>>.unmodifiable(<int, Set<int>>{
         for (final entry in (mdcUnits ?? const <int, Set<int>>{}).entries)
           entry.key: Set<int>.unmodifiable(entry.value),
       }),
       units = Map<UnitKey, CatalogueUnit>.unmodifiable(
         units ?? const <UnitKey, CatalogueUnit>{},
       ),
       observedTransmissions = Set<TransmissionKey>.unmodifiable(
         observedTransmissions ?? const <TransmissionKey>{},
       ),
       registryStates = Map<int, RegistrySystemState>.unmodifiable(
         registryStates ?? const <int, RegistrySystemState>{},
       ),
       _resolvers = <int, UnitNameResolver>{
         for (final entry
             in (nameRows ?? const <int, List<UnitNameRow>>{}).entries)
           entry.key: UnitNameResolver(entry.value),
       };

  static final UnitCatalogue empty = UnitCatalogue();

  final SystemDirectory systems;
  final Map<int, List<UnitNameRow>> nameRows;
  final Map<int, Map<int, String>> aliases;
  final Map<int, Map<int, String>> talkgroupNames;
  final Map<int, Set<int>> mdcUnits;
  final Map<UnitKey, CatalogueUnit> units;
  final Set<TransmissionKey> observedTransmissions;
  final Map<int, RegistrySystemState> registryStates;
  final int revision;

  final Map<int, UnitNameResolver> _resolvers;

  CatalogueRequest beginRequest() => CatalogueRequest(revision);

  UnitNameResolver resolverFor(int systemId) {
    return _resolvers[systemId] ?? UnitNameResolver.empty;
  }

  CatalogueUnit? unit(UnitKey key) => units[key];

  String? aliasFor(UnitKey key) => aliases[key.systemId]?[key.unit];

  String? talkgroupName(int systemId, int talkgroupId) {
    final names = talkgroupNames[systemId];
    if (names == null || names.isEmpty) {
      return null;
    }
    final direct = _cleanTalkgroupName(names[talkgroupId]);
    if (direct != null) {
      return direct;
    }
    if (talkgroupId < 100000) {
      return null;
    }
    for (final candidate in _analogTalkgroupCandidates(talkgroupId)) {
      final name = _cleanTalkgroupName(names[candidate]);
      if (name != null) {
        return name;
      }
    }
    for (final entry in names.entries) {
      if (entry.key >= 1000000 &&
          (entry.key ~/ 1000 == talkgroupId ||
              (entry.key / 1000).round() == talkgroupId)) {
        final name = _cleanTalkgroupName(entry.value);
        if (name != null) {
          return name;
        }
      }
    }
    return null;
  }

  static String? _cleanTalkgroupName(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static List<int> _analogTalkgroupCandidates(int talkgroupId) {
    final candidates = <int>[];
    if (talkgroupId >= 1000000) {
      final base = talkgroupId ~/ 10;
      candidates.add(base);
      candidates.add(base * 1000);
    }
    candidates.add(talkgroupId * 1000);
    return candidates;
  }

  String? talkgroupNameFor(int systemId, int talkgroupId) =>
      talkgroupName(systemId, talkgroupId);

  String? resolveTalkgroupName(
    int systemId,
    int? talkgroupId, {
    String? fallback,
  }) {
    if (talkgroupId == null) {
      return null;
    }
    final known = talkgroupName(systemId, talkgroupId);
    if (known != null) {
      return known;
    }
    final trimmedFallback = fallback?.trim();
    return trimmedFallback == null || trimmedFallback.isEmpty
        ? null
        : trimmedFallback;
  }

  bool isMdc(UnitKey key) =>
      mdcUnits[key.systemId]?.contains(key.unit) ?? false;

  ResolvedName resolveName(UnitKey key) {
    return resolverFor(key.systemId).resolve(key.unit, otaAlias: aliasFor(key));
  }

  ResolvedName previewInheritedName(UnitKey key) {
    return resolverFor(key.systemId)
        .previewInherited(key.unit, otaAlias: aliasFor(key));
  }

  SystemRegistrySummary? summaryFor(int systemId) {
    return registryStates[systemId]?.summary;
  }

  RegistryCoverage? coverageFor(int systemId) {
    return registryStates[systemId]?.coverage;
  }

  UnitCatalogue withSystems(SystemDirectory next) {
    if (next == systems) {
      return this;
    }
    return UnitCatalogue(
      systems: next,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: units,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withConfigMessage(Map<String, dynamic> message) {
    return withSystems(systems.withConfigMessage(message));
  }

  UnitCatalogue withStatusMessage(Map<String, dynamic> message) {
    return withSystems(systems.withStatusMessage(message));
  }

  UnitCatalogue withTalkgroups(int systemId, Map<int, String> names) {
    final previous = talkgroupNames[systemId] ?? const <int, String>{};
    final normalized = <int, String>{
      for (final entry in names.entries)
        if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
    };
    if (_stringMapEquals(previous, normalized)) {
      return this;
    }
    final next = Map<int, Map<int, String>>.of(talkgroupNames);
    if (normalized.isEmpty) {
      next.remove(systemId);
    } else {
      next[systemId] = normalized;
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: next,
      mdcUnits: mdcUnits,
      units: units,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withTalkgroupsMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(stringValue(message['system']));
    if (systemId == null) {
      return this;
    }
    final names = <int, String>{};
    for (final raw in listValue(message['talkgroups'])) {
      if (raw is! Map) {
        continue;
      }
      final row = mapValue(raw);
      final talkgroup =
          intValue(row['number']) ??
          intValue(row['tg']) ??
          intValue(row['talkgroup']) ??
          intValue(row['talkgroup_id']) ??
          intValue(row['talkgroupId']);
      if (talkgroup == null) {
        continue;
      }
      final name = _talkgroupNameFromJson(row);
      if (name.isNotEmpty) {
        names[talkgroup] = name;
      }
    }
    return withTalkgroups(systemId, names);
  }

  UnitCatalogue withUnitNames(int systemId, List<UnitNameRow> rows) {
    final previous = nameRows[systemId] ?? const <UnitNameRow>[];
    if (_rowsEqual(previous, rows)) {
      return this;
    }
    final nextNameRows = Map<int, List<UnitNameRow>>.of(nameRows);
    nextNameRows[systemId] = rows;
    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    var changedUnits = false;
    for (final ownUnit in UnitNameResolver(rows).ownUnits) {
      final key = UnitKey(systemId, ownUnit);
      if (!nextUnits.containsKey(key)) {
        nextUnits[key] = CatalogueUnit(key: key, dataRevision: revision + 1);
        changedUnits = true;
      }
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nextNameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: changedUnits ? nextUnits : units,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withUnitNamesMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(stringValue(message['system']));
    if (systemId == null) {
      return this;
    }
    final rows = <UnitNameRow>[];
    for (final raw in listValue(message['unitNames'])) {
      if (raw is Map) {
        rows.add(UnitNameRow.fromJson(mapValue(raw)));
      }
    }
    return withUnitNames(systemId, rows);
  }

  UnitCatalogue withUnitNameEdited({
    required int systemId,
    required int unit,
    required String name,
    Map<String, dynamic>? origin,
  }) {
    final previous = nameRows[systemId] ?? const <UnitNameRow>[];
    final next = applyUnitNameEdit(
      previous,
      unit: unit,
      name: name,
      origin: origin,
    );
    if (_rowsEqual(previous, next)) {
      return this;
    }
    return withUnitNames(systemId, next);
  }

  UnitCatalogue withUnitNameEditedMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(stringValue(message['system']));
    final unit = intValue(message['unit']);
    final name = stringValue(message['name']);
    if (systemId == null || unit == null || name == null) {
      return this;
    }
    return withUnitNameEdited(
      systemId: systemId,
      unit: unit,
      name: name,
      origin: message['origin'] is Map ? mapValue(message['origin']) : null,
    );
  }

  UnitCatalogue withAlias(int systemId, int unit, String alias) {
    final trimmed = alias.trim();
    final existing = aliases[systemId]?[unit];
    if (trimmed.isEmpty) {
      if (existing == null) {
        return this;
      }
      final nextSystemAliases = Map<int, String>.of(aliases[systemId]!);
      nextSystemAliases.remove(unit);
      final nextAliases = Map<int, Map<int, String>>.of(aliases);
      if (nextSystemAliases.isEmpty) {
        nextAliases.remove(systemId);
      } else {
        nextAliases[systemId] = nextSystemAliases;
      }
      return UnitCatalogue(
        systems: systems,
        nameRows: nameRows,
        aliases: nextAliases,
        talkgroupNames: talkgroupNames,
        mdcUnits: mdcUnits,
        units: units,
        observedTransmissions: observedTransmissions,
        registryStates: registryStates,
        revision: revision + 1,
      );
    }
    if (existing == trimmed) {
      return this;
    }
    final nextAliases = Map<int, Map<int, String>>.of(aliases);
    nextAliases[systemId] = <int, String>{...?aliases[systemId], unit: trimmed};
    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    final key = UnitKey(systemId, unit);
    nextUnits.putIfAbsent(
      key,
      () => CatalogueUnit(key: key, dataRevision: revision + 1),
    );
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: nextAliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: nextUnits,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withAliasMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(stringValue(message['system']));
    final unit = intValue(message['unit']);
    final alias = stringValue(message['alias']);
    if (systemId == null || unit == null || alias == null) {
      return this;
    }
    return withAlias(systemId, unit, alias);
  }

  UnitCatalogue withAliasesCsv(int systemId, String csv) {
    final parsed = parseUnitAliasesCsv(csv);
    if (parsed.isEmpty) {
      return this;
    }
    final nextAliases = Map<int, Map<int, String>>.of(aliases);
    var changed = false;
    final nextSystem = Map<int, String>.of(aliases[systemId] ?? const {});
    for (final entry in parsed.entries) {
      if (entry.value.isEmpty) {
        if (nextSystem.remove(entry.key) != null) {
          changed = true;
        }
      } else if (nextSystem[entry.key] != entry.value) {
        nextSystem[entry.key] = entry.value;
        changed = true;
      }
    }
    if (!changed) {
      return this;
    }
    if (nextSystem.isEmpty) {
      nextAliases.remove(systemId);
    } else {
      nextAliases[systemId] = nextSystem;
    }
    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    for (final unit in parsed.keys) {
      final key = UnitKey(systemId, unit);
      nextUnits.putIfAbsent(
        key,
        () => CatalogueUnit(key: key, dataRevision: revision + 1),
      );
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: nextAliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: nextUnits,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withAliasesCsvMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(stringValue(message['system']));
    final csv = stringValue(message['csv']);
    if (systemId == null || csv == null) {
      return this;
    }
    return withAliasesCsv(systemId, csv);
  }

  UnitCatalogue withMdcUnits(int systemId, Iterable<int> unitsToMark) {
    final current = mdcUnits[systemId] ?? const <int>{};
    final added = unitsToMark.where((unit) => !current.contains(unit)).toList();
    if (added.isEmpty) {
      return this;
    }
    final nextMdc = Map<int, Set<int>>.of(mdcUnits);
    nextMdc[systemId] = <int>{...current, ...added};
    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    for (final unit in added) {
      final key = UnitKey(systemId, unit);
      nextUnits.putIfAbsent(
        key,
        () => CatalogueUnit(key: key, dataRevision: revision + 1),
      );
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: nextMdc,
      units: nextUnits,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withMdcUnitsMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(stringValue(message['system']));
    if (systemId == null) {
      return this;
    }
    final unitsToMark = <int>[];
    for (final raw in listValue(message['units'])) {
      final unit = intValue(raw);
      if (unit != null) {
        unitsToMark.add(unit);
      }
    }
    return withMdcUnits(systemId, unitsToMark);
  }

  UnitCatalogue withRegistrySummary(RegistrySummary summary) {
    var nextStates = Map<int, RegistrySystemState>.of(registryStates);
    var changed = false;
    for (final entry in summary.systems.entries) {
      final systemId = systems.idForShortName(entry.key);
      if (systemId == null) {
        continue;
      }
      final previous = nextStates[systemId];
      final coverage = previous?.coverage == null
          ? null
          : RegistryCoverage(
              loadedRows: previous!.coverage!.loadedRows,
              total: previous.coverage!.total,
              hours: previous.coverage!.hours,
              retainedUnits: entry.value.units,
            );
      nextStates[systemId] = RegistrySystemState(
        summary: entry.value,
        coverage: coverage,
        error: previous?.error,
      );
      changed = true;
    }
    if (!changed) {
      return this;
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: units,
      observedTransmissions: observedTransmissions,
      registryStates: nextStates,
      revision: revision + 1,
    );
  }

  UnitCatalogue withRegistrySummaryMessage(Map<String, dynamic> message) {
    return withRegistrySummary(RegistrySummary.fromMessage(message));
  }

  UnitCatalogue withRegistryUnits(int systemId, RegistryUnitsResult result) {
    final previousState = registryStates[systemId];
    if (result.error != null) {
      final nextStates = Map<int, RegistrySystemState>.of(registryStates);
      nextStates[systemId] = RegistrySystemState(
        summary: previousState?.summary,
        coverage: previousState?.coverage,
        error: result.error,
      );
      return UnitCatalogue(
        systems: systems,
        nameRows: nameRows,
        aliases: aliases,
        talkgroupNames: talkgroupNames,
        mdcUnits: mdcUnits,
        units: units,
        observedTransmissions: observedTransmissions,
        registryStates: nextStates,
        revision: revision + 1,
      );
    }

    final revisionAfter = revision + 1;
    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    for (final row in result.rows) {
      final key = UnitKey(systemId, row.unit);
      final existing = nextUnits[key];
      nextUnits[key] = _mergeRegistryRow(
        existing ?? CatalogueUnit(key: key),
        row,
        revisionAfter,
      );
    }
    final coverage = RegistryCoverage(
      loadedRows: result.rows.length,
      total: result.total,
      hours: result.hours,
      retainedUnits: previousState?.summary?.units,
    );
    final nextStates = Map<int, RegistrySystemState>.of(registryStates);
    nextStates[systemId] = RegistrySystemState(
      summary: previousState?.summary,
      coverage: coverage,
      error: null,
    );
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: nextUnits,
      observedTransmissions: observedTransmissions,
      registryStates: nextStates,
      revision: revisionAfter,
    );
  }

  UnitCatalogue withRegistryUnitsMessage(Map<String, dynamic> message) {
    final systemId = systems.idForShortName(
      stringValue(message['system']) ?? '',
    );
    if (systemId == null) {
      return this;
    }
    return withRegistryUnits(
      systemId,
      RegistryUnitsResult.fromMessage(message),
    );
  }

  /// Merges one single-unit query result. A reply started before a newer local
  /// observation never reduces counts, talkgroups or last-heard, and never
  /// replaces a newer row already stored.
  UnitCatalogue withRegistryUnitResult(
    int systemId,
    RegistryUnitResult result, {
    int? startedAtRevision,
  }) {
    final unitId = result.row?.unit ?? result.unit;
    if (unitId == null) {
      return this;
    }
    final key = UnitKey(systemId, unitId);
    final existing = units[key];
    final isStale =
        startedAtRevision != null &&
        existing != null &&
        startedAtRevision < existing.dataRevision;
    if (isStale && existing.registry != null) {
      return this;
    }
    final row = result.row;
    final hasDetail =
        result.recent.isNotEmpty ||
        result.talkgroups.isNotEmpty ||
        result.affiliations.isNotEmpty;
    if (row == null && !hasDetail) {
      return this;
    }
    final nextRevision = revision + 1;
    final dataRevision = existing != null && isStale
        ? existing.dataRevision
        : nextRevision;
    var merged = existing ?? CatalogueUnit(key: key);
    if (row != null) {
      merged = _mergeRegistryRow(merged, row, dataRevision);
    }
    if (hasDetail) {
      merged = _mergeRegistryDetail(merged, result, dataRevision);
    }
    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    nextUnits[key] = merged;
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: nextUnits,
      observedTransmissions: observedTransmissions,
      registryStates: registryStates,
      revision: nextRevision,
    );
  }

  UnitCatalogue withRegistryUnit(
    int systemId,
    RegistryUnitRow row, {
    int? startedAtRevision,
  }) {
    return withRegistryUnitResult(
      systemId,
      RegistryUnitResult(unit: row.unit, row: row),
      startedAtRevision: startedAtRevision,
    );
  }

  UnitCatalogue withRegistryUnitMessage(
    Map<String, dynamic> message, {
    int? startedAtRevision,
  }) {
    final result = RegistryUnitResult.fromMessage(message);
    final systemId = systems.idForShortName(result.shortName ?? '');
    if (systemId == null) {
      return this;
    }
    return withRegistryUnitResult(
      systemId,
      result,
      startedAtRevision: startedAtRevision,
    );
  }

  /// Updates the catalogue from a completed call or greeting history entry.
  ///
  /// Each unique `(system_id, transmission_id)` raises participating units'
  /// transmission count once, so duplicate site copies do not count twice.
  UnitCatalogue withCall(CallEntry entry) {
    final record = entry.record;
    final systemId = record.systemIdIn(systems);
    if (systemId == null) {
      return this;
    }

    final sourcesByUnit = <int, List<CallSource>>{};
    for (final source in record.srcList) {
      sourcesByUnit.putIfAbsent(source.src, () => <CallSource>[]).add(source);
    }

    final transmissionId = record.transmissionId?.trim();
    final identity = transmissionId != null && transmissionId.isNotEmpty
        ? transmissionId
        : 'path:${entry.path}';
    final transmissionKey = TransmissionKey(systemId, identity);
    final alreadySeen = observedTransmissions.contains(transmissionKey);
    final nextObserved = Set<TransmissionKey>.of(observedTransmissions);
    final newlyObserved = !alreadySeen;
    if (newlyObserved) {
      nextObserved.add(transmissionKey);
    }

    final nextUnits = Map<UnitKey, CatalogueUnit>.of(units);
    final nextAliases = Map<int, Map<int, String>>.of(aliases);
    final nextMdc = Map<int, Set<int>>.of(mdcUnits);
    var changed = false;
    final nextRevision = revision + 1;
    final callLastHeard = record.lastHeardSeconds;

    for (final unitEntry in sourcesByUnit.entries) {
      final unit = unitEntry.key;
      final sources = unitEntry.value;
      final key = UnitKey(systemId, unit);
      final existing = nextUnits[key] ?? CatalogueUnit(key: key);
      var updated = existing;
      var unitChanged = false;

      final lastHeard = existing.lastHeard;
      if (lastHeard == null || callLastHeard > lastHeard) {
        updated = updated.copyWith(lastHeard: callLastHeard);
        unitChanged = true;
      }
      final lastTx = existing.lastTx;
      if (lastTx == null || callLastHeard > lastTx) {
        updated = updated.copyWith(lastTx: callLastHeard);
        unitChanged = true;
      }
      if (newlyObserved) {
        updated = updated.copyWith(transmissions: existing.transmissions + 1);
        unitChanged = true;
      }
      final talkgroupUpdated = _mergeLastTalkgroup(
        updated,
        talkgroupId: record.talkgroupId,
        name: record.talkgroupTag,
        at: callLastHeard,
      );
      if (talkgroupUpdated.lastTalkgroupId != updated.lastTalkgroupId ||
          talkgroupUpdated.lastTalkgroupName != updated.lastTalkgroupName ||
          talkgroupUpdated.lastTalkgroupAt != updated.lastTalkgroupAt) {
        updated = talkgroupUpdated;
        unitChanged = true;
      }
      if (unitChanged) {
        updated = updated.copyWith(dataRevision: nextRevision);
        nextUnits[key] = updated;
        changed = true;
      } else if (!nextUnits.containsKey(key)) {
        nextUnits[key] = updated;
        changed = true;
      }

      String tagOta = '';
      for (final source in sources) {
        if (source.tagOta.trim().isNotEmpty) {
          tagOta = source.tagOta.trim();
          break;
        }
      }
      if (tagOta.isNotEmpty && (nextAliases[systemId]?[unit] ?? '').isEmpty) {
        nextAliases[systemId] = <int, String>{
          ...?nextAliases[systemId],
          unit: tagOta,
        };
        changed = true;
      }
      if (sources.any((source) => source.isMdc1200)) {
        final currentMdc = nextMdc[systemId] ?? const <int>{};
        if (!currentMdc.contains(unit)) {
          nextMdc[systemId] = <int>{...currentMdc, unit};
          changed = true;
        }
      }
    }

    if (!changed) {
      return this;
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: nextAliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: nextMdc,
      units: nextUnits,
      observedTransmissions: nextObserved,
      registryStates: registryStates,
      revision: nextRevision,
    );
  }

  UnitCatalogue withCalls(Iterable<CallEntry> entries) {
    var result = this;
    for (final entry in entries) {
      result = result.withCall(entry);
    }
    return result;
  }

  /// Clears session-scoped observations; used when a fresh greeting replaces
  /// the session state.
  UnitCatalogue resetSession({
    Iterable<UnitKey> preserveUnits = const <UnitKey>[],
  }) {
    final preserved = <UnitKey, CatalogueUnit>{};
    for (final key in preserveUnits) {
      final unit = units[key];
      if (unit != null) {
        preserved[key] = unit;
      }
    }
    return UnitCatalogue(
      systems: systems,
      units: preserved,
      revision: revision + 1,
    );
  }

  UnitCatalogue clearObservedTransmissions() {
    if (observedTransmissions.isEmpty) {
      return this;
    }
    return UnitCatalogue(
      systems: systems,
      nameRows: nameRows,
      aliases: aliases,
      talkgroupNames: talkgroupNames,
      mdcUnits: mdcUnits,
      units: units,
      registryStates: registryStates,
      revision: revision + 1,
    );
  }
}

CatalogueUnit _mergeRegistryRow(
  CatalogueUnit existing,
  RegistryUnitRow row,
  int dataRevision,
) {
  final rowLast = row.last ?? row.lastTx;
  final lastHeard = _maxNullable(existing.lastHeard, rowLast);
  final lastTx = _maxNullable(existing.lastTx, row.lastTx);
  final transmissions = math.max(existing.transmissions, row.tx);
  final firstHeard = existing.firstHeard != null && row.first != null
      ? math.min(existing.firstHeard!, row.first!)
      : (existing.firstHeard ?? row.first);
  final txSecs = math.max(existing.txSecs, row.txSecs);
  final talkgroups = _mergeTalkgroupCounts(existing.talkgroups, row.talkgroups);
  return CatalogueUnit(
    key: existing.key,
    registry: row,
    firstHeard: firstHeard,
    lastHeard: lastHeard,
    lastTx: lastTx,
    transmissions: transmissions,
    txSecs: txSecs,
    dataRevision: dataRevision,
    lastTalkgroupId: existing.lastTalkgroupId,
    lastTalkgroupName: existing.lastTalkgroupName,
    lastTalkgroupAt: existing.lastTalkgroupAt,
    talkgroups: talkgroups,
    recent: existing.recent,
    affiliations: existing.affiliations,
  );
}

CatalogueUnit _mergeRegistryDetail(
  CatalogueUnit existing,
  RegistryUnitResult detail,
  int dataRevision,
) {
  var updated = existing;
  var changed = false;

  final talkgroups = _mergeTalkgroupCounts(
    existing.talkgroups,
    detail.talkgroups,
    nameHints: <String>[
      for (final item in detail.recent) '${item.talkgroup}:${item.name}',
      for (final item in detail.affiliations) '${item.talkgroup}:${item.name}',
    ],
  );
  if (!_talkgroupCountsEqual(existing.talkgroups, talkgroups)) {
    updated = updated.copyWith(talkgroups: talkgroups);
    changed = true;
  }

  final recent = _mergeRecent(existing.recent, detail.recent);
  if (!_recentEqual(existing.recent, recent)) {
    updated = updated.copyWith(recent: recent);
    changed = true;
  }

  final affiliations = _mergeAffiliations(
    existing.affiliations,
    detail.affiliations,
  );
  if (!_affiliationsEqual(existing.affiliations, affiliations)) {
    updated = updated.copyWith(affiliations: affiliations);
    changed = true;
  }

  RegistryTalkgroupRecent? newest;
  for (final item in detail.recent) {
    if (item.at == null) {
      continue;
    }
    if (newest == null ||
        item.at! > newest.at! ||
        (item.at == newest.at && item.talkgroup < newest.talkgroup)) {
      newest = item;
    }
  }
  if (newest != null) {
    final next = _mergeLastTalkgroup(
      updated,
      talkgroupId: newest.talkgroup,
      name: newest.name,
      at: newest.at,
    );
    if (next != updated) {
      updated = next;
      changed = true;
    }
  }

  if (changed) {
    updated = updated.copyWith(dataRevision: dataRevision);
  }
  return updated;
}

CatalogueUnit _mergeLastTalkgroup(
  CatalogueUnit unit, {
  required int? talkgroupId,
  String? name,
  int? at,
}) {
  if (talkgroupId == null) {
    return unit;
  }
  final cleanName = name?.trim() ?? '';
  final currentAt = unit.lastTalkgroupAt;

  if (at == null) {
    if (currentAt != null) {
      return unit;
    }
    if (unit.lastTalkgroupId == null) {
      return unit.copyWith(
        lastTalkgroupId: talkgroupId,
        lastTalkgroupName: cleanName.isEmpty ? null : cleanName,
        clearLastTalkgroupName: cleanName.isEmpty,
      );
    }
    if (unit.lastTalkgroupId == talkgroupId &&
        cleanName.isNotEmpty &&
        cleanName != unit.lastTalkgroupName) {
      return unit.copyWith(lastTalkgroupName: cleanName);
    }
    return unit;
  }

  if (currentAt != null && at < currentAt) {
    return unit;
  }
  if (currentAt != null && at == currentAt) {
    if (unit.lastTalkgroupId == talkgroupId &&
        cleanName.isNotEmpty &&
        cleanName != unit.lastTalkgroupName) {
      return unit.copyWith(lastTalkgroupName: cleanName);
    }
    return unit;
  }

  final nextName = cleanName.isNotEmpty
      ? cleanName
      : (unit.lastTalkgroupId == talkgroupId ? unit.lastTalkgroupName : null);
  return unit.copyWith(
    lastTalkgroupId: talkgroupId,
    lastTalkgroupName: nextName,
    clearLastTalkgroupName: nextName == null,
    lastTalkgroupAt: at,
  );
}

List<RegistryTalkgroupCount> _mergeTalkgroupCounts(
  Iterable<RegistryTalkgroupCount> current,
  Iterable<RegistryTalkgroupCount> incoming, {
  Iterable<String> nameHints = const <String>[],
}) {
  final merged = <int, RegistryTalkgroupCount>{};
  void addAll(Iterable<RegistryTalkgroupCount> items) {
    for (final item in items) {
      final previous = merged[item.talkgroup];
      if (previous == null) {
        merged[item.talkgroup] = item;
      } else {
        final name = item.name.isNotEmpty ? item.name : previous.name;
        final count = math.max(previous.count, item.count);
        if (name != previous.name || count != previous.count) {
          merged[item.talkgroup] = RegistryTalkgroupCount(
            talkgroup: item.talkgroup,
            count: count,
            name: name,
          );
        }
      }
    }
  }

  addAll(current);
  addAll(incoming);
  for (final hint in nameHints) {
    final separator = hint.indexOf(':');
    if (separator <= 0) {
      continue;
    }
    final talkgroup = int.tryParse(hint.substring(0, separator));
    final name = hint.substring(separator + 1).trim();
    if (talkgroup == null || name.isEmpty) {
      continue;
    }
    final previous = merged[talkgroup];
    if (previous != null && previous.name.isEmpty) {
      merged[talkgroup] = RegistryTalkgroupCount(
        talkgroup: talkgroup,
        count: previous.count,
        name: name,
      );
    }
  }
  return List<RegistryTalkgroupCount>.unmodifiable(merged.values);
}

bool _talkgroupCountsEqual(
  List<RegistryTalkgroupCount> a,
  List<RegistryTalkgroupCount> b,
) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index += 1) {
    if (a[index].talkgroup != b[index].talkgroup ||
        a[index].count != b[index].count ||
        a[index].name != b[index].name) {
      return false;
    }
  }
  return true;
}

List<RegistryTalkgroupRecent> _mergeRecent(
  List<RegistryTalkgroupRecent> current,
  List<RegistryTalkgroupRecent> incoming,
) {
  final merged = <String, RegistryTalkgroupRecent>{};
  void addAll(Iterable<RegistryTalkgroupRecent> items) {
    for (final item in items) {
      final key = '${item.at ?? ''}:${item.talkgroup}';
      final previous = merged[key];
      if (previous == null) {
        merged[key] = item;
      } else if (previous.name.isEmpty && item.name.isNotEmpty) {
        merged[key] = item;
      }
    }
  }

  addAll(current);
  addAll(incoming);
  final list = merged.values.toList(growable: false)
    ..sort((a, b) {
      final aAt = a.at;
      final bAt = b.at;
      if (aAt == null && bAt == null) {
        return a.talkgroup.compareTo(b.talkgroup);
      }
      if (aAt == null) {
        return 1;
      }
      if (bAt == null) {
        return -1;
      }
      final byTime = bAt.compareTo(aAt);
      return byTime != 0 ? byTime : a.talkgroup.compareTo(b.talkgroup);
    });
  return List<RegistryTalkgroupRecent>.unmodifiable(list);
}

bool _recentEqual(
  List<RegistryTalkgroupRecent> a,
  List<RegistryTalkgroupRecent> b,
) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index += 1) {
    if (a[index].talkgroup != b[index].talkgroup ||
        a[index].name != b[index].name ||
        a[index].at != b[index].at ||
        a[index].secs != b[index].secs) {
      return false;
    }
  }
  return true;
}

List<RegistryTalkgroupAffiliation> _mergeAffiliations(
  List<RegistryTalkgroupAffiliation> current,
  List<RegistryTalkgroupAffiliation> incoming,
) {
  final merged = <String, RegistryTalkgroupAffiliation>{};
  void addAll(Iterable<RegistryTalkgroupAffiliation> items) {
    for (final item in items) {
      final key = '${item.at ?? ''}:${item.talkgroup}';
      final previous = merged[key];
      if (previous == null) {
        merged[key] = item;
      } else if (previous.name.isEmpty && item.name.isNotEmpty) {
        merged[key] = item;
      }
    }
  }

  addAll(current);
  addAll(incoming);
  final list = merged.values.toList(growable: false)
    ..sort((a, b) {
      final aAt = a.at;
      final bAt = b.at;
      if (aAt == null && bAt == null) {
        return a.talkgroup.compareTo(b.talkgroup);
      }
      if (aAt == null) {
        return 1;
      }
      if (bAt == null) {
        return -1;
      }
      final byTime = bAt.compareTo(aAt);
      return byTime != 0 ? byTime : a.talkgroup.compareTo(b.talkgroup);
    });
  return List<RegistryTalkgroupAffiliation>.unmodifiable(list);
}

bool _affiliationsEqual(
  List<RegistryTalkgroupAffiliation> a,
  List<RegistryTalkgroupAffiliation> b,
) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index += 1) {
    if (a[index].talkgroup != b[index].talkgroup ||
        a[index].name != b[index].name ||
        a[index].at != b[index].at) {
      return false;
    }
  }
  return true;
}

bool _stringMapEquals(Map<int, String> a, Map<int, String> b) {
  if (a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

int? _maxNullable(int? a, int? b) {
  if (a == null) {
    return b;
  }
  if (b == null) {
    return a;
  }
  return math.max(a, b);
}

bool _rowsEqual(List<UnitNameRow> a, List<UnitNameRow> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index += 1) {
    if (a[index] != b[index]) {
      return false;
    }
  }
  return true;
}

/// Parses a `units` greeting CSV: `unit,alias,source,time,wacn,sys,tg`.
/// The newest (greatest `time`) line per unit wins.
Map<int, String> parseUnitAliasesCsv(String csv) {
  final lines = const LineSplitter()
      .convert(csv)
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);
  if (lines.isEmpty) {
    return const <int, String>{};
  }

  var unitIndex = 0;
  var aliasIndex = 1;
  var timeIndex = -1;
  var startIndex = 0;
  final header = _parseCsvLine(lines.first);
  final lowered = header.map((value) => value.trim().toLowerCase()).toList();
  if (lowered.contains('unit') && lowered.contains('alias')) {
    unitIndex = lowered.indexOf('unit');
    aliasIndex = lowered.indexOf('alias');
    timeIndex = lowered.indexOf('time');
    startIndex = 1;
  }

  final selected = <int, _AliasCandidate>{};
  for (var lineIndex = startIndex; lineIndex < lines.length; lineIndex += 1) {
    final fields = _parseCsvLine(lines[lineIndex]);
    if (fields.length <= unitIndex || fields.length <= aliasIndex) {
      continue;
    }
    final unit = int.tryParse(fields[unitIndex].trim());
    if (unit == null) {
      continue;
    }
    final alias = fields[aliasIndex].trim();
    final time = timeIndex >= 0 && fields.length > timeIndex
        ? int.tryParse(fields[timeIndex].trim())
        : null;
    final previous = selected[unit];
    if (previous != null &&
        previous.time != null &&
        time != null &&
        time < previous.time!) {
      continue;
    }
    selected[unit] = _AliasCandidate(alias, time);
  }
  return <int, String>{
    for (final entry in selected.entries) entry.key: entry.value.alias,
  };
}

class _AliasCandidate {
  const _AliasCandidate(this.alias, this.time);

  final String alias;
  final int? time;
}

List<String> _parseCsvLine(String line) {
  final fields = <String>[];
  final current = StringBuffer();
  var inQuotes = false;
  var index = 0;
  while (index < line.length) {
    final char = line[index];
    if (inQuotes) {
      if (char == '"') {
        if (index + 1 < line.length && line[index + 1] == '"') {
          current.write('"');
          index += 2;
          continue;
        }
        inQuotes = false;
      } else {
        current.write(char);
      }
      index += 1;
      continue;
    }
    if (char == '"') {
      inQuotes = true;
      index += 1;
      continue;
    }
    if (char == ',') {
      fields.add(current.toString());
      current.clear();
      index += 1;
      continue;
    }
    current.write(char);
    index += 1;
  }
  fields.add(current.toString());
  return fields;
}

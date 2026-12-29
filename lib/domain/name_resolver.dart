import 'values.dart';

const int _maxUint32 = 0xFFFFFFFF;

/// One raw row from a `unitNames` message, in recorder order.
class UnitNameRow {
  const UnitNameRow({required this.unit, required this.name, this.origin});

  factory UnitNameRow.fromJson(Map<String, dynamic> json) {
    final rawUnit = json['unit'];
    final rawName = json['name'];
    final origin = json['origin'];
    return UnitNameRow(
      unit: rawUnit is String ? rawUnit : (rawUnit?.toString() ?? ''),
      name: rawName is String ? rawName : (rawName?.toString() ?? ''),
      origin: origin is Map
          ? Map<String, dynamic>.unmodifiable(mapValue(origin))
          : null,
    );
  }

  final String unit;
  final String name;
  final Map<String, dynamic>? origin;

  String get trimmedUnit => unit.trim();
  String get trimmedName => name.trim();

  UnitNameRow copyWith({
    String? unit,
    String? name,
    Map<String, dynamic>? origin,
  }) {
    return UnitNameRow(
      unit: unit ?? this.unit,
      name: name ?? this.name,
      origin: origin ?? this.origin,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is UnitNameRow &&
        other.unit == unit &&
        other.name == name &&
        _originEquals(other.origin, origin);
  }

  @override
  int get hashCode => Object.hash(unit, name, origin?['kind'], origin?['at']);
}

bool _originEquals(Map<String, dynamic>? a, Map<String, dynamic>? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a == null || b == null || a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

/// Result of resolving a unit's display name and where it came from.
enum NameSource { explicit, pattern, ota, none }

class ResolvedName {
  const ResolvedName({
    required this.hasExplicit,
    required this.explicitName,
    required this.patternName,
    required this.otaAlias,
  });

  final bool hasExplicit;

  /// Trimmed own-row name; non-null exactly when [hasExplicit] is true.
  final String? explicitName;

  /// First matching inherited range/pattern/regex result, if one matched.
  final String? patternName;

  /// Nonempty trimmed over-the-air alias, if known.
  final String? otaAlias;

  String? get inheritedName => patternName ?? otaAlias;

  String get currentName {
    if (hasExplicit) {
      return explicitName!;
    }
    return inheritedName ?? '';
  }

  NameSource get source {
    if (hasExplicit) {
      return NameSource.explicit;
    }
    if (patternName != null) {
      return NameSource.pattern;
    }
    if (otaAlias != null) {
      return NameSource.ota;
    }
    return NameSource.none;
  }

  bool get hasName => currentName.isNotEmpty;
}

/// Resolves own rows, ranges, digit patterns, regular expressions and aliases.
///
/// Matching follows the recorder's rules directly rather than relying on
/// `client.unitName()` or its `unitNames.mode`.
class UnitNameResolver {
  UnitNameResolver(Iterable<UnitNameRow> rows) {
    for (final row in rows) {
      final trimmedUnit = row.unit.trim();
      final ownUnit = _parseUint32(trimmedUnit);
      if (ownUnit != null) {
        _ownNames.putIfAbsent(ownUnit, () => row.name.trim());
        continue;
      }
      final compiled = _compilePattern(row);
      if (compiled != null) {
        _patterns.add(compiled);
      }
    }
  }

  static final UnitNameResolver empty = UnitNameResolver(const <UnitNameRow>[]);

  final Map<int, String> _ownNames = <int, String>{};
  final List<_CompiledPattern> _patterns = <_CompiledPattern>[];

  Iterable<int> get ownUnits => _ownNames.keys;

  bool hasOwnRow(int unit) => _ownNames.containsKey(unit);

  String? explicitName(int unit) => _ownNames[unit];

  ResolvedName resolve(int unit, {String? otaAlias}) {
    return _resolve(unit, otaAlias, includeOwn: true);
  }

  /// Resolves what the unit would show without its own row, for the editor's
  /// inherited-name preview.
  ResolvedName previewInherited(int unit, {String? otaAlias}) {
    return _resolve(unit, otaAlias, includeOwn: false);
  }

  ResolvedName _resolve(
    int unit,
    String? otaAlias, {
    required bool includeOwn,
  }) {
    final alias = _normalizeAlias(otaAlias);
    final patternName = _matchInherited(unit);
    final hasExplicit = includeOwn && _ownNames.containsKey(unit);
    return ResolvedName(
      hasExplicit: hasExplicit,
      explicitName: hasExplicit ? _ownNames[unit] : null,
      patternName: patternName,
      otaAlias: alias,
    );
  }

  String? _matchInherited(int unit) {
    final unitText = unit.toString();
    for (final pattern in _patterns) {
      final result = pattern.match(unitText);
      if (result != null) {
        return result;
      }
    }
    return null;
  }

  _CompiledPattern? _compilePattern(UnitNameRow row) {
    final rawUnit = row.unit.trim();
    final rawName = row.name.trim();

    final range = _compileRange(rawUnit);
    if (range != null) {
      return _CompiledPattern.range(range.$1, range.$2, rawName);
    }

    if (_isDigitPattern(rawUnit)) {
      final regex = _digitPatternRegExp(rawUnit);
      if (regex != null) {
        return _CompiledPattern.regex(regex, rawName);
      }
    }

    if (rawUnit.length >= 2 &&
        rawUnit.startsWith('/') &&
        rawUnit.endsWith('/')) {
      final source = rawUnit.substring(1, rawUnit.length - 1);
      final regex = _compileRustRegex(source);
      if (regex != null) {
        return _CompiledPattern.regex(regex, rawName);
      }
    }

    return null;
  }
}

String? _normalizeAlias(String? alias) {
  final trimmed = alias?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Parses a trimmed decimal `u32` own-row unit, or returns null when the row
/// is not an own row.
int? parseOwnUnitId(String raw) => _parseUint32(raw);

int? _parseUint32(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  for (final codeUnit in trimmed.codeUnits) {
    if (codeUnit < 0x30 || codeUnit > 0x39) {
      return null;
    }
  }
  final value = int.tryParse(trimmed);
  if (value == null || value < 0 || value > _maxUint32) {
    return null;
  }
  return value;
}

(int, int)? _compileRange(String unit) {
  final match = RegExp(r'^([0-9]+)\s*-\s*([0-9]+)$').firstMatch(unit);
  if (match == null) {
    return null;
  }
  final first = _parseUint32(match.group(1)!);
  final second = _parseUint32(match.group(2)!);
  if (first == null || second == null) {
    return null;
  }
  return first <= second ? (first, second) : (second, first);
}

bool _isDigitPattern(String unit) {
  if (unit.isEmpty) {
    return false;
  }
  for (final codeUnit in unit.codeUnits) {
    final isDigit = codeUnit >= 0x30 && codeUnit <= 0x39;
    if (!isDigit && codeUnit != 0x2A && codeUnit != 0x3F) {
      return false;
    }
  }
  return true;
}

RegExp? _digitPatternRegExp(String pattern) {
  final source = StringBuffer('^');
  var index = 0;
  while (index < pattern.length) {
    final char = pattern[index];
    if (char == '*') {
      source.write(r'(\d*)');
      index += 1;
    } else if (char == '?') {
      var end = index;
      while (end < pattern.length && pattern[end] == '?') {
        end += 1;
      }
      source.write(r'(\d{');
      source.write(end - index);
      source.write('})');
      index = end;
    } else {
      source.write(char);
      index += 1;
    }
  }
  source.write(r'$');
  try {
    return RegExp(source.toString());
  } on FormatException {
    return null;
  }
}

RegExp? _compileRustRegex(String source) {
  if (!_isValidRustRegex(source)) {
    return null;
  }
  final translated = _translateNamedGroups(source);
  try {
    return RegExp(translated);
  } on FormatException {
    return null;
  }
}

bool _isValidRustRegex(String source) {
  var depth = 0;
  var inClass = false;
  var index = 0;

  while (index < source.length) {
    final char = source[index];
    if (char == r'\') {
      if (index + 1 >= source.length) {
        return false;
      }
      final next = source[index + 1];
      if (_isDigit(next) && next != '0') {
        return false; // Backreference.
      }
      if (next == 'k') {
        return false; // Backreference by name.
      }
      if (_isAsciiLetter(next) && !_allowedEscapes.contains(next)) {
        return false; // Unsupported or invalid escape.
      }
      index += 2;
      continue;
    }

    if (inClass) {
      if (char == ']') {
        inClass = false;
      }
      index += 1;
      continue;
    }

    if (char == '[') {
      inClass = true;
      index += 1;
      continue;
    }
    if (char == '(') {
      depth += 1;
      if (index + 1 < source.length && source[index + 1] == '?') {
        if (index + 2 >= source.length) {
          return false;
        }
        final kind = source[index + 2];
        if (kind == '=' || kind == '!' || kind == '>' || kind == '(') {
          return false; // Lookahead, atomic group or conditional.
        }
        if (kind == '<') {
          if (index + 3 < source.length &&
              (source[index + 3] == '=' || source[index + 3] == '!')) {
            return false; // Lookbehind.
          }
          final close = source.indexOf('>', index + 3);
          if (close == -1 ||
              !_isValidGroupName(source.substring(index + 3, close))) {
            return false;
          }
        } else if (kind == 'P') {
          if (index + 3 >= source.length || source[index + 3] != '<') {
            return false;
          }
          final close = source.indexOf('>', index + 4);
          if (close == -1 ||
              !_isValidGroupName(source.substring(index + 4, close))) {
            return false;
          }
        } else if (kind == ':') {
          // Non-capturing group.
        } else {
          // Inline flags such as `(?i)` or `(?i:...)`.
          var flagIndex = index + 2;
          var sawFlag = false;
          while (flagIndex < source.length) {
            final flag = source[flagIndex];
            if (flag == ')' || flag == ':') {
              break;
            }
            if (flag == '-') {
              flagIndex += 1;
              continue;
            }
            if (!_inlineFlags.contains(flag)) {
              return false;
            }
            sawFlag = true;
            flagIndex += 1;
          }
          if (!sawFlag ||
              flagIndex >= source.length ||
              (source[flagIndex] != ')' && source[flagIndex] != ':')) {
            return false;
          }
        }
      }
      index += 1;
      continue;
    }
    if (char == ')') {
      depth -= 1;
      if (depth < 0) {
        return false;
      }
      index += 1;
      continue;
    }
    index += 1;
  }

  return !inClass && depth == 0;
}

const Set<String> _allowedEscapes = <String>{
  'd',
  'D',
  'w',
  'W',
  's',
  'S',
  'b',
  'B',
  'A',
  'z',
  'n',
  'r',
  't',
  'f',
  'v',
  'x',
  'u',
  'U',
};

const Set<String> _inlineFlags = <String>{'i', 'm', 's', 'U', 'x', 'u', 'R'};

bool _isValidGroupName(String name) {
  if (name.isEmpty) {
    return false;
  }
  final first = name.codeUnitAt(0);
  final firstIsLetter =
      (first >= 0x41 && first <= 0x5A) ||
      (first >= 0x61 && first <= 0x7A) ||
      first == 0x5F;
  if (!firstIsLetter) {
    return false;
  }
  for (final codeUnit in name.codeUnits) {
    final valid =
        (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
        (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
        (codeUnit >= 0x30 && codeUnit <= 0x39) ||
        codeUnit == 0x5F;
    if (!valid) {
      return false;
    }
  }
  return true;
}

String _translateNamedGroups(String source) {
  final out = StringBuffer();
  var inClass = false;
  var index = 0;
  while (index < source.length) {
    final char = source[index];
    if (char == r'\') {
      out.write(char);
      if (index + 1 < source.length) {
        out.write(source[index + 1]);
        index += 2;
      } else {
        index += 1;
      }
      continue;
    }
    if (inClass) {
      out.write(char);
      if (char == ']') {
        inClass = false;
      }
      index += 1;
      continue;
    }
    if (char == '[') {
      inClass = true;
      out.write(char);
      index += 1;
      continue;
    }
    if (char == '(' &&
        index + 3 < source.length &&
        source[index + 1] == '?' &&
        source[index + 2] == 'P' &&
        source[index + 3] == '<') {
      out.write('(?<');
      index += 4;
      continue;
    }
    out.write(char);
    index += 1;
  }
  return out.toString();
}

bool _isDigit(String char) {
  final code = char.codeUnitAt(0);
  return code >= 0x30 && code <= 0x39;
}

bool _isAsciiLetter(String char) {
  final code = char.codeUnitAt(0);
  return (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);
}

class _CompiledPattern {
  _CompiledPattern._({
    this.rangeStart,
    this.rangeEnd,
    this.regex,
    required this.name,
  });

  factory _CompiledPattern.range(int start, int end, String name) {
    return _CompiledPattern._(rangeStart: start, rangeEnd: end, name: name);
  }

  factory _CompiledPattern.regex(RegExp regex, String name) {
    return _CompiledPattern._(regex: regex, name: name);
  }

  final int? rangeStart;
  final int? rangeEnd;
  final RegExp? regex;
  final String name;

  String? match(String unitText) {
    if (regex != null) {
      final match = regex!.firstMatch(unitText);
      if (match == null) {
        return null;
      }
      return _substitute(name, match);
    }
    final value = int.tryParse(unitText);
    if (value == null || value < rangeStart! || value > rangeEnd!) {
      return null;
    }
    return name;
  }
}

String _substitute(String template, Match match) {
  final out = StringBuffer();
  var index = 0;
  while (index < template.length) {
    final char = template[index];
    if (char == r'$' || char == r'\') {
      if (index + 1 < template.length && template[index + 1] == '{') {
        final close = template.indexOf('}', index + 2);
        if (close != -1) {
          final digits = template.substring(index + 2, close);
          if (_allDigits(digits)) {
            out.write(_group(match, int.parse(digits)));
            index = close + 1;
            continue;
          }
        }
      } else if (index + 1 < template.length && _isDigit(template[index + 1])) {
        var end = index + 1;
        while (end < template.length && _isDigit(template[end])) {
          end += 1;
        }
        out.write(_group(match, int.parse(template.substring(index + 1, end))));
        index = end;
        continue;
      }
      out.write(char);
      index += 1;
      continue;
    }
    out.write(char);
    index += 1;
  }
  return out.toString();
}

bool _allDigits(String value) {
  if (value.isEmpty) {
    return false;
  }
  for (final char in value.split('')) {
    if (!_isDigit(char)) {
      return false;
    }
  }
  return true;
}

String _group(Match match, int group) {
  if (group == 0) {
    return match.group(0) ?? '';
  }
  if (group < 0 || group > match.groupCount) {
    return '';
  }
  return match.group(group) ?? '';
}

/// Applies one `setUnitName` / `unitNameEdited` edit to raw rows.
///
/// An empty [name] removes the first matching own row. A nonblank name updates
/// the first own row in place, or inserts before the first pattern row. An
/// unchanged name leaves the row and its origin untouched.
List<UnitNameRow> applyUnitNameEdit(
  List<UnitNameRow> rows, {
  required int unit,
  required String name,
  Map<String, dynamic>? origin,
}) {
  final trimmedName = name.trim();
  final ownIndex = rows.indexWhere(
    (row) => _parseUint32(row.unit.trim()) == unit,
  );

  if (trimmedName.isEmpty) {
    if (ownIndex == -1) {
      return List<UnitNameRow>.of(rows);
    }
    final next = List<UnitNameRow>.of(rows);
    next.removeAt(ownIndex);
    return next;
  }

  final editedOrigin = origin ?? const <String, dynamic>{'kind': 'edited'};

  if (ownIndex != -1) {
    final existing = rows[ownIndex];
    if (existing.name.trim() == trimmedName) {
      return List<UnitNameRow>.of(rows);
    }
    final next = List<UnitNameRow>.of(rows);
    next[ownIndex] = UnitNameRow(
      unit: existing.unit,
      name: trimmedName,
      origin: Map<String, dynamic>.unmodifiable(editedOrigin),
    );
    return next;
  }

  final newRow = UnitNameRow(
    unit: unit.toString(),
    name: trimmedName,
    origin: Map<String, dynamic>.unmodifiable(editedOrigin),
  );
  final insertIndex = rows.indexWhere(
    (row) => _parseUint32(row.unit.trim()) == null,
  );
  final next = List<UnitNameRow>.of(rows);
  if (insertIndex == -1) {
    next.add(newRow);
  } else {
    next.insert(insertIndex, newRow);
  }
  return next;
}

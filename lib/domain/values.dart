/// Small, total conversions for JSON-shaped values kept at the domain edge.
library;

Map<String, dynamic> mapValue(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return const <String, dynamic>{};
}

List<Object?> listValue(Object? value) {
  if (value is List) {
    return value;
  }
  return const <Object?>[];
}

String? stringValue(Object? value) {
  return value is String ? value : null;
}

int? intValue(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.isFinite ? value.toInt() : null;
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

double? doubleValue(Object? value) {
  if (value is double) {
    return value.isFinite ? value : null;
  }
  if (value is num) {
    return value.isFinite ? value.toDouble() : null;
  }
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    return parsed != null && parsed.isFinite ? parsed : null;
  }
  return null;
}

bool? boolValue(Object? value) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    if (value == 'true' || value == '1') {
      return true;
    }
    if (value == 'false' || value == '0') {
      return false;
    }
  }
  return null;
}

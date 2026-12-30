import 'calls.dart';

/// Formats call elapsed/playback seconds as `m:ss` or `h:mm:ss`.
String formatCallTime(double seconds) {
  if (!seconds.isFinite || seconds <= 0) {
    return '0:00';
  }
  final total = seconds.floor();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = total % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${two(minutes)}:${two(secs)}';
  }
  return '$minutes:${two(secs)}';
}

/// Usable call duration in seconds from the call-length fields.
///
/// `call_length_ms` wins when positive, then `call_length` seconds; stop-time
/// differences are intentionally not used for call-length labels.
double? callLengthSecondsForRecord(CallRecord record) {
  final lengthMs = record.callLengthMs;
  if (lengthMs != null && lengthMs > 0) {
    return lengthMs / 1000;
  }
  final lengthSeconds = record.callLengthSeconds;
  if (lengthSeconds != null && lengthSeconds.isFinite && lengthSeconds > 0) {
    return lengthSeconds;
  }
  return null;
}

/// Formats a call's `Length` label, or `Length —` when no duration exists.
String formatCallLengthLabel(CallRecord record) {
  final seconds = callLengthSecondsForRecord(record);
  if (seconds == null) {
    return 'Length —';
  }
  return 'Length ${formatCallTime(seconds)}';
}

import 'dart:convert';

import '../models.dart';

/// Local transfer state is scoped to a server and signed-in account.
class BackupEntry {
  const BackupEntry({
    required this.routeId,
    required this.status,
    this.savedFingerprint,
    this.updatedAt,
    this.error,
    this.attempts = 0,
    this.nextAttemptAt,
  });
  final String routeId;
  final String status;
  final String? savedFingerprint;
  final DateTime? updatedAt;
  final String? error;
  final int attempts;
  final DateTime? nextAttemptAt;

  factory BackupEntry.fromJson(Map<String, dynamic> json) => BackupEntry(
    routeId: json['routeId'] as String,
    status: json['status'] == 'uploading' ? 'queued' : json['status'] as String,
    savedFingerprint: json['savedFingerprint'] as String?,
    updatedAt: DateTime.tryParse('${json['updatedAt']}'),
    error: json['error'] as String?,
    attempts: (json['attempts'] as num?)?.toInt() ?? 0,
    nextAttemptAt: DateTime.tryParse('${json['nextAttemptAt']}'),
  );

  Map<String, dynamic> toJson() => {
    'routeId': routeId,
    'status': status,
    'savedFingerprint': savedFingerprint,
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'error': error,
    'attempts': attempts,
    'nextAttemptAt': nextAttemptAt?.toUtc().toIso8601String(),
  };
}

/// A stable change marker, not a security digest. No photos or coordinates are
/// copied into the transfer-state file.
String backupFingerprint(HikeRecord route, List<CheckIn> stops) {
  return _fingerprint(
    jsonEncode({
      'route': route.toJson(),
      'checkIns': stops.map((s) => s.toJson()).toList(),
    }),
  );
}

String momentsFingerprint(List<CheckIn> stops) =>
    _fingerprint(jsonEncode(stops.map((s) => s.toJson()).toList()));

/// Viewing/editing story order does not change the identity of its check-ins.
String publicationFingerprint(HikeRecord route, List<CheckIn> stops) =>
    backupFingerprint(route, [...stops]..sort((a, b) => a.id.compareTo(b.id)));

String _fingerprint(String value) {
  var a = 2166136261, b = 5381;
  for (final code in value.codeUnits) {
    a = ((a ^ code) * 16777619) & 0xffffffff;
    b = ((b * 33) ^ code) & 0xffffffff;
  }
  return '${value.length}:${a.toRadixString(16)}:${b.toRadixString(16)}';
}

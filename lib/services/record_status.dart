/// Owner-only status of a full backup and its independent discovery snapshot.
class RecordStatus {
  const RecordStatus({
    required this.localId,
    required this.recordId,
    required this.visibility,
    required this.published,
    this.discoveryId,
    this.sourceMarker,
    this.revision = 1,
    this.changed = false,
    this.selection,
    this.sourceKnown = true,
  });

  final String localId;
  final String recordId;
  final String visibility;
  final bool published;
  final String? discoveryId;
  final String? sourceMarker;
  final int revision;
  final bool changed;
  final Map<String, dynamic>? selection;
  final bool sourceKnown;

  factory RecordStatus.fromJson(Map<String, dynamic> json) => RecordStatus(
    localId: json['localId'] as String,
    recordId: json['recordId'] as String,
    visibility: json['visibility'] == 'circle' ? 'circle' : 'private',
    published: json['published'] == true,
    discoveryId: json['discoveryId'] as String?,
    sourceMarker: json['sourceMarker'] as String?,
    revision: (json['revision'] as num?)?.toInt() ?? 1,
    changed: json['changed'] == true,
    selection: json['selection'] is Map
        ? Map<String, dynamic>.from(json['selection'] as Map)
        : null,
    sourceKnown: json['sourceKnown'] != false,
  );
}

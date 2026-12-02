import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models.dart';

class RouteExport {
  static String _xml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String gpx(HikeRecord route) {
    final result = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="迹忆" xmlns="http://www.topografix.com/GPX/1/1"><trk><name>${_xml(route.title)}</name>',
    );
    if (route.description.isNotEmpty) {
      result.write('<desc>${_xml(route.description)}</desc>');
    }
    for (final segment in acceptedTrackSegments(route.points)) {
      if (segment.isEmpty) continue;
      result.write('<trkseg>');
      for (final p in segment) {
        result.write('<trkpt lat="${p.latitude}" lon="${p.longitude}">');
        if (p.altitude != null && p.altitude!.isFinite) {
          result.write('<ele>${p.altitude}</ele>');
        }
        if (p.provider != 'shared-geometry' && p.timestamp.year > 1970) {
          result.write('<time>${p.timestamp.toUtc().toIso8601String()}</time>');
        }
        result.write('</trkpt>');
      }
      result.write('</trkseg>');
    }
    result.write('</trk></gpx>');
    return result.toString();
  }

  static Future<String> exportGpx(HikeRecord route) async {
    final directory = Directory('${(await getTemporaryDirectory()).path}/gpx');
    await directory.create(recursive: true);
    final file = File(
      '${directory.path}/jiyi-${DateTime.now().microsecondsSinceEpoch}.gpx',
    );
    await file.writeAsString(gpx(route), flush: true);
    return file.path;
  }
}

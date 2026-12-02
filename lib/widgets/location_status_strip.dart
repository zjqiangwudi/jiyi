import 'package:flutter/material.dart';
import '../models.dart';

class LocationReadout {
  const LocationReadout(this.label, this.coordinates, {this.good = false});
  final String label, coordinates;
  final bool good;
  factory LocationReadout.fromStatus(Map<String, dynamic> status) {
    if (status['permission'] == 'none') {
      return const LocationReadout('定位未授权 · 点定位按钮开启', '经度 —    纬度 —');
    }
    GeoSample? sample;
    try {
      if (status['sample'] is Map) {
        sample = GeoSample.fromJson(
          Map<String, dynamic>.from(status['sample'] as Map),
        );
      }
    } catch (_) {
      /* Invalid status must not show invented coordinates. */
    }
    final valid = sample?.valid == true;
    final age = (status['ageSeconds'] as num?)?.toDouble();
    final fresh = valid && age != null && age >= 0 && age <= 30;
    final coordinates = valid
        ? '经度 ${sample!.longitude.toStringAsFixed(6)}    纬度 ${sample.latitude.toStringAsFixed(6)} · WGS84'
        : '经度 —    纬度 —';
    if (status['gpsEnabled'] == false) {
      if (fresh && sample!.provider != 'gps') {
        return LocationReadout(
          'GPS 已关闭 · 网络定位${sample.accuracy == null ? '' : ' · ±${sample.accuracy!.round()} m'}',
          coordinates,
        );
      }
      return LocationReadout('GPS 已关闭${valid ? ' · 上次定位' : ''}', coordinates);
    }
    if (!valid) {
      return LocationReadout(
        status.isEmpty ? '等待定位状态' : 'GPS 搜星中 · 到开阔处等待定位',
        coordinates,
      );
    }
    if (!fresh) return LocationReadout('信号已过旧 · 显示上次定位', coordinates);
    final accuracy = sample!.accuracy;
    final precision = accuracy == null ? '' : ' · ±${accuracy.round()} m';
    if (sample.provider != 'gps') {
      return LocationReadout('网络定位$precision · 等待 GPS', coordinates);
    }
    final signal = accuracy == null
        ? 'GPS 已定位'
        : accuracy <= 10
        ? 'GPS 良好'
        : accuracy <= 30
        ? 'GPS 一般'
        : 'GPS 精度较低';
    final used = status['satellitesUsed'],
        visible = status['satellitesVisible'];
    final satellites = used is num && visible is num
        ? ' · 卫星 ${used.toInt()}/${visible.toInt()}'
        : '';
    return LocationReadout(
      '$signal$precision$satellites',
      coordinates,
      good: accuracy != null && accuracy <= 30,
    );
  }
}

class LocationStatusStrip extends StatelessWidget {
  const LocationStatusStrip({super.key, required this.status});
  final Map<String, dynamic> status;
  @override
  Widget build(BuildContext context) {
    final reading = LocationReadout.fromStatus(status);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 5, 16, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                reading.good ? Icons.gps_fixed : Icons.gps_not_fixed,
                size: 13,
                color: reading.good
                    ? const Color(0xFF406647)
                    : const Color(0xFF7B796E),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  reading.label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF58695C),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            reading.coordinates,
            style: const TextStyle(fontSize: 10, color: Color(0xFF69776D)),
          ),
        ],
      ),
    );
  }
}

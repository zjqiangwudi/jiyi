import 'formatting.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'computer_service.dart';
import 'discover_entry.dart';

class DesktopWidgetAction {
  const DesktopWidgetAction({
    required this.id,
    required this.destination,
    this.discoveryId,
    this.scope,
  });
  final String id, destination;
  final String? discoveryId, scope;
  static DesktopWidgetAction? parse(Map<String, dynamic>? data) {
    if (data == null ||
        data['id'] is! String ||
        (data['id'] as String).isEmpty ||
        ![
          'start',
          'moment',
          'discover',
          'route',
          'widget_start',
          'widget_moment',
          'widget_discovery',
        ].contains(data['destination'])) {
      return null;
    }
    final route = data['discoveryId'];
    if (data['destination'] == 'route' &&
        (route is! String ||
            !RegExp(r'^[A-Za-z0-9_-]{1,150}$').hasMatch(route))) {
      return null;
    }
    return DesktopWidgetAction(
      id: data['id'] as String,
      destination: data['destination'] as String,
      discoveryId: route is String ? route : null,
      scope: data['scope'] as String?,
    );
  }
}

/// Shares only already-published card summaries with the Android launcher.
class DesktopWidgetBridge {
  @visibleForTesting
  static bool? platformOverride;
  static bool get supported =>
      !kIsWeb && (platformOverride ?? Platform.isAndroid);
  static const _channel = MethodChannel('app.jiyi/platform');
  static String scope(ComputerService? connection) => connection == null
      ? ''
      : sha256
            .convert(utf8.encode('${connection.baseUrl}\n${connection.name}'))
            .toString();
  static Map<String, dynamic> payload(
    ComputerService? connection,
    List<DiscoverEntry> entries,
  ) {
    final seen = <String>{};
    return {
      'scope': scope(connection),
      'cards': connection == null
          ? <Map<String, dynamic>>[]
          : entries.where((e) => !e.route.isDemo && seen.add(e.id)).take(12).map((
              e,
            ) {
              final cover =
                  e.stops
                      .where(
                        (s) =>
                            s.id == e.route.coverCheckInId &&
                            s.allPhotoPaths.isNotEmpty,
                      )
                      .firstOrNull ??
                  e.stops.where((s) => s.allPhotoPaths.isNotEmpty).firstOrNull;
              return <String, dynamic>{
                'id': e.id,
                'title': String.fromCharCodes(e.route.title.runes.take(120)),
                'author': String.fromCharCodes(e.author.runes.take(60)),
                'summary':
                    '${(e.distanceMeters / 1000).toStringAsFixed(2)} km${e.route.elapsedSeconds > 0 ? ' · ${durationClock(e.route.elapsedSeconds)}' : ''} · ${e.stops.length} 个瞬间',
                if (cover != null) 'photoPath': cover.allPhotoPaths.first,
              };
            }).toList(),
    };
  }

  static Future<void> prepare(ComputerService? connection) async {
    if (!supported) return;
    try {
      await _channel
          .invokeMethod<void>('prepareWidgets', {'scope': scope(connection)})
          .timeout(const Duration(seconds: 4));
    } on Object {
      /* Widgets are optional on non-Android test hosts. */
    }
  }

  static Future<void> update(
    ComputerService? connection,
    List<DiscoverEntry> entries,
  ) async {
    if (!supported) return;
    try {
      await _channel
          .invokeMethod<void>(
            'updateWidgetSnapshot',
            payload(connection, entries),
          )
          .timeout(const Duration(seconds: 4));
    } on Object {
      /* A widget must never block recording or NAS access. */
    }
  }

  static Future<DesktopWidgetAction?> takeAction() async {
    if (!supported) return null;
    try {
      return DesktopWidgetAction.parse(
        await _channel
            .invokeMapMethod<String, dynamic>('takeWidgetAction')
            .timeout(const Duration(seconds: 2)),
      );
    } on Object {
      return null;
    }
  }

  static Future<bool> pin(String kind) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('pinHomeWidget', {
            'kind': kind,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<void> refresh() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('refreshHomeWidgets');
    } on Object {
      /* Optional launcher integration. */
    }
  }
}

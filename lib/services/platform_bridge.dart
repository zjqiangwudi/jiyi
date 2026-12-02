import 'package:flutter/services.dart';

/// Native location and system sharing for the Android demo.
class PlatformBridge {
  PlatformBridge._();

  static const _channel = MethodChannel('app.jiyi/platform');

  static Future<Map<String, dynamic>> amapStatus() async =>
      await _channel.invokeMapMethod<String, dynamic>('amapStatus') ??
      {'configured': false, 'accepted': false};

  static Future<void> setAmapConsent(bool accepted) =>
      _channel.invokeMethod<void>('setAmapConsent', {'accepted': accepted});

  static Future<void> saveAmapKey(String key) =>
      _channel.invokeMethod<void>('saveAmapKey', {'key': key.trim()});

  static Future<void> setLocationPreview(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setLocationPreview', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      /* Non-Android hosts have no live GPS receiver. */
    }
  }

  static Future<Map<String, dynamic>> locationStatus() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>(
            'locationStatus',
          ) ??
          {};
    } on MissingPluginException {
      return {};
    }
  }

  static Future<bool> ensureLocationPermission() async =>
      await _channel.invokeMethod<bool>('ensureLocationPermission') ?? false;

  static Future<Map<String, dynamic>?> currentPosition() async {
    final data = await _channel.invokeMapMethod<String, dynamic>(
      'currentPosition',
    );
    return data == null ? null : Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>?> snapshot() async {
    final data = await _channel.invokeMapMethod<String, dynamic>('snapshot');
    return data == null ? null : Map<String, dynamic>.from(data);
  }

  static Future<void> startRecording(String id) =>
      _channel.invokeMethod<void>('startRecording', {'id': id});
  static Future<void> pauseRecording() =>
      _channel.invokeMethod<void>('pauseRecording');
  static Future<void> resumeRecording() =>
      _channel.invokeMethod<void>('resumeRecording');
  static Future<void> stopRecording() =>
      _channel.invokeMethod<void>('stopRecording');
  static Future<void> clearLocalAccount() async {
    try {
      await _channel.invokeMethod<void>('clearLocalAccount');
    } on MissingPluginException {
      /* Non-Android test hosts have no native data. */
    }
  }

  static Future<void> shareFile(String path, String mime, {String? text}) =>
      _channel.invokeMethod<void>('shareFile', {
        'path': path,
        'mime': mime,
        'text': ?text,
      });
  static Future<void> shareText(String text) =>
      _channel.invokeMethod<void>('shareText', {'text': text});
  static Future<void> openUrl(String url) =>
      _channel.invokeMethod<void>('openUrl', {'url': url});
  static Future<void> previewHtml(String path) =>
      _channel.invokeMethod<void>('previewHtml', {'path': path});
}

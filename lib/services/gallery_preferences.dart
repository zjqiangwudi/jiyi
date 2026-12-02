import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

/// Device presentation preferences are independent of accounts and photo data.
class GalleryPreferences extends ChangeNotifier {
  final Map<String, String> _layouts = {};
  File? _file;
  Future<void> _writes = Future.value();
  String layout(String key, String fallback) => _layouts[key] ?? fallback;
  Future<void> flush() => _writes;
  Future<void> clear() async {
    await _writes.catchError((Object _) {});
    _layouts.clear();
    notifyListeners();
  }

  Future<void> load(String directory) async {
    _file = File('$directory/display-preferences.json');
    try {
      if (await _file!.exists()) {
        final data = jsonDecode(await _file!.readAsString()) as Map;
        for (final entry in data.entries) {
          if (entry.key is String &&
              ['single', 'grid', 'cards'].contains(entry.value)) {
            _layouts.putIfAbsent(
              entry.key as String,
              () => entry.value as String,
            );
          }
        }
      }
    } on Object {
      /* A damaged display preference must not affect records. */
    }
    notifyListeners();
  }

  Future<void> setLayout(String key, String value) {
    if (!['single', 'grid', 'cards'].contains(value)) {
      throw ArgumentError.value(value);
    }
    _layouts[key] = value;
    notifyListeners();
    final file = _file;
    if (file == null) return Future.value();
    final snapshot = jsonEncode(_layouts);
    final action = _writes.catchError((Object _) {}).then((_) async {
      final next = File('${file.path}.next');
      await next.writeAsString(snapshot, flush: true);
      if (await file.exists()) await file.delete();
      await next.rename(file.path);
    });
    _writes = action;
    return action;
  }
}

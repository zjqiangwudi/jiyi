import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/services/discover_entry.dart';
import 'dart:io';

/// A saved authenticated session; tests do not depend on a real NAS/network.
class TestComputer extends ComputerService {
  @override
  Future<List<DiscoverEntry>> discoveries(Directory cache) async => [];
  TestComputer()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-session',
        name: 'owner',
      );
  final favorites = <String, Map<String, dynamic>>{};
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    if (path == '/favorites') return favorites.values.toList();
    if (path.startsWith('/favorites/')) {
      final id = Uri.decodeComponent(path.split('/').last);
      if (method == 'DELETE') {
        favorites.remove(id);
        return {'removed': true};
      }
      return favorites[id] = {
        ...Map<String, dynamic>.from(json as Map),
        'routeId': id,
        'available': true,
      };
    }
    return path == '/logout' ? <String, dynamic>{} : [];
  }
}

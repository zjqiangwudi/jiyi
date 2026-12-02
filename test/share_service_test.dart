import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/services/share_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final start = DateTime.utc(2026, 11, 4);
  GeoSample point(int i, {int segment = 0}) => GeoSample(
    latitude: 30,
    longitude: 120 + i * .0005,
    timestamp: start.add(Duration(seconds: i * 30)),
    segment: segment,
  );
  HikeRecord route(List<GeoSample> points) => HikeRecord(
    id: 'route-test',
    title: '私人的路线标题',
    startedAt: start,
    points: points,
  );
  CheckIn checkIn(String id, int i) => CheckIn(
    id: id,
    title: id,
    note: '选择分享的文字',
    routeId: 'route-test',
    createdAt: start.add(Duration(seconds: i * 30)),
    location: point(i),
  );

  test(
    'public copy excludes both hidden route ends and endpoint stories',
    () async {
      final original = route(List.generate(11, point));
      final payload = await ShareService.publicPayload(original, [
        checkIn('起点附近', 0),
        checkIn('中途的故事', 5),
        checkIn('终点附近', 10),
      ]);
      final visible = (payload['segments'] as List)
          .expand((s) => s as List)
          .toList();
      expect(visible, isNotEmpty);
      expect(visible.any((p) => (p as List)[0] == 120), isFalse);
      expect(visible.any((p) => (p as List)[0] == 120.005), isFalse);
      expect((payload['stories'] as List).map((s) => s['title']), ['中途的故事']);
      expect(payload.containsKey('id'), isFalse);
      expect(original.points.length, 11);
      expect(original.points.first.longitude, 120);
    },
  );

  test('explicit full-route sharing can exclude all stories', () async {
    final payload = await ShareService.publicPayload(
      route(List.generate(11, point)),
      [checkIn('自己的文字', 5)],
      hideEndpoints: false,
      includeStories: false,
    );
    expect((payload['segments'] as List).single.length, 11);
    expect(payload['stories'], isEmpty);
    expect(payload['hiddenEndpoints'], false);
  });

  test(
    'pause segments never become a line connecting two distant places',
    () async {
      final payload = await ShareService.publicPayload(
        route([point(0), point(1), point(8, segment: 1), point(9, segment: 1)]),
        [],
        hideEndpoints: false,
      );
      expect((payload['segments'] as List).length, 2);
    },
  );

  test(
    'short private routes do not silently reveal hidden endpoints',
    () async {
      expect(
        () => ShareService.publicPayload(route([point(0), point(1)]), []),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('user text cannot close the JSON script or inject active HTML', () {
    const hostile = '</script><img src=x onerror=alert(1)>';
    final html = ShareService.htmlForPayload({
      'title': hostile,
      'stories': [
        {'title': hostile, 'note': hostile},
      ],
    });
    expect(html.contains(hostile), false);
    expect(html.contains(r'\u003c/script\u003e'), true);
  });

  test(
    'publishing without a configured service does not invent a link',
    () async {
      final value = await ShareService.publish(
        route([point(0), point(1)]),
        [],
        baseUrl: '',
      );
      expect(value, isNull);
    },
  );
}

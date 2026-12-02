import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models.dart';

/// Creates a share-only copy. Nothing is uploaded until [publish] is called.
class ShareService {
  static const configuredBaseUrl = String.fromEnvironment('SHARE_BASE_URL');
  static const endpointPrivacyMeters = 100.0;
  static const _maxPayloadBytes = 12 * 1024 * 1024;

  /// Public, redacted data suitable for both the HTML page and a route poster.
  /// Photo data is decoded and re-encoded, so source EXIF is not included.
  static Future<Map<String, dynamic>> publicPayload(
    HikeRecord route,
    List<CheckIn> checkIns, {
    bool hideEndpoints = true,
    bool includeStories = true,
  }) async {
    final accepted = acceptedTrackSegments(route.points)
        .map((s) => s.where(_validPoint).toList())
        .where((s) => s.isNotEmpty)
        .toList();
    final points = accepted.expand((s) => s).toList();
    if (points.length < 2) {
      throw const FormatException('至少记录两个有效轨迹点后，才可以分享路线。');
    }
    final cumulative = <double>[0];
    final displaySegment = <int>[];
    for (var i = 0; i < accepted.length; i++) {
      displaySegment.addAll(List.filled(accepted[i].length, i));
    }
    for (var i = 1; i < points.length; i++) {
      cumulative.add(
        cumulative.last +
            (displaySegment[i] == displaySegment[i - 1]
                ? _distance(points[i - 1], points[i])
                : 0),
      );
    }
    final visibleGeometryDistance = cumulative.last;
    final distance = route.distanceMeters;
    final visible = <GeoSample>[];
    final segments = <List<List<double>>>[];
    int? previousSegment;
    var hiddenGap = true;
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final canShare =
          !hideEndpoints ||
          (cumulative[i] >= endpointPrivacyMeters &&
              cumulative[i] <=
                  visibleGeometryDistance - endpointPrivacyMeters &&
              _distance(p, points.first) >= endpointPrivacyMeters &&
              _distance(p, points.last) >= endpointPrivacyMeters);
      if (!canShare) {
        hiddenGap = true;
        continue;
      }
      final segment = displaySegment[i];
      if (hiddenGap || segment != previousSegment || segments.isEmpty) {
        segments.add(<List<double>>[]);
      }
      segments.last.add([p.longitude, p.latitude]);
      visible.add(p);
      previousSegment = segment;
      hiddenGap = false;
    }
    segments.removeWhere((s) => s.length < 2);
    if (segments.isEmpty) {
      throw FormatException(
        hideEndpoints
            ? '这段路线太短，隐藏起终点后没有足够的公开路段。可以关闭位置隐藏后重试。'
            : '没有足够的连续轨迹点可分享。',
      );
    }
    final stories = <Map<String, Object?>>[];
    int? coverStoryIndex;
    if (includeStories) {
      final selected = route.orderedStops(
        checkIns.where((c) => c.routeId == route.id),
      );
      for (final c in selected) {
        final location = c.location;
        if (hideEndpoints) {
          // A story without location cannot be checked against the hidden area.
          // Also require it to lie near the visible route rather than assuming
          // that an unlocated/private photo is safe to export.
          if (location == null ||
              !_validPoint(location) ||
              _distance(location, points.first) < endpointPrivacyMeters ||
              _distance(location, points.last) < endpointPrivacyMeters ||
              !visible.any((p) => _distance(p, location) <= 100)) {
            continue;
          }
        }
        if (c.id == route.coverCheckInId) coverStoryIndex = stories.length;
        final photos = c.allPhotoPaths;
        for (final photo
            in photos.isEmpty ? <String?>[null] : photos.cast<String?>()) {
          stories.add({
            'title': c.title,
            'note': c.note,
            if (location != null && _validPoint(location))
              'coordinate': [location.longitude, location.latitude],
            'photoDataUri': await _photoDataUri(photo),
            // Public HTML omits exact timestamps and original local paths.
            'timeLabel': '${c.createdAt.month}月${c.createdAt.day}日',
          });
        }
      }
    }
    return {
      'version': 1,
      'title': route.title,
      'description': route.description,
      'difficulty': route.difficulty,
      'terrain': route.terrain,
      'transport': route.transport,
      'supplies': route.supplies,
      'coverStoryIndex': ?coverStoryIndex,
      'distanceMeters': distance,
      'elapsedSeconds': route.elapsedSeconds,
      'ascentMeters': route.ascentMeters,
      'segments': segments,
      'stories': stories,
      'hiddenEndpoints': hideEndpoints,
      'isDemo': route.isDemo,
    };
  }

  static Future<String> exportHtml(
    HikeRecord route,
    List<CheckIn> checkIns, {
    bool hideEndpoints = true,
    bool includeStories = true,
  }) async {
    final payload = await publicPayload(
      route,
      checkIns,
      hideEndpoints: hideEndpoints,
      includeStories: includeStories,
    );
    final html = htmlForPayload(payload);
    final directory = Directory(
      '${(await getTemporaryDirectory()).path}/shares',
    );
    await directory.create(recursive: true);
    final suffix = math.Random.secure().nextInt(0x7fffffff).toRadixString(36);
    final file = File(
      '${directory.path}/jiyi-${DateTime.now().millisecondsSinceEpoch}-$suffix.html',
    );
    await file.writeAsString(html, flush: true);
    return file.path;
  }

  /// Returns null when no sharing server has been configured.
  static Future<String?> publish(
    HikeRecord route,
    List<CheckIn> checkIns, {
    bool hideEndpoints = true,
    bool includeStories = true,
    String? baseUrl,
  }) async {
    final configured = (baseUrl ?? configuredBaseUrl).trim();
    if (configured.isEmpty) return null;
    final base = Uri.tryParse(configured);
    if (base == null ||
        !['http', 'https'].contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const FormatException('分享服务地址应为完整的 http 或 https 地址。');
    }
    final payload = await publicPayload(
      route,
      checkIns,
      hideEndpoints: hideEndpoints,
      includeStories: includeStories,
    );
    final bytes = utf8.encode(
      jsonEncode({'version': 1, 'html': htmlForPayload(payload)}),
    );
    if (bytes.length > _maxPayloadBytes) {
      throw const FormatException('分享内容超过 12 MB，请减少本次分享的照片。');
    }
    final endpoint = base.replace(
      path: '${base.path.replaceAll(RegExp(r'/+$'), '')}/api/shares',
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 15));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      final responseText = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != HttpStatus.created) {
        throw HttpException('分享服务暂不可用（${response.statusCode}），私人记录仍已保存在手机。');
      }
      final result = jsonDecode(responseText);
      final value = result is Map ? result['url'] : null;
      final url = value is String ? Uri.tryParse(value) : null;
      if (url == null ||
          !['http', 'https'].contains(url.scheme) ||
          url.host.isEmpty) {
        throw const FormatException('分享服务没有返回有效链接。');
      }
      return url.toString();
    } finally {
      client.close(force: true);
    }
  }

  static bool _validPoint(GeoSample p) =>
      p.latitude.isFinite &&
      p.longitude.isFinite &&
      p.latitude >= -85.05112878 &&
      p.latitude <= 85.05112878 &&
      p.longitude >= -180 &&
      p.longitude <= 180;

  static double _distance(GeoSample a, GeoSample b) {
    const r = 6371008.8;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final dLat = lat2 - lat1;
    final dLon = (b.longitude - a.longitude) * math.pi / 180;
    final h =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.asin(math.sqrt(h.clamp(0, 1)));
  }

  static Future<String?> _photoDataUri(String? path) async {
    if (path == null || path.isEmpty) return null;
    ui.Codec? codec;
    ui.Image? image;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      Uint8List bytes;
      if (path.startsWith('assets/')) {
        bytes = (await rootBundle.load(path)).buffer.asUint8List();
      } else {
        final file = File(path);
        if (!await file.exists() || await file.length() > 30 * 1024 * 1024) {
          return null;
        }
        bytes = await file.readAsBytes();
      }
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final scale = math.min(
        1.0,
        960 / math.max(descriptor.width, descriptor.height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return null;
      return 'data:image/png;base64,${base64Encode(png.buffer.asUint8List())}';
    } catch (_) {
      // A missing photo does not destroy an otherwise valid route share.
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// No user-controlled text is interpolated as HTML or executable JavaScript.
  static String htmlForPayload(Map<String, Object?> payload) {
    final safeJson = jsonEncode(payload)
        .replaceAll('<', r'\u003c')
        .replaceAll('>', r'\u003e')
        .replaceAll('&', r'\u0026')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
    return _template.replaceFirst('__JIYI_DATA__', safeJson);
  }

  static const _template = r'''<!doctype html>
<html lang="zh-CN" data-jiyi-share="1"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<meta name="theme-color" content="#426749"><title>迹忆 · 路线手记</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f1f4ee;color:#21372a;font:14px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","Microsoft YaHei",sans-serif}button{font:inherit;cursor:pointer}main{max-width:600px;margin:auto;background:#fff;min-height:100vh}header{padding:25px 22px 22px;background:#f5f7f1}.brand{display:flex;justify-content:space-between;align-items:center;font-size:22px;letter-spacing:3px;font-weight:650}.brand span{font-size:11px;color:#6a776b;letter-spacing:1px;font-weight:400}.eyebrow{font-size:11px;color:#56745a;margin:22px 0 6px}h1{font-size:30px;line-height:1.3;margin:0 0 8px;font-weight:650;overflow-wrap:anywhere}.subtitle{font-size:13px;color:#66756b;margin:0}.map{position:relative;width:100%;height:350px;background:#e8eee3;overflow:hidden}.map svg{display:block;width:100%;height:100%}.tiles{filter:saturate(.3) contrast(.75) brightness(1.12)}.routeHalo{fill:none;stroke:white;stroke-width:8;stroke-linejoin:round;stroke-linecap:round;vector-effect:non-scaling-stroke}.route{fill:none;stroke:#c9653e;stroke-width:4;stroke-linejoin:round;stroke-linecap:round;vector-effect:non-scaling-stroke}.mapNote{position:absolute;left:12px;top:12px;padding:5px 10px;border-radius:20px;background:#fff;color:#66756b;font-size:11px}.mapAction{position:absolute;right:12px;bottom:12px;border:0;border-radius:14px;background:#fff;color:#416548;padding:9px 13px;font-size:11px}.pinLayer{position:absolute;inset:0}.photoPin{position:absolute;transform:translate(-50%,-100%);width:53px;height:53px;padding:3px;background:white;border:0;border-radius:14px;box-shadow:0 3px 10px #21372a40}.photoPin img{height:100%;width:100%;object-fit:cover;border-radius:10px}.photoPin span{position:absolute;right:-4px;top:-5px;width:19px;height:19px;border-radius:50%;border:2px solid white;background:#426749;color:white;display:flex;align-items:center;justify-content:center;font-size:10px}.photoPin:after{content:"";position:absolute;left:calc(50% - 4px);bottom:-4px;width:8px;height:8px;background:white;transform:rotate(45deg)}.endpoint{position:absolute;transform:translate(-50%,-50%);padding:2px 5px;min-width:27px;height:27px;border-radius:50%;border:2px solid white;background:#426749;color:white;text-align:center;font-size:11px;font-weight:600;z-index:5}.endpoint.end{background:#c9653e}.credit{font-size:11px;line-height:1.4;padding:5px 8px;text-align:center;color:#617064}.credit a{color:inherit}.stats{display:flex;gap:8px;padding:17px 15px;border-bottom:1px solid #e3e9df}.stat{flex:1;text-align:center}.stat strong{display:block;font-size:20px;font-weight:600}.stat span{font-size:11px;color:#6c7a6d}.privacy{font-size:11px;padding:12px 20px 0;color:#68796b}.stories{padding:0 20px}.story{display:flex;gap:13px;padding:18px 0;border-bottom:1px solid #e3e9df;scroll-margin-top:15px}.story img{width:80px;height:90px;object-fit:cover;border-radius:13px;flex-shrink:0}.story .text{min-width:0}.story h2{font-size:15px;font-weight:600;margin:4px 0 5px;overflow-wrap:anywhere}.story p{font-size:13px;color:#69766b;margin:0;white-space:pre-wrap;overflow-wrap:anywhere}.story small{color:#537459;font-size:11px}.empty{font-size:13px;color:#69766b;padding:18px 0}.footer{padding:24px 22px;background:#f5f7f1;margin-top:16px}.footer strong{display:block;font-size:16px;margin-bottom:7px}.footer span{font-size:11px;color:#6d7b6f}.notice{font-size:11px;color:#6d7b6f;padding:0 20px 5px;margin:8px 0 0}button:focus-visible,a:focus-visible{outline:3px solid #426749;outline-offset:3px}@media(max-width:360px){.map{height:310px}h1{font-size:27px}.story img{width:67px;height:84px}.stat strong{font-size:18px}.brand span{letter-spacing:0}}
</style></head><body><main>
<header><div class="brand">迹忆<span>路线手记 · 无需安装</span></div><p class="eyebrow" id="type"></p><h1 id="title"></h1><p class="subtitle">走过的路，和想留下的喜欢。</p></header>
<div class="map"><svg id="mapSvg" role="img" aria-label="完整路线、起终点及沿途打卡"></svg><div class="pinLayer" id="pins"></div><span class="mapNote" id="mapNote">路线全览</span><button class="mapAction" id="mapAction" type="button">全览</button></div>
<div class="credit" id="credit"></div><div class="stats" id="stats"></div><div class="privacy" id="privacy"></div><p class="notice" id="notice"></p><section class="stories" id="stories" aria-label="沿途照片与故事"></section><footer class="footer"><strong>迹忆 · 留下路上的喜欢</strong><span>这是作者选择分享的路线内容，私人原始记录保留在作者设备中。</span></footer>
</main><script id="shareData" type="application/json">__JIYI_DATA__</script>
<script>
(function(){'use strict';const data=JSON.parse(document.getElementById('shareData').textContent),segments=data.segments||[],points=segments.flat(),stories=data.stories||[];
const el=id=>document.getElementById(id),node=(tag,attrs)=>{const n=document.createElementNS('http://www.w3.org/2000/svg',tag);for(const [k,v] of Object.entries(attrs||{}))n.setAttribute(k,v);return n;};
el('title').textContent=data.title||'我的路线手记';document.title=(data.title||'路线手记')+' · 迹忆';el('type').textContent=data.isDemo?'杭州 · OSM 路网示例':'分享的徒步记录';el('privacy').textContent=data.hiddenEndpoints?'已隐藏起终点附近各约 100 米，地图显示可公开路段。':'作者选择分享完整路线位置。';el('notice').textContent=data.isDemo?'示例几何来自 OSM 路网；照片与故事为演示内容，不作实际导航。':'';
const metrics=[[(Number(data.distanceMeters||0)/1000).toFixed(2)+' km','原路线长度'],[stories.length+' 个','沿途瞬间']];if(Number(data.elapsedSeconds)>0){const s=Math.floor(data.elapsedSeconds);metrics.push([[Math.floor(s/3600),Math.floor(s%3600/60),s%60].map(v=>String(v).padStart(2,'0')).join(':'),'记录时长']);}else if(data.ascentMeters!=null){metrics.push(['↑ '+Math.round(data.ascentMeters)+' m','累计爬升']);}else{metrics.push(['路线手记','链接分享']);}for(const [value,label]of metrics){const c=document.createElement('div');c.className='stat';const v=document.createElement('strong'),l=document.createElement('span');v.textContent=value;l.textContent=label;c.append(v,l);el('stats').append(c);}
stories.forEach((s,i)=>{const article=document.createElement('article');article.className='story';article.id='story-'+i;if(s.photoDataUri){const img=document.createElement('img');img.src=s.photoDataUri;img.alt='沿途照片 '+(i+1);article.append(img);}const text=document.createElement('div');text.className='text';const small=document.createElement('small'),title=document.createElement('h2'),note=document.createElement('p');small.textContent=(i+1)+' · '+(s.timeLabel||'沿途瞬间');title.textContent=s.title||'路上的一刻';note.textContent=s.note||'';text.append(small,title,note);article.append(text);el('stories').append(article);});if(!stories.length){const e=document.createElement('p');e.className='empty';e.textContent='本次分享只包含路线，没有公开私人照片与文字。';el('stories').append(e);}
function project(p,z){const n=256*Math.pow(2,z),lat=Math.max(-85.05112878,Math.min(85.05112878,p[1]))*Math.PI/180;return [(p[0]+180)/360*n,(1-Math.log(Math.tan(lat)+1/Math.cos(lat))/Math.PI)/2*n];}
function credit(){el('credit').textContent='离线轨迹简图 · 不含道路与地形底图；高德地图请查看在线分享链接';}
function draw(){const svg=el('mapSvg'),pins=el('pins'),width=svg.clientWidth,height=svg.clientHeight;if(!width||!points.length)return;svg.replaceChildren();pins.replaceChildren();let z=14;{const p0=points.map(p=>project(p,0)),xs=p0.map(p=>p[0]),ys=p0.map(p=>p[1]);const sx=Math.max(...xs)-Math.min(...xs),sy=Math.max(...ys)-Math.min(...ys);z=Math.max(1,Math.min(17,Math.floor(Math.log2(Math.min((width-95)/Math.max(sx,.000001),(height-130)/Math.max(sy,.000001))))));}const pp=points.map(p=>project(p,z)),xs=pp.map(p=>p[0]),ys=pp.map(p=>p[1]),minX=Math.min(...xs),maxX=Math.max(...xs),minY=Math.min(...ys),maxY=Math.max(...ys),ratio=width/height,vw=Math.max(maxX-minX+110,(maxY-minY+160)*ratio),vh=vw/ratio,x=(minX+maxX-vw)/2,y=(minY+maxY-vh)/2-10;svg.setAttribute('viewBox',[x,y,vw,vh].join(' '));svg.setAttribute('preserveAspectRatio','none');
for(const segment of segments){if(segment.length<2)continue;const d=segment.map((p,i)=>{const q=project(p,z);return(i?'L':'M')+q[0]+','+q[1];}).join(' ');svg.append(node('path',{class:'routeHalo',d}),node('path',{class:'route',d}));}const pos=(e,p)=>{const q=project(p,z);e.style.left=(q[0]-x)/vw*100+'%';e.style.top=(q[1]-y)/vh*100+'%';};stories.forEach((s,i)=>{if(!s.coordinate)return;const b=document.createElement('button');b.type='button';b.className='photoPin';b.setAttribute('aria-label','查看打卡 '+(i+1)+' '+(s.title||''));if(s.photoDataUri){const img=document.createElement('img');img.src=s.photoDataUri;img.alt='';b.append(img);}const number=document.createElement('span');number.textContent=i+1;b.append(number);pos(b,s.coordinate);b.addEventListener('click',()=>el('story-'+i).scrollIntoView({behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth',block:'start'}));pins.append(b);});[points[0],points[points.length-1]].forEach((p,i)=>{const e=document.createElement('span');e.className='endpoint'+(i?' end':'');e.textContent=i?'终':'起';pos(e,p);pins.append(e);});el('mapNote').textContent='离线轨迹简图';el('mapAction').textContent='全览';credit();}
el('mapAction').addEventListener('click',()=>draw());new ResizeObserver(draw).observe(el('mapSvg'));draw();})();
</script></body></html>''';
}

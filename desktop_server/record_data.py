"""Allowlisted private recovery data and portable owner-only track export."""
from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import json
import math
from xml.etree import ElementTree as ET

from .public_data import ROUTE_TEXT_LIMITS, number, photo_ids, text
SAMPLE_FIELDS = ("latitude", "longitude", "altitude", "accuracy", "altitudeAccuracy",
                 "timestamp", "provider", "segment")


def clean_sample(value):
    if not isinstance(value, dict):
        raise ValueError("轨迹点格式不正确")
    sample = {}
    for key, low, high in (
        ("latitude", -90, 90),
        ("longitude", -180, 180),
        ("altitude", -20000, 100000),
        ("accuracy", 0, 1000000),
        ("altitudeAccuracy", 0, 1000000),
    ):
        if key in value:
            sample[key] = None if value[key] is None else number(value[key], low, high)
    if "segment" in value:
        seg = value["segment"]
        if seg is None:
            sample["segment"] = None
        elif isinstance(seg, bool) or not isinstance(seg, int) or not 0 <= seg <= 100000:
            raise ValueError("轨迹分段格式不正确")
        else:
            sample["segment"] = seg
    if "timestamp" in value:
        ts = value["timestamp"]
        if ts is None:
            sample["timestamp"] = None
        elif isinstance(ts, bool):
            raise ValueError("轨迹时间格式不正确")
        elif isinstance(ts, str):
            sample["timestamp"] = text(ts, 80)
        elif isinstance(ts, (int, float)) and math.isfinite(ts):
            sample["timestamp"] = ts
        else:
            raise ValueError("轨迹时间格式不正确")
    if "provider" in value:
        sample["provider"] = None if value["provider"] is None else text(value["provider"], 64)
    return sample


def clean_route(value):
    if not isinstance(value, dict):
        raise ValueError("路线格式不正确")
    points = value.get("points", [])
    if not isinstance(points, list) or len(points) > 50000:
        raise ValueError("轨迹点数量不正确")
    route = {key: value[key] for key in
             ("id", "title", "startedAt", "endedAt", "elapsedSeconds", "isDemo", "status") if key in value}
    route["points"] = [clean_sample(point) for point in points]
    for key, limit in ROUTE_TEXT_LIMITS.items():
        if key in value:
            route[key] = text(value[key], limit)
    if "coverCheckInId" in value:
        route["coverCheckInId"] = None if value["coverCheckInId"] is None else text(value["coverCheckInId"], 150)
    if "storyOrder" in value:
        order = value["storyOrder"]
        if not isinstance(order, list) or len(order) > 200:
            raise ValueError("照片顺序不正确")
        route["storyOrder"] = list(dict.fromkeys(text(item, 150) for item in order))
    if isinstance(value.get("followPlan"), dict):
        plan = value["followPlan"]
        reference = plan.get("referencePoints", [])
        if not isinstance(reference, list) or len(reference) > 50000:
            raise ValueError("参考路线点数量不正确")
        mode = plan.get("mode", "forward")
        if mode not in ("forward", "reverse", "loop"):
            raise ValueError("跟走方式不正确")
        route["followPlan"] = {
            "sourceId": text(plan.get("sourceId", ""), 150),
            "title": text(plan.get("title", "参考路线"), 200),
            "mode": mode,
            "startIndex": int(number(plan.get("startIndex", 0), 0, 50000)),
            "reverseLoop": plan.get("reverseLoop") is True,
            "referencePoints": [clean_sample(point) for point in reference],
        }
        if "checkpoints" in plan:
            checkpoints = plan["checkpoints"]
            if not isinstance(checkpoints, list) or len(checkpoints) > 200:
                raise ValueError("沿途提醒点数量不正确")
            cleaned = []
            for checkpoint in checkpoints:
                if not isinstance(checkpoint, dict):
                    raise ValueError("沿途提醒点格式不正确")
                cleaned.append({"id": text(checkpoint.get("id", ""), 150),
                                "title": text(checkpoint.get("title", "沿途看点"), 200),
                                "latitude": number(checkpoint.get("latitude"), -90, 90),
                                "longitude": number(checkpoint.get("longitude"), -180, 180)})
            route["followPlan"]["checkpoints"] = cleaned
    return route


def clean_record(value, *, attachments=None):
    local_id = text(value.get("id", ""), 150)
    if not local_id:
        raise ValueError("记录编号为空")
    record_kind = value.get("recordKind", "route")
    if record_kind not in ("route", "moments"):
        raise ValueError("记录类型不正确")
    stops = value.get("checkIns", [])
    if not isinstance(stops, list) or len(stops) > 200:
        raise ValueError("打卡数量不正确")
    kept_stops = []
    for stop in stops:
        if not isinstance(stop, dict):
            raise ValueError("打卡格式不正确")
        kept = {key: stop[key] for key in
                ("id", "title", "note", "createdAt", "routeId", "photoId", "isDemo") if key in stop}
        if stop.get("photoId") is not None:
            kept["photoId"] = text(stop["photoId"], 150)
        if "photoIds" in stop:
            images = stop["photoIds"]
            if not isinstance(images, list) or len(images) > 9 or any(not isinstance(item, str) or not item or len(item) > 150 for item in images):
                raise ValueError("每个打卡最多保存 9 张照片")
            selected = photo_ids(stop)
            if len(selected) > 9:
                raise ValueError("每个打卡最多保存 9 张照片")
            kept["photoIds"] = selected
            if selected:
                kept["photoId"] = selected[0]
        if record_kind == "moments":
            kept["routeId"] = None
        if "location" in stop:
            kept["location"] = None if stop["location"] is None else clean_sample(stop["location"])
        kept_stops.append(kept)
    media = value.get("attachments", [] if attachments is None else attachments)
    if not isinstance(media, list) or len(media) > 20 or any(not isinstance(item, str) for item in media):
        raise ValueError("附加素材数量不正确")
    return {"id": local_id, "recordKind": record_kind, "title": text(value.get("title", "独立打卡" if record_kind == "moments" else "一次徒步"), 200),
            "route": {} if record_kind == "moments" else clean_route(value.get("route", {})), "checkIns": kept_stops,
            "attachments": list(dict.fromkeys(media))}


def record_digest(value):
    encoded = json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def _finite(value, minimum, maximum):
    return (not isinstance(value, bool) and isinstance(value, (int, float))
            and math.isfinite(value) and minimum <= value <= maximum)


def _time(value):
    try:
        if isinstance(value, bool):
            return None
        if isinstance(value, (int, float)) and math.isfinite(value):
            parsed = datetime.fromtimestamp(value / 1000, timezone.utc)
        elif isinstance(value, str):
            parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
            if parsed.tzinfo is None:
                return None
        else:
            return None
        return parsed.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    except (ValueError, OverflowError, OSError):
        return None


def record_gpx(record):
    """Export actual observations, preserving gaps without inventing a route."""
    namespace = "http://www.topografix.com/GPX/1/1"
    ET.register_namespace("", namespace)
    tag = lambda name: "{" + namespace + "}" + name
    root = ET.Element(tag("gpx"), {"version": "1.1", "creator": "迹忆"})
    track = ET.SubElement(root, tag("trk"))
    def xml_text(value):
        return "".join(char for char in value if char in "\t\n\r" or 0x20 <= ord(char) <= 0xD7FF
                       or 0xE000 <= ord(char) <= 0xFFFD or 0x10000 <= ord(char) <= 0x10FFFF)
    ET.SubElement(track, tag("name")).text = xml_text(record.get("title", "一次徒步"))
    route = record.get("route", {})
    if route.get("description"):
        ET.SubElement(track, tag("desc")).text = xml_text(route["description"])
    current = None
    previous_segment = object()
    count = 0
    for point in route.get("points", []):
        lat, lon = point.get("latitude"), point.get("longitude")
        if not _finite(lat, -90, 90) or not _finite(lon, -180, 180):
            current = None
            continue
        segment = point.get("segment", 0)
        if current is None or segment != previous_segment:
            current = ET.SubElement(track, tag("trkseg"))
        previous_segment = segment
        node = ET.SubElement(current, tag("trkpt"), {"lat": str(lat), "lon": str(lon)})
        altitude = point.get("altitude")
        if _finite(altitude, -20000, 100000):
            ET.SubElement(node, tag("ele")).text = str(altitude)
        timestamp = _time(point.get("timestamp"))
        if timestamp and not route.get("isDemo"):
            ET.SubElement(node, tag("time")).text = timestamp
        count += 1
    if not count:
        raise ValueError("这条记录还没有可导出的有效轨迹点")
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)

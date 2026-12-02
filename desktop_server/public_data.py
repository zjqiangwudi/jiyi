"""Produce an allowlisted share snapshot; never expose the private record JSON."""
from __future__ import annotations

import math
from datetime import datetime


ROUTE_TEXT_LIMITS = {
    "description": 4000, "difficulty": 80, "terrain": 500,
    "transport": 1500, "supplies": 1500,
}


def photo_ids(stop):
    ids = [stop.get("photoId")] + (stop.get("photoIds") if isinstance(stop.get("photoIds"), list) else [])
    return list(dict.fromkeys(item for item in ids if isinstance(item, str) and item))


def text(value, limit=2000):
    if not isinstance(value, str):
        raise ValueError("文字格式不正确")
    if len(value) > limit:
        raise ValueError("文字过长")
    return value


def number(value, minimum=0, maximum=100000000):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or not minimum <= value <= maximum:
        raise ValueError("数值不正确")
    return value


def coordinate(value):
    if not isinstance(value, list) or len(value) != 2:
        raise ValueError("坐标格式不正确")
    return [number(value[0], -180, 180), number(value[1], -85.05112878, 85.05112878)]


def distance(a, b):
    lat1, lat2 = math.radians(a[1]), math.radians(b[1])
    dlat, dlon = lat2-lat1, math.radians(b[0]-a[0])
    x = math.sin(dlat/2)**2 + math.cos(lat1)*math.cos(lat2)*math.sin(dlon/2)**2
    return 6371008.8 * 2 * math.asin(math.sqrt(min(1, max(0, x))))


def sample_time(value):
    try:
        if isinstance(value, bool):
            return None
        if isinstance(value, (int, float)):
            return value/1000
        if isinstance(value, str):
            return datetime.fromisoformat(value.replace('Z','+00:00')).timestamp()
    except (ValueError, OverflowError, OSError):
        pass
    return None


def accepted_track(route):
    """Return continuous accepted samples and cumulative travelled distance.

    Match HikeRecord.distanceMeters for timestamped observations: reject bad
    accuracy, non-increasing times and spikes; never bridge pauses or long gaps.
    Untimed demo geometry can be displayed without inventing observation times.
    """
    result=[]
    previous=None
    total=0.0
    display_segment=0
    for raw in route.get('points',[]):
        try:
            point=coordinate([raw['longitude'],raw['latitude']])
            accuracy=raw.get('accuracy')
            if accuracy is not None:
                number(accuracy,0,100)
            source_segment=raw.get('segment',0)
            timestamp=sample_time(raw.get('timestamp'))
        except (KeyError,TypeError,ValueError):
            previous=None
            display_segment+=1
            continue
        join=False
        if previous is not None:
            last,last_segment,last_time=previous
            if last_segment==source_segment:
                travelled=distance(last,point)
                if timestamp is not None and last_time is not None:
                    seconds=timestamp-last_time
                    if seconds<=0:
                        continue
                    if seconds<=180 and travelled/seconds>15:
                        display_segment+=1
                        continue
                    join=seconds<=180
                elif route.get('isDemo'):
                    join=True
                if join:
                    total+=travelled
        if not join:
            display_segment+=1
        result.append((point,display_segment,total))
        previous=(point,source_segment,timestamp)
    return result


def clean_public(value: dict) -> dict:
    segments = value.get("segments", [])
    if not isinstance(segments, list) or not segments or sum(len(s) for s in segments if isinstance(s, list)) > 50000:
        raise ValueError("路线点数量不正确")
    cleaned = []
    for segment in segments:
        if not isinstance(segment, list) or len(segment) < 2:
            raise ValueError("路线需要至少两个连续坐标")
        cleaned.append([coordinate(p) for p in segment])
    stories = value.get("stories", [])
    if not isinstance(stories, list) or len(stories) > 200:
        raise ValueError("一次最多分享 200 个打卡")
    result = {
        "title": text(value.get("title", "一次徒步"), 200),
        "segments": cleaned,
        "distanceMeters": number(value.get("distanceMeters", 0)),
        "elapsedSeconds": number(value.get("elapsedSeconds", 0)),
        "ascentMeters": None if value.get("ascentMeters") is None else number(value["ascentMeters"]),
        "hiddenEndpoints": value.get("hiddenEndpoints") is True,
        "isDemo": value.get("isDemo") is True,
        "stories": [],
    }
    for story in stories:
        if not isinstance(story, dict):
            raise ValueError("打卡格式不正确")
        clean = {"title": text(story.get("title", "路上的一刻"), 200), "note": text(story.get("note", ""), 12000), "timeLabel": text(story.get("timeLabel", ""), 60)}
        if story.get("coordinate") is not None:
            clean["coordinate"] = coordinate(story["coordinate"])
        # Media is separately validated and attached by the service.
        result["stories"].append(clean)
    for key, limit in ROUTE_TEXT_LIMITS.items():
        if key in value:
            result[key] = text(value[key], limit)
    if value.get("coverStoryIndex") is not None:
        index = value["coverStoryIndex"]
        if isinstance(index, bool) or not isinstance(index, int) or not 0 <= index < len(stories):
            raise ValueError("路线封面选择不正确")
        result["coverStoryIndex"] = index
    return result


def from_record(record: dict, hide=True, include_stories=True) -> dict:
    track=accepted_track(record.get('route',{}))
    points=[(p,segment) for p,segment,_ in track]
    if len(points) < 2:
        raise ValueError("至少需要两个有效轨迹点")
    cumulative=[length for _,_,length in track]
    total = cumulative[-1]
    visible = []
    segments = []
    last_segment = None
    gap = True
    for (p, segment), length in zip(points, cumulative):
        if hide and (length < 100 or total-length < 100 or distance(p, points[0][0]) < 100 or distance(p, points[-1][0]) < 100):
            gap = True
            continue
        if gap or segment != last_segment or not segments:
            segments.append([])
        segments[-1].append(p)
        visible.append(p)
        last_segment = segment
        gap = False
    segments = [s for s in segments if len(s) >= 2]
    if not segments:
        raise ValueError("隐藏起终点后路线太短，请关闭隐藏后重试")
    stories = []
    route = record.get("route", {})
    cover_index = None
    if include_stories:
        stops = list(record.get("checkIns", []))
        positions = {item: index for index, item in enumerate(route.get("storyOrder", [])) if isinstance(item, str)}
        stops.sort(key=lambda stop: positions.get(stop.get("id"), len(positions)))
        for stop in stops:
            location = stop.get("location")
            try:
                p = coordinate([location["longitude"], location["latitude"]]) if location else None
            except (KeyError, TypeError, ValueError):
                p = None
            if hide and (p is None or distance(p, points[0][0]) < 100 or distance(p, points[-1][0]) < 100 or not any(distance(p, other) <= 100 for other in visible)):
                continue
            story = {"title": stop.get("title", "路上的一刻"), "note": stop.get("note", ""), "timeLabel": ""}
            if p:
                story["coordinate"] = p
            if stop.get("id") == route.get("coverCheckInId"):
                cover_index = len(stories)
            images = photo_ids(stop)
            if images:
                stories.extend({**story, "photoId": image} for image in images)
            else:
                stories.append(story)
    result = {"title": record["title"], "segments": segments, "stories": stories, "distanceMeters": total,
            "elapsedSeconds": route.get("elapsedSeconds", 0), "ascentMeters": None,
            "hiddenEndpoints": hide, "isDemo": route.get("isDemo", False)}
    for key, limit in ROUTE_TEXT_LIMITS.items():
        if key in route:
            result[key] = text(route[key], limit)
    if cover_index is not None:
        result["coverStoryIndex"] = cover_index
    return result

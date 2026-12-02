from __future__ import annotations

import argparse
import ipaddress
import unicodedata
import re
import asyncio
import base64
import io
import json
import os
import secrets
import shutil
import subprocess
import time
from pathlib import Path
from urllib.parse import urlsplit

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse
from fastapi.responses import Response
import httpx
from PIL import Image, ImageOps

from .public_data import accepted_track, clean_public, from_record, number, photo_ids, text
from .store import Store, digest, password_hash, password_matches
from .amap import AmapConfig, MapPermissions, upstream_for
from .record_data import clean_record, record_digest, record_gpx
from .resumable import CHUNK_SIZE, ResumableUploads, file_hash
from . import ai_draft
from .runtime_config import RuntimeConfig, masked, validate_public_url

ROOT = Path(__file__).resolve().parent
MAX_JSON = 12 * 1024 * 1024
MAX_MEDIA = 250 * 1024 * 1024
ACCOUNT_QUOTA = 10 * 1024**3
ID = re.compile(r"^[A-Za-z0-9_-]{16,64}$")


def media_ids(record):
    return {image for stop in record.get("checkIns", []) for image in photo_ids(stop)} | set(record.get("attachments", []))


def discovery_media_ids(payload):
    return {s["photoId"] for s in payload.get("stories",[]) if s.get("photoId")} | set(payload.get("videos",[]))


def publication_digest(payload):
    return record_digest({**payload,"checkIns":sorted(payload.get("checkIns",[]),key=lambda s:s.get("id","")),
                          "attachments":sorted(payload.get("attachments",[]))})


def create_app(directory: Path, public_url="", lan_url="", amap_config: AmapConfig | None = None) -> FastAPI:
    public_url = validate_public_url(public_url)
    lan_url = lan_url.rstrip("/")
    store = Store(directory)
    store.cleanup_expired()
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
    app.state.store = store
    maps = amap_config if amap_config is not None else AmapConfig.load()
    private_config = RuntimeConfig(store.directory)
    maps = AmapConfig(private_config.get('webKey', maps.key), private_config.get('webSecurityCode', maps.security_code))
    map_permissions = MapPermissions()
    coordinate_lock = asyncio.Lock()
    last_coordinate_request = [0.0]
    attempts = {}

    def current_public_url() -> str:
        saved = private_config.get('publicUrl', None)
        if isinstance(saved, str):
            return saved or public_url
        return public_url

    def is_quick_tunnel_request(request: Request) -> bool:
        host = (request.url.hostname or "").lower()
        forwarded = request.headers.get("x-forwarded-proto", "").split(",", 1)[0].strip().lower()
        cf_visitor = request.headers.get("cf-visitor", "").replace(" ", "").lower()
        secure = request.url.scheme == "https" or forwarded == "https" or '"scheme":"https"' in cf_visitor
        return secure and host.endswith(".trycloudflare.com")

    def active_share_base(request: Request) -> str:
        # Quick Tunnels rotate hostnames; when called through one, prefer the
        # exact current HTTPS hostname over a stale configured public URL.
        if is_quick_tunnel_request(request):
            return "https://" + request.url.netloc
        return current_public_url() or lan_url

    @app.middleware("http")
    async def headers(request, call_next):
        response = await call_next(request)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
        response.headers["X-Frame-Options"] = "DENY"
        path = request.url.path
        if path.startswith("/static/") and response.status_code == 200:
            response.headers["Cache-Control"] = "public, max-age=3600"
        elif (path.startswith("/api/v2/media/") or (path.startswith("/s/") and "/media/" in path)) and response.status_code in (200, 206):
            response.headers["Cache-Control"] = "private, no-cache"
        else:
            response.headers["Cache-Control"] = "no-store"
        # The vendor SDK initializes an inline JavaScript iframe and dynamic code.
        # User text is rendered only with textContent; arbitrary HTML uploads are rejected.
        response.headers["Content-Security-Policy"] = "default-src 'self'; script-src 'self' https://webapi.amap.com https://*.amap.com https://*.autonavi.com 'unsafe-eval' 'unsafe-inline'; script-src-attr 'none'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https://*.amap.com https://*.autonavi.com; media-src 'self' blob:; connect-src 'self' https://*.amap.com https://*.autonavi.com; worker-src 'self' blob:; font-src 'self' data: https://*.amap.com; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'"
        return response

    @app.exception_handler(ValueError)
    async def invalid(request, error):
        return JSONResponse({"detail": str(error)}, status_code=400)

    @app.exception_handler(OSError)
    async def storage_error(request, error):
        return JSONResponse({"detail": "电脑存储暂时不可用，请检查磁盘空间后重试。"}, status_code=503)

    async def body(request):
        parts = bytearray()
        async for chunk in request.stream():
            parts.extend(chunk)
            if len(parts) > MAX_JSON:
                raise HTTPException(413, "内容超过 12 MB，请减少这次分享的照片。")
        try:
            value = json.loads(parts)
        except (ValueError, UnicodeError):
            raise ValueError("请求格式不正确")
        if not isinstance(value, dict):
            raise ValueError("请求格式不正确")
        return value

    def user(request):
        token = request.headers.get("authorization", "")
        if not token.startswith("Bearer ") or len(token) > 200:
            raise HTTPException(401, "请先连接电脑并登录。")
        row = store.one("SELECT u.* FROM users u JOIN sessions s ON u.id=s.owner WHERE s.hash=? AND s.expires>? AND u.disabled=0", (digest(token[7:]), time.time()))
        if row is None:
            raise HTTPException(401, "登录已过期，请重新登录电脑服务。")
        return row

    def administrator(request):
        account = user(request)
        if not account["admin"]:
            raise HTTPException(403, "只有管理员可以管理成员和查看存储用量。")
        return account

    def manageable_member(member_id, account):
        target = store.one("SELECT * FROM users WHERE id=?", (member_id,))
        if target is None:
            raise HTTPException(404, "成员不存在。")
        if target["id"] == account["id"] or target["admin"]:
            raise ValueError("不能通过成员管理停用或重置管理员账号。")
        return target

    def client_ip(request: Request) -> str:
        host = request.client.host if request.client else "unknown"
        trusted_peer = host in ("127.0.0.1", "::1", "testclient")
        if not trusted_peer:
            try:
                peer = ipaddress.ip_address(host)
                trusted_peer = peer.is_private or peer.is_loopback
            except ValueError:
                trusted_peer = False
        if trusted_peer and (os.environ.get("JIYI_TRUST_PROXY") == "1" or is_quick_tunnel_request(request)):
            for header in ("cf-connecting-ip", "x-forwarded-for"):
                raw = request.headers.get(header, "").split(",", 1)[0].strip()
                if not raw:
                    continue
                try:
                    return str(ipaddress.ip_address(raw))
                except ValueError:
                    continue
        return host

    def check_rate(request: Request):
        key = client_ip(request)
        now = time.monotonic()
        with store.lock:
            for old in list(attempts):
                if now - attempts[old][0] > 300:
                    del attempts[old]
            entry = attempts.get(key)
            if entry and entry[1] >= 20:
                raise HTTPException(429, "尝试过于频繁，请五分钟后再试。")

    def record_auth_failure(request: Request):
        key = client_ip(request)
        now = time.monotonic()
        with store.lock:
            started, count = attempts.get(key, (now, 0))
            if now - started > 300:
                started, count = now, 0
            attempts[key] = (started, count + 1)

    def credentials(value):
        name = text(value.get("name", ""), 30).strip()
        password = text(value.get("password", ""), 128)
        if not re.fullmatch(r"[\w\-\u4e00-\u9fff]{2,30}", name) or len(password) < 8:
            raise ValueError("用户名需 2–30 个字，密码至少 8 位。")
        return name, password

    def logged(row):
        return {"token": store.session(row["id"]), "name": row["name"], "admin": bool(row["admin"]), "instanceId": store.instance_id, "accountId": row['id'], 'serviceAddresses': [a for a in (lan_url, current_public_url()) if a]}

    def own_media(media_id, owner):
        row = store.one("SELECT * FROM media WHERE id=? AND owner=?", (media_id, owner))
        if row is None:
            raise HTTPException(404, "素材不存在或不属于此账号。")
        return row

    def record_for(record_id, account, own=False):
        row = store.one("SELECT * FROM records WHERE id=?", (record_id,))
        if row is None or (row["owner"] != account["id"] and (own or row["visibility"] != "circle")):
            raise HTTPException(404, "记录不存在或没有查看权限。")
        return row

    def recovery_payload(row, account):
        # Re-allowlist historical payloads as well; a recovery response never
        # contains server disk names or stale phone-local photo paths.
        payload = clean_record(json.loads(row["payload"]))
        media = []
        for media_id in sorted(media_ids(payload)):
            item = own_media(media_id, account["id"])
            media.append({key: item[key] for key in ("id", "kind", "mime", "bytes")})
        return {"recordId": row["id"], "localId": row["local_id"], "updated": row["updated"],
                "recordKind": payload["recordKind"], "sha256": record_digest(payload), "payload": payload, "media": media}

    def can_read_media(row, account):
        if row["owner"]==account["id"]:
            return True
        media_id=row["id"]
        return any(media_id in media_ids(json.loads(r["payload"])) for r in store.all("SELECT payload FROM records WHERE visibility='circle'")) or any(
            media_id in discovery_media_ids(json.loads(r["payload"])) for r in store.all("SELECT payload FROM discoveries"))

    def full_photo(row):
        # Preserve full resolution but never disclose an original's GPS/EXIF to readers.
        target=store.directory/"media"/(row["id"]+".full.jpg")
        if not target.exists():
            with Image.open(store.directory/"media"/row["filename"]) as image:
                image.load()
                photo=ImageOps.exif_transpose(image).convert("RGB")
                temporary=target.with_suffix("."+secrets.token_hex(6)+".tmp")
                photo.save(temporary,"JPEG",quality=95)
                os.replace(temporary,target)
        return target

    def share_for(share_id):
        row = store.one("SELECT * FROM shares WHERE id=? AND expires>?", (share_id, time.time()))
        if row is None:
            raise HTTPException(404, "这条分享已关闭、过期或不存在。")
        return row

    @app.get("/api/maps/config")
    def map_config(request: Request):
        share = request.query_params.get("share")
        if share:
            share_for(share)
            scope, identifier = "share", share
        else:
            user(request)
            scope, identifier = "session", digest(request.headers["authorization"][7:])
        if not maps.configured:
            return {"configured": False}
        permission = map_permissions.issue(scope, identifier)
        # A JS browser Key is public by design. Its security code never leaves this process.
        return {"configured": True, "key": maps.key, "serviceHost": "/maps/"+permission+"/_AMapService",
                "provider": "amap", "sourceCoordinates": "WGS84"}

    @app.get("/maps/{permission}/_AMapService/{path:path}")
    async def map_proxy(permission: str, path: str, request: Request):
        try:
            access = map_permissions.verify(permission)
        except ValueError:
            raise HTTPException(403, "地图会话已过期，请刷新页面。")
        if access["scope"] == "share":
            share_for(access["id"])
        elif store.one("SELECT hash FROM sessions WHERE hash=? AND expires>?", (access["id"], time.time())) is None:
            raise HTTPException(403, "请重新登录后查看地图。")
        upstream = upstream_for(path)
        if not maps.configured or upstream is None:
            raise HTTPException(404)
        if len(request.url.query) > 16000:
            raise HTTPException(414)
        parameters = [(k,v) for k,v in request.query_params.multi_items() if k.lower() not in ("key","jscode","securityjscode")]
        callback = request.query_params.get("callback")
        if callback and not re.fullmatch(r"[A-Za-z_$][A-Za-z0-9_$.]{0,127}",callback):
            raise HTTPException(400,"地图回调参数不正确。")
        parameters += [("key",maps.key),("jscode",maps.security_code)]
        try:
            async with httpx.AsyncClient(timeout=15, follow_redirects=False, trust_env=False) as client:
                if path == "v3/assistant/coordinate/convert":
                    async with coordinate_lock:
                        delay = 1.1-(time.monotonic()-last_coordinate_request[0])
                        if delay>0:
                            await asyncio.sleep(delay)
                        last_coordinate_request[0] = time.monotonic()
                        response = await client.get(upstream,params=parameters,headers={"Referer":str(request.base_url)})
                else:
                    response = await client.get(upstream,params=parameters,headers={"Referer":str(request.base_url)})
            if response.status_code != 200 or len(response.content)>8*1024*1024:
                raise HTTPException(502,"高德地图服务暂时不可用。")
            content_type = response.headers.get("content-type", "application/json")
            if callback:
                # The upstream uses JSONP even when it labels the response as JSON.
                # With nosniff enabled, browsers require JavaScript's MIME type here.
                content_type = "application/javascript"
            content = response.content
            if any(t in content_type for t in ("text/","json","javascript")):
                content = content.replace(maps.security_code.encode(), b"[redacted]")
            return Response(content, media_type=content_type)
        except httpx.HTTPError:
            raise HTTPException(502,"高德地图连接暂时失败，请稍后重试。") from None

    def save_photo(raw, owner):
        if len(raw) > 25 * 1024 * 1024:
            raise ValueError("单张照片最多 25 MB")
        import hashlib
        hashed = hashlib.sha256(raw).hexdigest()
        existing = store.one("SELECT id FROM media WHERE owner=? AND hash=? AND kind='photo'", (owner, hashed))
        if existing:
            return existing["id"]
        used = store.one("SELECT COALESCE(SUM(bytes),0) n FROM media WHERE owner=?", (owner,))["n"]
        if used + len(raw) > 10 * 1024**3 or shutil.disk_usage(store.directory).free < 1024**3:
            raise HTTPException(507, "电脑空间不足或已达到测试容量。")
        try:
            with Image.open(io.BytesIO(raw)) as image:
                image.load()
                preview = ImageOps.exif_transpose(image).convert("RGB")
                preview.thumbnail((1800, 1800))
                output = io.BytesIO()
                preview.save(output, "JPEG", quality=85)
        except (Image.DecompressionBombError, Image.DecompressionBombWarning, OSError, ValueError):
            raise ValueError("照片格式不支持，请使用 JPEG、PNG 或 WebP。")
        media_id = secrets.token_urlsafe(18)
        filename, thumb = media_id + ".original", media_id + ".jpg"
        (store.directory / "media" / filename).write_bytes(raw)
        (store.directory / "media" / thumb).write_bytes(output.getvalue())
        store.write("INSERT INTO media VALUES(?,?,?,?,?,?,?,?)", (media_id, owner, filename, "image/jpeg", len(raw), thumb, "photo", hashed))
        return media_id

    def transcode_video(source, owner, hashed=None):
        hashed = hashed or file_hash(source)
        existing = store.one("SELECT id FROM media WHERE owner=? AND kind='video' AND hash=? AND bytes=?", (owner, hashed, source.stat().st_size))
        if existing:
            return existing["id"]
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            raise ValueError("电脑尚未配置 FFmpeg，当前可先上传照片。")
        media_id = secrets.token_urlsafe(18)
        output = store.directory / "media" / (media_id + ".mp4")
        command = [ffmpeg, "-v", "error", "-nostdin", "-y", "-protocol_whitelist", "file,pipe", "-f", "mov", "-enable_drefs", "0", "-i", str(source),
                   "-map", "0:v:0", "-map", "0:a:0?", "-map_metadata", "-1", "-map_chapters", "-1",
                   "-vf", "scale=w='min(1280,iw)':h='min(1280,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",
                   "-c:v", "libx264", "-preset", "veryfast", "-crf", "25", "-pix_fmt", "yuv420p", "-c:a", "aac",
                   "-movflags", "+faststart", "-t", "600", str(output)]
        try:
            result = subprocess.run(command, capture_output=True, timeout=300,
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            if result.returncode or not output.exists():
                raise ValueError("视频无法处理，请使用常规 MP4 或 MOV 文件。")
            # The preview is a deliberate 10-minute maximum; preserve the full original privately.
            filename = media_id + ".original"
            shutil.move(source, store.directory / "media" / filename)
            store.write("INSERT INTO media VALUES(?,?,?,?,?,?,?,?)", (media_id, owner, filename, "video/mp4", (store.directory / "media" / filename).stat().st_size, output.name, "video", hashed))
            return media_id
        except (subprocess.TimeoutExpired, ValueError):
            output.unlink(missing_ok=True)
            raise ValueError("视频处理失败或超时，请缩短视频后重试。")

    uploads = ResumableUploads(store, save_photo, transcode_video, max_media=MAX_MEDIA, quota=ACCOUNT_QUOTA)
    app.state.uploads = uploads

    def make_share(owner, value):
        source = value.get("payload")
        record_id = value.get("recordId")
        if record_id:
            row = store.one("SELECT * FROM records WHERE id=? AND owner=?", (record_id, owner))
            if row is None:
                raise HTTPException(404, "只能分享自己的记录。")
            private = json.loads(row["payload"])
            if private.get("recordKind") == "moments":
                raise ValueError("独立打卡备份暂不支持生成路线分享，请先在本机整理到徒步路线。")
            if "selectedCheckInIds" in value:
                selected = value["selectedCheckInIds"]
                if not isinstance(selected,list) or len(selected)>200 or any(not isinstance(i,str) for i in selected):
                    raise ValueError("打卡选择不正确")
                available = {s.get("id") for s in private.get("checkIns",[])}
                if any(i not in available for i in selected):
                    raise ValueError("只能选择这条记录中的打卡")
                private = {**private,"checkIns":[s for s in private.get("checkIns",[]) if s.get("id") in selected]}
            source = from_record(private, value.get("hideEndpoints", True), value.get("includeStories", True))
        if not isinstance(source, dict):
            raise ValueError("请提供路线分享内容")
        clean = clean_public(source)
        for original, story in zip(source.get("stories", []), clean["stories"]):
            photo = original.get("photoId")
            data = original.get("photoDataUri")
            if data:
                if not isinstance(data, str) or not re.fullmatch(r"data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+", data):
                    raise ValueError("分享照片格式不正确")
                photo = save_photo(base64.b64decode(data.split(",", 1)[1], validate=True), owner)
            if photo:
                media = own_media(photo, owner)
                if media["kind"] != "photo":
                    raise ValueError("图片素材类型不正确")
                story["photoId"] = photo
        attachments = value.get("attachmentIds", [])
        if not isinstance(attachments, list) or len(attachments) > 20:
            raise ValueError("一次最多附加 20 个视频")
        clean["videos"] = []
        for media_id in attachments:
            media = own_media(media_id, owner)
            if media["kind"] != "video":
                raise ValueError("附加视频类型不正确")
            clean["videos"].append(media_id)
        days = int(number(value.get("days", 7), 1, 30))
        share_id = secrets.token_urlsafe(24)
        store.write("INSERT INTO shares(id,owner,title,payload,expires,created,created_by) VALUES(?,?,?,?,?,?,?)", (share_id, owner, clean["title"], json.dumps(clean, ensure_ascii=False), time.time()+days*86400, time.time(), owner))
        base = current_public_url() or lan_url
        return {"id": share_id, "path": "/r/"+share_id, "url": base+"/r/"+share_id if base else None, "external": bool(current_public_url()), "days": days}

    @app.get("/api/v2/status")
    def status():
        pub = current_public_url()
        return {"version": 2, "appVersion": "0.16.2", "instanceId": store.instance_id, "setupRequired": store.one("SELECT id FROM users LIMIT 1") is None,
                "external": bool(pub), "publicBaseUrl": pub, "lanBaseUrl": lan_url,
                "videoAvailable": shutil.which("ffmpeg") is not None, "mapProvider":"amap", "mapConfigured":maps.configured}

    @app.post("/api/v2/setup")
    async def setup(request: Request):
        check_rate(request)
        host = request.client.host if request.client else ""
        allow_lan = False
        if os.environ.get("JIYI_ALLOW_LAN_SETUP") == "1":
            try:
                allow_lan = ipaddress.ip_address(host).is_private
            except ValueError:
                pass
        if host not in ("127.0.0.1", "::1", "testclient") and not allow_lan:
            raise HTTPException(403, "请在这台电脑的浏览器完成首次设置。")
        value = await body(request)
        name, password = credentials(value)
        code_file = store.directory / "首次设置码.txt"
        with store.lock:
            if store.one("SELECT id FROM users LIMIT 1") or not code_file.exists():
                raise HTTPException(409, "电脑已经设置完成，请登录。")
            if not secrets.compare_digest(str(value.get("setupCode", "")), code_file.read_text(encoding="utf-8").strip()):
                record_auth_failure(request)
                raise HTTPException(403, "首次设置码不正确。")
            account_id = secrets.token_urlsafe(18)
            store.write("INSERT INTO users(id,name,password,admin) VALUES(?,?,?,1)", (account_id, name, password_hash(password)))
            code_file.unlink(missing_ok=True)
        return logged(store.one("SELECT * FROM users WHERE id=?", (account_id,)))

    @app.post("/api/v2/login")
    async def login(request: Request):
        check_rate(request)
        value = await body(request)
        name, password = credentials(value)
        row = store.one("SELECT * FROM users WHERE name=?", (name,))
        if row is None or row["disabled"] or not await asyncio.to_thread(password_matches, password, row["password"]):
            record_auth_failure(request)
            raise HTTPException(401, "用户名或密码不正确。")
        result = logged(row)
        previous = value.get('previousToken')
        result['previousSessionMatched'] = bool(isinstance(previous, str) and len(previous) <= 200 and store.one('SELECT hash FROM sessions WHERE hash=? AND owner=?', (digest(previous), row['id'])))
        return result

    @app.post("/api/v2/register")
    async def register(request: Request):
        check_rate(request)
        value = await body(request)
        name, password = credentials(value)
        hashed = await asyncio.to_thread(password_hash, password)
        incoming = unicodedata.normalize("NFKC", str(value.get("invite", "")))
        incoming = ''.join(c for c in incoming if unicodedata.category(c) != 'Cf')
        match = re.search(r'JY-[A-F0-9]{8}-[A-Za-z0-9_-]{16}', incoming)
        supplied = match.group(0) if match else re.sub(r'\s+', '', incoming)
        if supplied.startswith('JY-') and supplied.split('-')[1] != store.instance_id:
            record_auth_failure(request)
            raise HTTPException(403, "邀请码来自另一台迹忆服务，请使用邀请信息中的服务地址。")
        with store.lock:
            invite = store.one("SELECT * FROM invites WHERE hash=? AND expires>? AND uses>0", (digest(supplied), time.time()))
            if invite is None:
                record_auth_failure(request)
                known = store.one("SELECT expires,uses FROM invites WHERE hash=?", (digest(supplied),))
                if known is not None and known["uses"] <= 0:
                    raise HTTPException(403, "邀请码已被使用，请为每位好友重新生成。")
                if known is not None:
                    raise HTTPException(403, "邀请码已过期，请重新生成。")
                raise HTTPException(403, "找不到邀请码，请检查复制是否完整、是否连接了生成它的同一台 NAS。")
            if store.one("SELECT id FROM users WHERE name=?", (name,)):
                raise HTTPException(409, "这个用户名已被使用。")
            account_id = secrets.token_urlsafe(18)
            with store.db:
                store.db.execute("INSERT INTO users(id,name,password,admin) VALUES(?,?,?,0)", (account_id, name, hashed))
                store.db.execute("UPDATE invites SET uses=uses-1 WHERE hash=?", (invite["hash"],))
        return logged(store.one("SELECT * FROM users WHERE id=?", (account_id,)))

    @app.get("/api/v2/me")
    def me(request: Request):
        row = user(request)
        return {"name": row["name"], "admin": bool(row["admin"]), "instanceId": store.instance_id, "accountId": row['id'], 'serviceAddresses': [a for a in (lan_url, current_public_url()) if a]}

    @app.post("/api/v2/me/password")
    async def change_own_password(request: Request):
        check_rate(request)
        account = user(request)
        value = await body(request)
        current_password = text(value.get("currentPassword", ""), 128)
        new_password = text(value.get("newPassword", ""), 128)
        if len(new_password) < 8:
            raise ValueError("新密码至少 8 位。")
        if not await asyncio.to_thread(password_matches, current_password, account["password"]):
            record_auth_failure(request)
            raise HTTPException(401, "当前密码不正确。")
        hashed = await asyncio.to_thread(password_hash, new_password)
        with store.lock, store.db:
            store.db.execute("UPDATE users SET password=? WHERE id=?", (hashed, account["id"]))
            store.db.execute("DELETE FROM sessions WHERE owner=?", (account["id"],))
        new_token = store.session(account["id"])
        return {"ok": True, "token": new_token, "sessionsRevoked": True}

    @app.post("/api/v2/logout-others")
    def logout_others(request: Request):
        account = user(request)
        current_hash = digest(request.headers["authorization"][7:])
        with store.lock, store.db:
            cursor = store.db.execute("DELETE FROM sessions WHERE owner=? AND hash!=?", (account["id"], current_hash))
        return {"ok": True, "revoked": cursor.rowcount}

    def configuration_status(request: Request | None = None):
        ai = private_config.ai()
        pub = current_public_url()
        tunnel_base = active_share_base(request) if (request and is_quick_tunnel_request(request)) else pub
        return {'amap': {'configured': maps.configured, 'webKey': masked(maps.key), 'webSecurityCode': masked(maps.security_code)},
                'deepseek': {'configured': bool(ai['key']), 'key': masked(ai['key']), 'model': ai['model']},
                'cloudflare': {'configured': bool(tunnel_base), 'publicUrl': tunnel_base, 'savedPublicUrl': private_config.get('publicUrl', '')}}

    @app.get('/api/v2/admin/config')
    def admin_configuration(request: Request):
        administrator(request)
        return configuration_status(request)

    @app.put('/api/v2/admin/config/{group}')
    async def save_configuration(group: str, request: Request):
        nonlocal maps
        administrator(request)
        private_config.save(group, await body(request))
        if group == 'amap':
            maps = AmapConfig(private_config.get('webKey'), private_config.get('webSecurityCode'))
        return configuration_status(request)

    @app.get("/api/v2/admin/storage")
    def admin_storage(request: Request):
        administrator(request)
        disk = shutil.disk_usage(store.directory)
        media = store.one("SELECT COUNT(*) n,COALESCE(SUM(bytes),0) bytes FROM media")
        members = store.one("SELECT COUNT(*) n,SUM(CASE WHEN disabled=0 THEN 1 ELSE 0 END) active FROM users")
        return {"totalBytes": disk.total, "freeBytes": disk.free, "mediaBytes": media["bytes"],
                "mediaCount": media["n"], "recordCount": store.one("SELECT COUNT(*) n FROM records")["n"],
                "memberCount": members["n"], "activeMemberCount": members["active"] or 0,
                "accountQuotaBytes": ACCOUNT_QUOTA}

    @app.get("/api/v2/admin/members")
    def admin_members(request: Request):
        administrator(request)
        return [{"id": member["id"], "name": member["name"], "admin": bool(member["admin"]),
                 "disabled": bool(member["disabled"]),
                 "mediaBytes": store.one("SELECT COALESCE(SUM(bytes),0) n FROM media WHERE owner=?", (member["id"],))["n"],
                 "recordCount": store.one("SELECT COUNT(*) n FROM records WHERE owner=?", (member["id"],))["n"],
                 "activeSessionCount": store.one("SELECT COUNT(*) n FROM sessions WHERE owner=? AND expires>?", (member["id"], time.time()))["n"]}
                for member in store.all("SELECT id,name,admin,disabled FROM users ORDER BY admin DESC,name")]

    @app.post("/api/v2/admin/members/{member_id}/disabled")
    async def disable_member(member_id: str, request: Request):
        account = administrator(request)
        manageable_member(member_id, account)
        disabled = (await body(request)).get("disabled")
        if not isinstance(disabled, bool):
            raise ValueError("请选择停用或启用成员。")
        with store.lock, store.db:
            store.db.execute("UPDATE users SET disabled=? WHERE id=?", (int(disabled), member_id))
            if disabled:
                store.db.execute("DELETE FROM sessions WHERE owner=?", (member_id,))
        return {"ok": True, "disabled": disabled}

    @app.post("/api/v2/admin/members/{member_id}/password")
    async def reset_member_password(member_id: str, request: Request):
        account = administrator(request)
        manageable_member(member_id, account)
        password = text((await body(request)).get("password", ""), 128)
        if len(password) < 8:
            raise ValueError("新密码至少 8 位。")
        hashed = await asyncio.to_thread(password_hash, password)
        with store.lock, store.db:
            store.db.execute("UPDATE users SET password=? WHERE id=?", (hashed, member_id))
            store.db.execute("DELETE FROM sessions WHERE owner=?", (member_id,))
        return {"ok": True, "sessionsRevoked": True}

    @app.post("/api/v2/logout")
    def logout(request: Request):
        user(request)
        store.write("DELETE FROM sessions WHERE hash=?", (digest(request.headers["authorization"][7:]),))
        return {"ok": True}

    @app.post("/api/v2/invites")
    def invite(request: Request):
        if not user(request)["admin"]:
            raise HTTPException(403, "只有电脑管理员可以邀请成员。")
        code = "JY-" + store.instance_id + "-" + secrets.token_urlsafe(12)
        store.write("INSERT INTO invites VALUES(?,?,1)", (digest(code), time.time()+7*86400))
        return {"code": code, "days": 7, "uses": 1, "serviceUrl": active_share_base(request)}

    @app.post("/api/v2/media/uploads")
    async def initialize_upload(request: Request):
        account = user(request)
        return await uploads.initialize(account["id"], await body(request))

    @app.get("/api/v2/media/uploads/{upload_id}")
    async def upload_status(upload_id: str, request: Request):
        return await uploads.status(upload_id, user(request)["id"])

    @app.put("/api/v2/media/uploads/{upload_id}")
    async def upload_chunk(upload_id: str, request: Request):
        account = user(request)
        uploads.row(upload_id, account["id"])
        try:
            offset = int(request.query_params.get("offset", ""))
        except ValueError:
            raise ValueError("请提供已上传的位置。")
        parts = bytearray()
        async for chunk in request.stream():
            parts.extend(chunk)
            if len(parts) > CHUNK_SIZE:
                raise HTTPException(413, "每次最多上传 2 MB，请重新开始此分片。")
        return await uploads.append(upload_id, account["id"], offset, parts)

    @app.post("/api/v2/media/uploads/{upload_id}/complete")
    async def complete_upload(upload_id: str, request: Request):
        return await uploads.complete(upload_id, user(request)["id"])

    @app.post("/api/v2/media", status_code=201)
    async def upload(request: Request):
        account = user(request)
        if shutil.disk_usage(store.directory).free < 1024**3:
            raise HTTPException(507, "电脑剩余空间不足 1 GB，请先清理空间。")
        try:
            length = int(request.headers.get("content-length", "0"))
        except ValueError:
            raise ValueError("上传长度不正确")
        if not 0 < length <= MAX_MEDIA:
            raise HTTPException(413, "单个素材最多 250 MB。")
        total = store.one("SELECT COALESCE(SUM(bytes),0) n FROM media WHERE owner=?", (account["id"],))["n"]
        if total + length > ACCOUNT_QUOTA:
            raise HTTPException(413, "此账号已达到当前 10 GB 测试容量。")
        kind = request.query_params.get("kind", "photo")
        if kind not in ("photo", "video"):
            raise ValueError("素材类型不正确")
        if kind == "photo" and length > 25 * 1024 * 1024:
            raise HTTPException(413, "单张照片最多 25 MB。")
        uploads.capacity(account["id"], length)
        temporary = store.directory / "media" / (secrets.token_hex(16)+".upload")
        size = 0
        try:
            with temporary.open("wb") as output:
                async for chunk in request.stream():
                    size += len(chunk)
                    if size > min(length, MAX_MEDIA):
                        raise HTTPException(413, "上传内容超过限制。")
                    output.write(chunk)
            if size != length:
                raise ValueError("上传尚未完成，请重试")
            media_id = await asyncio.to_thread(save_photo, temporary.read_bytes(), account["id"]) if kind == "photo" else await asyncio.to_thread(transcode_video, temporary, account["id"])
            return {"id": media_id, "kind": kind}
        finally:
            temporary.unlink(missing_ok=True)

    @app.get("/api/v2/media/{media_id}")
    def private_media(media_id: str, request: Request):
        account = user(request)
        row = store.one("SELECT * FROM media WHERE id=?", (media_id,))
        if row is None:
            raise HTTPException(404)
        if not can_read_media(row,account):
            raise HTTPException(404)
        return FileResponse(store.directory/"media"/row["preview"], media_type=row["mime"])

    @app.get("/api/v2/media/{media_id}/original")
    def original_media(media_id: str, request: Request):
        account=user(request)
        row=store.one("SELECT * FROM media WHERE id=?",(media_id,))
        if row is None or not can_read_media(row,account):
            raise HTTPException(404)
        if row["owner"]!=account["id"]:
            path=full_photo(row) if row["kind"]=="photo" else store.directory/"media"/row["preview"]
            return FileResponse(path,media_type=row["mime"])
        original=store.directory/"media"/row["filename"]
        mime=row["mime"]
        if row["kind"]=="photo":
            with Image.open(original) as image:
                mime=Image.MIME.get(image.format,"application/octet-stream")
        return FileResponse(original,media_type=mime)

    def save_record_value(account, value):
        local_id = text(value.get("id", ""), 150)
        if not local_id:
            raise ValueError("记录编号为空")
        previous = store.one("SELECT payload FROM records WHERE owner=? AND local_id=?", (account["id"], local_id))
        if previous and json.loads(previous["payload"]).get("recordKind", "route") != value.get("recordKind", "route"):
            raise ValueError("不能用另一种记录类型覆盖已有备份，请使用不同的记录编号。")
        record = clean_record(value, attachments=json.loads(previous["payload"]).get("attachments", []) if previous else [])
        checksum = record_digest(record)
        for media_id in media_ids(record):
            own_media(media_id, account["id"])
        record_id = store.save_record(account["id"], record)
        updated = store.one("SELECT updated FROM records WHERE id=? AND owner=?", (record_id, account["id"]))["updated"]
        return {"id": record_id, "private": True, "updated": updated, "sha256": checksum}

    @app.post("/api/v2/records", status_code=201)
    async def save_record(request: Request):
        return save_record_value(user(request), await body(request))

    @app.post("/api/v2/moments", status_code=201)
    async def save_moments(request: Request):
        account = user(request)
        value = await body(request)
        return save_record_value(account, {**value, "recordKind": "moments"})

    @app.get("/api/v2/records")
    def records(request: Request):
        account = user(request)
        result = []
        rows = store.all("""SELECT r.*,u.name,d.id AS discovery_id FROM records r
            JOIN users u ON u.id=r.owner
            LEFT JOIN discoveries d ON d.record_id=r.id AND d.owner=r.owner
            WHERE r.owner=? OR r.visibility='circle' ORDER BY r.updated DESC LIMIT 500""", (account["id"],))
        for row in rows:
            payload = json.loads(row["payload"])
            cover = next((stop for stop in payload.get("checkIns", [])
                          if stop.get("id") == payload.get("route", {}).get("coverCheckInId")), {})
            candidates = list(dict.fromkeys(
                photo_ids(cover) + [image for stop in payload.get("checkIns", []) for image in photo_ids(stop)]
                + payload.get("attachments", [])))
            # Thumbnails follow the full record's permission. A separately published
            # discovery never makes the source record or its unselected media public.
            photos = set()
            if candidates:
                placeholders = ",".join("?" for _ in candidates)
                photos = {item["id"] for item in store.all(
                    "SELECT id FROM media WHERE owner=? AND kind='photo' AND id IN (" + placeholders + ")",
                    (row["owner"], *candidates))}
            ordered_photos = [media_id for media_id in candidates if media_id in photos]
            result.append({"id": row["id"], "title": row["title"], "visibility": row["visibility"],
                           "updated": row["updated"], "mine": row["owner"] == account["id"], "author": row["name"],
                           "recordKind": payload.get("recordKind", "route"),
                           "published": row["discovery_id"] is not None, "discoveryId": row["discovery_id"],
                           "previewMediaIds": ordered_photos[:3], "photoCount": len(ordered_photos)})
        return result

    @app.get("/api/v2/records/status")
    def record_status(request: Request):
        account = user(request)
        # Phone-local ids are only useful to the owner. Never return circle members'
        # private backup status, or infer publication from the source visibility.
        return [{"localId": row["local_id"], "recordId": row["id"], "visibility": row["visibility"],
                 "published": row["discovery_id"] is not None, "discoveryId": row["discovery_id"],
                 "sourceMarker": row["source_marker"], "revision": row["revision"],
                 "sourceKnown": bool(row["source_digest"]),
                 "selection": json.loads(row["selection"]) if row["selection"] else None,
                 "changed": bool(row["source_digest"] and row["source_digest"] != publication_digest(json.loads(row["payload"]))) }
                for row in store.all("""SELECT r.id,r.local_id,r.visibility,r.payload,d.id AS discovery_id,d.source_marker,d.source_digest,d.revision,d.selection FROM records r
                    LEFT JOIN discoveries d ON d.record_id=r.id AND d.owner=r.owner
                    WHERE r.owner=? ORDER BY r.updated DESC""", (account["id"],))]

    @app.get("/api/v2/records/owned")
    def owned_records(request: Request):
        account = user(request)
        rows = store.all("""SELECT r.*,d.id AS discovery_id FROM records r
            LEFT JOIN discoveries d ON d.record_id=r.id AND d.owner=r.owner
            WHERE r.owner=? ORDER BY r.updated DESC LIMIT 500""", (account["id"],))
        result = []
        for row in rows:
            payload = clean_record(json.loads(row["payload"]))
            counts = {"photo": 0, "video": 0}
            for media_id in media_ids(payload):
                item = own_media(media_id, account["id"])
                counts[item["kind"]] = counts.get(item["kind"], 0) + 1
            result.append({"id": row["id"], "localId": row["local_id"], "title": row["title"],
                           "updated": row["updated"], "visibility": row["visibility"],
                           "recordKind": payload["recordKind"],
                           "checkInIds": [s.get('id') for s in payload['checkIns']],
                           "published": row["discovery_id"] is not None, "discoveryId": row["discovery_id"],
                           "photoCount": counts["photo"], "videoCount": counts["video"],
                           "sha256": record_digest(payload)})
        return result

    @app.post('/api/v2/records/{record_id}/matches')
    async def matches_backup(record_id: str, request: Request):
        account=user(request)
        row=record_for(record_id,account,True)
        value=await body(request)
        incoming=clean_record(value)
        hashes=value.get('photoHashes',{})
        if not isinstance(hashes,dict): raise ValueError('照片校验格式不正确。')
        expected=clean_record(json.loads(row['payload']))
        def comparable(payload,local=False):
            route=payload['route'].copy()
            if payload['recordKind']=='route':
                for key,default in {'elapsedSeconds':0,'isDemo':False,'status':'stopped','endedAt':None,
                    'description':'','difficulty':'','terrain':'','transport':'','supplies':'','coverCheckInId':None,'storyOrder':[]}.items():
                    route.setdefault(key,default)
            stops=[]
            for stop in payload['checkIns']:
                photo_hashes=hashes.get(stop.get('id'),[]) if local else [own_media(mid,account['id'])['hash'] for mid in photo_ids(stop)]
                if local and (not isinstance(photo_hashes,list) or len(photo_hashes)>9 or any(not isinstance(h,str) or not re.fullmatch('[a-f0-9]{64}',h) for h in photo_hashes)):
                    raise ValueError('照片校验值不正确。')
                kept={key:stop.get(key,default) for key,default in {'id':'','title':'','note':'','createdAt':None,'routeId':None,'location':None,'isDemo':False}.items()}
                kept['photoHashes']=list(dict.fromkeys(photo_hashes))
                stops.append(kept)
            return {'id':payload['id'],'title':payload['title'],'recordKind':payload['recordKind'],'route':route,
                    'checkIns':sorted(stops,key=lambda s:s['id'])}
        return {'matches':comparable(incoming,True)==comparable(expected)}

    @app.post("/api/v2/records/restore-batch")
    async def restore_batch(request: Request):
        account = user(request)
        selected = (await body(request)).get("recordIds")
        if not isinstance(selected, list) or not 1 <= len(selected) <= 20 or any(not isinstance(item, str) for item in selected):
            raise ValueError("每次请选择 1 至 20 条自己的备份")
        rows = [record_for(record_id, account, True) for record_id in dict.fromkeys(selected)]
        total = 0
        records = []
        for row in rows:
            item = recovery_payload(row, account)
            total += len(json.dumps(item, ensure_ascii=False).encode("utf-8"))
            if total > MAX_JSON:
                raise HTTPException(413, "这批记录超过 12 MB，请减少本次恢复数量。")
            records.append(item)
        return {"records": records}

    @app.get("/api/v2/records/{record_id}/restore")
    def restore_record(record_id: str, request: Request):
        account = user(request)
        return recovery_payload(record_for(record_id, account, True), account)

    @app.get("/api/v2/records/{record_id}/gpx")
    def export_gpx(record_id: str, request: Request):
        account = user(request)
        row = record_for(record_id, account, True)
        payload = clean_record(json.loads(row["payload"]))
        return Response(record_gpx(payload), media_type="application/gpx+xml",
                        headers={"Content-Disposition": 'attachment; filename="jiyi-track.gpx"'})

    @app.get("/api/v2/records/{record_id}")
    def record(record_id: str, request: Request):
        row = record_for(record_id, user(request))
        private=json.loads(row["payload"])
        try:
            map_payload=from_record(private,False,True)
        except ValueError:
            map_payload=None
        return {"id": row["id"], "visibility": row["visibility"], "recordKind": private.get("recordKind", "route"), "payload": private,"mapPayload":map_payload}

    def cleanup_orphan_media(owner: str) -> int:
        referenced: set[str] = set()
        now = time.time()
        with store.lock:
            for row in store.all("SELECT payload FROM records WHERE owner=?", (owner,)):
                referenced |= media_ids(json.loads(row["payload"]))
            for row in store.all("SELECT payload FROM discoveries WHERE owner=?", (owner,)):
                referenced |= discovery_media_ids(json.loads(row["payload"]))
            for row in store.all("SELECT payload FROM shares WHERE owner=? AND expires>?", (owner, now)):
                referenced |= discovery_media_ids(json.loads(row["payload"]))
            for row in store.all("SELECT media_id FROM media_uploads WHERE owner=? AND media_id IS NOT NULL AND expires>?", (owner, now)):
                referenced.add(row["media_id"])
            orphans = [row for row in store.all("SELECT id,filename,preview FROM media WHERE owner=?", (owner,)) if row["id"] not in referenced]
            if not orphans:
                return 0
            with store.db:
                for row in orphans:
                    store.db.execute("DELETE FROM media WHERE id=? AND owner=?", (row["id"], owner))
        media_dir = store.directory / "media"
        for row in orphans:
            for name in {row["filename"], row["preview"], row["id"] + ".full.jpg"} - {None}:
                (media_dir / name).unlink(missing_ok=True)
        return len(orphans)

    @app.delete("/api/v2/records/{record_id}")
    def delete_record(record_id: str, request: Request):
        account = user(request)
        row = record_for(record_id, account, True)
        store.write("DELETE FROM records WHERE id=? AND owner=?", (row["id"], account["id"]))
        store.cleanup_expired()
        cleaned = cleanup_orphan_media(account["id"])
        return {"deleted": True, "cleanedMedia": cleaned}

    @app.post("/api/v2/records/{record_id}/visibility")
    async def visibility(record_id: str, request: Request):
        row = record_for(record_id, user(request), True)
        value = (await body(request)).get("visibility")
        if value not in ("private", "circle"):
            raise ValueError("可见范围不正确")
        if value == "circle" and json.loads(row["payload"]).get("recordKind") == "moments":
            raise ValueError("独立打卡备份仅自己可见；请先将要分享的内容整理到徒步路线。")
        store.write("UPDATE records SET visibility=? WHERE id=?", (value, row["id"]))
        return {"visibility": value}

    @app.post("/api/v2/records/{record_id}/attachments")
    async def attach(record_id: str, request: Request):
        account = user(request)
        row = record_for(record_id, account, True)
        value = await body(request)
        media_id = value.get("mediaId")
        own_media(media_id, account["id"])
        record = json.loads(row["payload"])
        attachments = record.setdefault("attachments", [])
        if media_id not in attachments:
            if len(attachments) >= 20:
                raise ValueError("一次徒步最多附加 20 个视频")
            attachments.append(media_id)
        store.save_record(account["id"], record)
        return {"ok": True}

    @app.post("/api/v2/shares", status_code=201)
    async def publish(request: Request):
        account = user(request)
        result = await asyncio.to_thread(make_share, account["id"], await body(request))
        base = active_share_base(request)
        result["url"] = base + result["path"] if base else None
        result["external"] = is_quick_tunnel_request(request) or bool(current_public_url())
        return result

    @app.get('/api/v2/ai/config')
    def ai_configuration(request: Request):
        user(request)
        return ai_draft.configuration(private_config.ai())

    @app.post('/api/v2/ai/draft')
    async def draft_story(request: Request):
        account=user(request)
        value=await body(request)
        if value.get('confirmed') is not True:
            raise ValueError('请先确认将所选文字发送给 DeepSeek。')
        material=ai_draft.selected_text(value)
        if not ai_draft.configuration(private_config.ai())['configured']:
            raise HTTPException(503,'尚未配置 DeepSeek，请管理员配置 NAS 的 API Key。')
        now=time.time()
        with store.lock,store.db:
            store.db.execute('DELETE FROM ai_requests WHERE created<?',(now-3600,))
            count=store.one('SELECT COUNT(*) n, MAX(created) last FROM ai_requests WHERE owner=?',(account['id'],))
            total=store.one('SELECT COUNT(*) n FROM ai_requests')['n']
            if count['n']>=5 or total>=30 or (count['last'] and now-count['last']<10):
                raise HTTPException(429,'AI 请求较多，请稍后再试。每个账号每小时最多 5 次，全圈最多 30 次。')
            store.db.execute('INSERT INTO ai_requests VALUES(?,?)',(account['id'],now))
        return await ai_draft.generate(material, private_config.ai())

    @app.post("/api/v2/discover", status_code=201)
    async def publish_discovery(request: Request):
        account=user(request)
        value=await body(request)
        row=record_for(value.get("recordId"),account,True)
        private=json.loads(row["payload"])
        if private.get("recordKind") == "moments":
            raise ValueError("独立打卡备份不能作为徒步路线发布。")
        if private.get("route",{}).get("status") in ("recording","paused"):
            raise ValueError("请先结束徒步，再发布到发现")
        selected=value.get("selectedCheckInIds",[])
        if not isinstance(selected,list) or len(selected)>200 or any(not isinstance(i,str) for i in selected):
            raise ValueError("打卡选择不正确")
        available={s.get("id") for s in private.get("checkIns",[])}
        if any(i not in available for i in selected):
            raise ValueError("只能发布这条路线中选择的打卡")
        chosen={**private,"checkIns":[s for s in private.get("checkIns",[]) if s.get("id") in selected]}
        source=from_record(chosen,value.get("hideEndpoints",True) is not False,True)
        payload=clean_public(source)
        for original,story in zip(source["stories"],payload["stories"]):
            if original.get("photoId"):
                photo=own_media(original["photoId"],account["id"])
                if photo["kind"]!="photo":
                    raise ValueError("图片素材类型不正确")
                story["photoId"]=photo["id"]
        videos=value.get("attachmentIds",[])
        if not isinstance(videos,list) or len(videos)>20 or any(not isinstance(i,str) for i in videos):
            raise ValueError("视频选择不正确")
        available_videos=set(private.get("attachments",[]))
        if any(i not in available_videos for i in videos):
            raise ValueError("只能选择这条记录的附加视频")
        for media_id in videos:
            if own_media(media_id,account["id"])["kind"]!="video":
                raise ValueError("视频素材类型不正确")
        payload["videos"]=videos
        marker = text(value.get("sourceMarker", ""), 200) or None
        update_note = text(value.get("updateNote", ""), 160).strip()
        with store.lock,store.db:
            existing=store.one("SELECT * FROM discoveries WHERE owner=? AND record_id=?",(account["id"],row["id"]))
            discovery_id=existing["id"] if existing else secrets.token_urlsafe(18)
            previous = json.loads(existing["payload"]) if existing else None
            changed = previous != payload
            revision = (existing["revision"] + int(changed)) if existing else 1
            now = time.time()
            published = now if changed else existing["published"]
            selection=json.dumps({'selectedCheckInIds':selected,'hideEndpoints':value.get('hideEndpoints',True) is not False,'attachmentIds':videos})
            store.db.execute("""INSERT INTO discoveries(id,owner,record_id,title,payload,published,revision,source_digest,source_marker,selection)
                VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(owner,record_id)
                DO UPDATE SET title=excluded.title,payload=excluded.payload,published=excluded.published,
                revision=excluded.revision,source_digest=excluded.source_digest,source_marker=excluded.source_marker,selection=excluded.selection""",
                (discovery_id,account["id"],row["id"],payload["title"],json.dumps(payload,ensure_ascii=False),published,
                 revision,publication_digest(private),marker,selection))
            if changed:
                labels = [("title","标题"),("description","手记"),("segments","路线"),("stories","沿途打卡"),
                          ("videos","视频"),("difficulty","难度"),("terrain","路况"),("transport","交通"),("supplies","补给")]
                summary = '、'.join(label for key,label in labels if previous is None or previous.get(key) != payload.get(key))
                note = "首次发布" if previous is None else update_note or ("更新了"+summary if summary else "更新了展示内容")
                store.db.execute("INSERT INTO discovery_history VALUES(?,?,?,?)",(discovery_id,revision,now,note))
        return {"id":discovery_id,"published":True,"revision":revision,"changed":changed}

    @app.get("/api/v2/discover")
    def discover(request: Request):
        account=user(request)
        return [{"id":r["id"],"title":r["title"],"author":r["name"],"own":r["owner"]==account["id"],"publishedAt":r["published"],
                 "revision":r["revision"],"commentCount":r["comment_count"],"payload":json.loads(r["payload"])}
            for r in store.all("""SELECT d.*,u.name,(SELECT COUNT(*) FROM comments c WHERE c.discovery_id=d.id AND c.deleted=0) AS comment_count
                FROM discoveries d JOIN users u ON u.id=d.owner ORDER BY published DESC LIMIT 500""")]

    @app.post("/api/v2/discover/{discovery_id}/share")
    def share_discovery(discovery_id: str, request: Request):
        account = user(request)
        row = store.one("SELECT * FROM discoveries WHERE id=?", (discovery_id,))
        if row is None:
            raise HTTPException(404, "这条发现路线已撤回或不存在。")
        # A discovery is already a deliberately selected circle snapshot. This
        # creates a separate, revocable H5 copy without exposing the full backup.
        payload = json.loads(row["payload"])
        share_id = secrets.token_urlsafe(24)
        expires = time.time() + 7 * 86400
        store.write(
            "INSERT INTO shares(id,owner,title,payload,expires,created,created_by) VALUES(?,?,?,?,?,?,?)",
            (share_id, row["owner"], row["title"], json.dumps(payload, ensure_ascii=False), expires, time.time(), account["id"]),
        )
        base = active_share_base(request)
        external = is_quick_tunnel_request(request) or bool(current_public_url())
        return {"id": share_id, "path": "/r/" + share_id, "url": base + "/r/" + share_id if base else None,
                "external": external, "days": 7}

    def favorite_view(account, row):
        result={"routeId":row["route_key"],"kind":row["kind"],"title":row["title"],"author":row["author"],"available":True,"reason":""}
        if row["kind"]=="discovery":
            current=store.one("SELECT d.title,u.name FROM discoveries d JOIN users u ON u.id=d.owner WHERE d.id=?",(row["route_key"][10:],))
            if current:
                result.update(title=current['title'],author=current['name'])
                if current['title']!=row['title'] or current['name']!=row['author']:
                    store.write('UPDATE favorites SET title=?,author=? WHERE owner=? AND route_key=?',(current['title'],current['name'],account['id'],row['route_key']))
            else:
                result.update(available=False,reason="作者已撤回或删除这条路线。")
        elif row['kind']=='local':
            current=store.one('SELECT title FROM records WHERE owner=? AND local_id=?',(account['id'],row['route_key']))
            if current: result['title']=current['title']
            else: result.update(available=False,reason='路线内容尚未备份，或备份已删除；原设备可能仍有本机记录。')
        return result

    @app.get('/api/v2/favorites')
    def favorites(request: Request):
        account=user(request)
        return [favorite_view(account,r) for r in store.all('SELECT * FROM favorites WHERE owner=? ORDER BY created DESC,route_key',(account['id'],))]

    @app.put('/api/v2/favorites/{route_key}')
    async def save_favorite(route_key: str, request: Request):
        account=user(request)
        value=await body(request)
        if not re.fullmatch(r'[A-Za-z0-9_-]{1,150}',route_key): raise ValueError('收藏路线编号不正确。')
        kind='discovery' if route_key.startswith('discovery-') else 'demo' if route_key.startswith('demo-') else 'local'
        title=text(value.get('title','收藏的路线'),120).strip() or '收藏的路线'
        author=text(value.get('author',''),80)
        with store.lock,store.db:
            if store.one('SELECT 1 FROM favorites WHERE owner=? AND route_key=?',(account['id'],route_key)) is None and store.one('SELECT COUNT(*) n FROM favorites WHERE owner=?',(account['id'],))['n']>=1000:
                raise ValueError('最多保存 1000 条收藏，请先整理收藏。')
            # Only a title/author remains if the author withdraws the route.
            # No private geometry, photographs or published snapshot is retained here.
            store.db.execute('INSERT INTO favorites VALUES(?,?,?,?,?,?) ON CONFLICT(owner,route_key) DO UPDATE SET title=excluded.title,author=excluded.author',(account['id'],route_key,kind,title,author,time.time()))
        return favorite_view(account,store.one('SELECT * FROM favorites WHERE owner=? AND route_key=?',(account['id'],route_key)))

    @app.delete('/api/v2/favorites/{route_key}')
    def remove_favorite(route_key: str, request: Request):
        account=user(request)
        store.write('DELETE FROM favorites WHERE owner=? AND route_key=?',(account['id'],route_key))
        return {'removed':True}

    def available_discovery(discovery_id):
        row=store.one("SELECT * FROM discoveries WHERE id=?",(discovery_id,))
        if row is None:
            raise HTTPException(404,"路线已撤回或不存在。")
        return row

    @app.get("/api/v2/discover/{discovery_id}/discussion")
    def discussion(discovery_id: str, request: Request):
        account=user(request)
        row=available_discovery(discovery_id)
        before = request.query_params.get('before')
        cutoff = number(float(before),0,1e12) if before is not None else 1e12
        limit=int(number(float(request.query_params.get('limit','50')),1,50))
        comments=store.all("""SELECT c.*,u.name,p.body AS parent_body,p.deleted AS parent_deleted,pu.name AS parent_author
            FROM comments c JOIN users u ON u.id=c.owner LEFT JOIN comments p ON p.id=c.parent_id AND p.discovery_id=c.discovery_id
            LEFT JOIN users pu ON pu.id=p.owner
            WHERE c.discovery_id=? AND c.deleted=0 AND c.created<? ORDER BY c.created DESC,c.id DESC LIMIT ?""",(discovery_id,cutoff,limit+1))
        visible=comments[:limit]
        author=store.one('SELECT name FROM users WHERE id=?',(row['owner'],))['name']
        return {"discovery":{"id":row['id'],'title':row['title'],'author':author,'own':row['owner']==account['id'],
                    'revision':row['revision'],'publishedAt':row['published'],'payload':json.loads(row['payload'])},
            "revision":row["revision"],"history":[dict(r) for r in store.all(
            "SELECT revision,created,note FROM discovery_history WHERE discovery_id=? ORDER BY revision DESC LIMIT 30",(discovery_id,))],
            "total":store.one("SELECT COUNT(*) n FROM comments WHERE discovery_id=? AND deleted=0",(discovery_id,))["n"],
            "nextBefore": visible[-1]["created"] if len(comments)>limit else None,
            "comments":[{"id":r["id"],"author":r["name"],"body":r["body"],"created":r["created"],
                "canDelete":r["owner"]==account["id"] or bool(account["admin"]),
                "replyTo":None if not r['parent_id'] else {'id':r['parent_id'],'author':r['parent_author'] or '圈内成员',
                    'body':'原评论已删除' if r['parent_deleted'] or r['parent_body'] is None else r['parent_body'][:180]}} for r in visible]}

    @app.post("/api/v2/discover/{discovery_id}/comments", status_code=201)
    async def add_comment(discovery_id: str, request: Request):
        account=user(request)
        value=await body(request)
        content=text(value.get('body',''),1000).strip()
        parent_id=value.get('parentId')
        if not content:
            raise ValueError('请填写评论内容。')
        with store.lock,store.db:
            available_discovery(discovery_id)
            if parent_id is not None:
                if not isinstance(parent_id,str) or not ID.fullmatch(parent_id): raise ValueError('回复对象不正确。')
                parent=store.one('SELECT id FROM comments WHERE id=? AND discovery_id=? AND deleted=0',(parent_id,discovery_id))
                if parent is None: raise HTTPException(404,'回复的评论已删除或不属于这条路线。')
            last=store.one("SELECT MAX(created) t FROM comments WHERE owner=?",(account["id"],))["t"]
            if last and time.time()-last<5:
                raise HTTPException(429,'评论发送太快，请稍等几秒。')
            identifier=secrets.token_urlsafe(18)
            store.db.execute("INSERT INTO comments(id,discovery_id,owner,body,created,parent_id) VALUES(?,?,?,?,?,?)",(identifier,discovery_id,account["id"],content,time.time(),parent_id))
        return {"id":identifier}

    @app.delete("/api/v2/discover/{discovery_id}/comments/{comment_id}")
    def delete_comment(discovery_id: str, comment_id: str, request: Request):
        account=user(request)
        with store.lock,store.db:
            available_discovery(discovery_id)
            row=store.one('SELECT owner FROM comments WHERE id=? AND discovery_id=? AND deleted=0',(comment_id,discovery_id))
            if row is None or (row['owner']!=account['id'] and not account['admin']):
                raise HTTPException(404,'评论不存在或无权删除。')
            store.db.execute("UPDATE comments SET body='',deleted=1 WHERE id=?",(comment_id,))
        return {"deleted":True}

    @app.delete("/api/v2/discover/{discovery_id}")
    def withdraw_discovery(discovery_id: str, request: Request):
        account=user(request)
        row=store.one("SELECT id FROM discoveries WHERE id=? AND owner=?",(discovery_id,account["id"]))
        if row is None:
            raise HTTPException(404,"只能撤回自己发布的路线。")
        with store.lock,store.db:
            store.db.execute("DELETE FROM comments WHERE discovery_id=?",(discovery_id,))
            store.db.execute("DELETE FROM discovery_history WHERE discovery_id=?",(discovery_id,))
            store.db.execute("DELETE FROM discoveries WHERE id=? AND owner=?",(discovery_id,account["id"]))
        return {"withdrawn":True}

    @app.get("/api/v2/shares")
    def shares(request: Request):
        account = user(request)
        base = active_share_base(request)
        external = is_quick_tunnel_request(request) or bool(current_public_url())
        return [{"id": r["id"], "title": r["title"], "expires": r["expires"], "path": "/r/"+r["id"], "url": base+"/r/"+r["id"] if base else None, "external": external}
                for r in store.all("SELECT * FROM shares WHERE (owner=? OR created_by=?) AND expires>? ORDER BY created DESC", (account["id"], account["id"], time.time()))]

    @app.delete("/api/v2/shares/{share_id}")
    def revoke(share_id: str, request: Request):
        account = user(request)
        store.write("DELETE FROM shares WHERE id=? AND (owner=? OR created_by=?)", (share_id, account["id"], account["id"]))
        return {"closed": True}

    @app.get("/api/public/{share_id}")
    def public_data(share_id: str):
        payload = json.loads(share_for(share_id)["payload"])
        for story in payload["stories"]:
            if story.get("photoId"):
                story["photoUrl"] = "/s/"+share_id+"/media/"+story.pop("photoId")
                story["photoFullUrl"] = story["photoUrl"]+"/full"
        payload["videos"] = ["/s/"+share_id+"/media/"+m for m in payload.get("videos", [])]
        return payload

    @app.get("/s/{share_id}/media/{media_id}")
    def shared_media(share_id: str, media_id: str):
        share = share_for(share_id)
        payload = json.loads(share["payload"])
        allowed = {s["photoId"] for s in payload["stories"] if s.get("photoId")} | set(payload.get("videos", []))
        if media_id not in allowed:
            raise HTTPException(404)
        row = own_media(media_id, share["owner"])
        return FileResponse(store.directory/"media"/row["preview"], media_type=row["mime"])

    @app.get("/s/{share_id}/media/{media_id}/full")
    def shared_full_photo(share_id: str, media_id: str):
        share=share_for(share_id)
        payload=json.loads(share["payload"])
        allowed={s["photoId"] for s in payload["stories"] if s.get("photoId")}
        if media_id not in allowed:
            raise HTTPException(404)
        row=own_media(media_id,share["owner"])
        return FileResponse(full_photo(row),media_type="image/jpeg")

    @app.get("/r/{share_id}")
    def page(share_id: str):
        try:
            share_for(share_id)
        except HTTPException:
            return HTMLResponse((ROOT/"static/viewer.html").read_text(encoding="utf-8"), status_code=404)
        return FileResponse(ROOT/"static/viewer.html", media_type="text/html")

    @app.get("/static/{filename}")
    def static(filename: str):
        if filename not in ("app.js", "viewer.js", "style.css", "amap-map.js", "gallery.js", "upload.js", "config.js", "web-polish.css", "brand.svg"):
            raise HTTPException(404)
        return FileResponse(ROOT/"static"/filename)

    @app.get("/")
    def home():
        return FileResponse(ROOT/"static/index.html", media_type="text/html")

    return app


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8788)
    parser.add_argument("--data-dir", type=Path, default=ROOT.parent/".local/computer-data")
    parser.add_argument("--public-url", default=os.environ.get("JIYI_PUBLIC_URL", ""))
    parser.add_argument("--lan-url", default="")
    parser.add_argument("--open-browser", action="store_true")
    args = parser.parse_args()
    import uvicorn
    app = create_app(args.data_dir, args.public_url, args.lan_url)
    print("迹忆电脑存储服务已启动。请在电脑浏览器打开 http://127.0.0.1:"+str(args.port), flush=True)
    print("数据目录："+str(args.data_dir.resolve()), flush=True)
    if args.open_browser:
        import threading
        import webbrowser
        timer = threading.Timer(1.0, lambda: webbrowser.open("http://127.0.0.1:"+str(args.port)))
        timer.daemon = True
        timer.start()
    uvicorn.run(app, host=args.host, port=args.port, access_log=False, proxy_headers=False, limit_concurrency=30, timeout_keep_alive=5)


if __name__ == "__main__":
    main()

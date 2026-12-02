"""AMap JS configuration and short-lived, scoped proxy permissions."""
from __future__ import annotations

import base64
from dataclasses import dataclass
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import time


@dataclass(frozen=True, repr=False)
class AmapConfig:
    key: str = ""
    security_code: str = ""

    @property
    def configured(self):
        return bool(re.fullmatch(r"[a-fA-F0-9]{32}", self.key) and re.fullmatch(r"[a-fA-F0-9]{32}", self.security_code))

    @classmethod
    def load(cls, path: Path | None = None):
        config = {}
        path = path or Path(__file__).resolve().parent.parent/".local/amap-web.env"
        if path.exists():
            for line in path.read_text(encoding="utf-8-sig").splitlines():
                key, sep, value = line.strip().partition("=")
                if sep and key in ("AMAP_WEB_KEY", "AMAP_WEB_SECURITY_CODE"):
                    config[key] = value.strip().strip('"').strip("'")
        return cls(os.environ.get("AMAP_WEB_KEY", config.get("AMAP_WEB_KEY", "")).strip(),
                   os.environ.get("AMAP_WEB_SECURITY_CODE", config.get("AMAP_WEB_SECURITY_CODE", "")).strip())


class MapPermissions:
    def __init__(self):
        self._secret = secrets.token_bytes(32)

    def issue(self, scope: str, identifier: str):
        data = base64.urlsafe_b64encode(json.dumps({"scope":scope,"id":identifier,"expires":int(time.time())+86400},separators=(",",":")).encode()).decode().rstrip("=")
        signature = hmac.new(self._secret, data.encode(), hashlib.sha256).hexdigest()
        return data+"."+signature

    def verify(self, token: str):
        if len(token)>600:
            raise ValueError("地图会话无效")
        try:
            data, signature = token.rsplit(".",1)
            expected = hmac.new(self._secret,data.encode(),hashlib.sha256).hexdigest()
            if not hmac.compare_digest(expected,signature):
                raise ValueError()
            value = json.loads(base64.urlsafe_b64decode(data+"="*(-len(data)%4)))
            if value["scope"] not in ("session","share") or value["expires"]<=time.time() or not isinstance(value["id"],str):
                raise ValueError()
            return value
        except (ValueError,KeyError,TypeError,UnicodeError):
            raise ValueError("地图会话已过期，请刷新页面") from None


def upstream_for(path: str):
    # Fixed upstream hosts only; this is not an arbitrary URL forwarding endpoint.
    if path == "v4/map/styles":
        return "https://webapi.amap.com/"+path
    if path in ("v3/assistant/coordinate/convert", "v3/iasdkauth", "v3/log/init", "v4/iasdkauth"):
        return "https://restapi.amap.com/"+path
    return None

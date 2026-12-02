"""Admin-editable private settings; stored alongside private NAS data."""
from pathlib import Path
import json
import os
import re
import threading
from urllib.parse import urlsplit


def masked(value):
    if not value:
        return ''
    return value[:3] + '***' + value[-3:] if len(value) >= 9 else '***'


def validate_public_url(value):
    if not isinstance(value, str):
        raise ValueError('外网地址必须是完整的 HTTPS 域名，不含路径。')
    cleaned = value.strip().rstrip('/')
    if not cleaned:
        return ''
    parsed = urlsplit(cleaned)
    if parsed.scheme != 'https' or not parsed.netloc or parsed.username or parsed.query or parsed.fragment or parsed.path not in ('', '/'):
        raise ValueError('外网地址必须是完整的 HTTPS 域名，不含路径。')
    return cleaned


class RuntimeConfig:
    def __init__(self, directory: Path):
        self.path = directory / 'private-config.json'
        self.lock = threading.RLock()
        self.values = json.loads(self.path.read_text(encoding='utf-8')) if self.path.exists() else {}

    def get(self, key, default=''):
        return self.values.get(key, default)

    def ai(self):
        return {
            'key': self.get('deepseekKey', os.environ.get('DEEPSEEK_API_KEY', '').strip()),
            'model': self.get('deepseekModel', os.environ.get('DEEPSEEK_MODEL', 'deepseek-flash').strip()),
        }

    def save(self, group, value):
        if group == 'amap':
            required = ('webKey', 'webSecurityCode')
            if set(value) != set(required) or any(not isinstance(value[k], str) or not re.fullmatch(r'[a-fA-F0-9]{32}', value[k]) for k in required):
                raise ValueError('请填写 32 位 Web端（JS API）Key 和安全密钥。')
        elif group == 'deepseek':
            required = ('deepseekKey', 'deepseekModel')
            if set(value) != set(required) or not isinstance(value['deepseekKey'], str) or not re.fullmatch(r'[A-Za-z0-9_-]{12,200}', value['deepseekKey']):
                raise ValueError('请填写有效的 DeepSeek API Key。')
            if not isinstance(value['deepseekModel'], str) or not re.fullmatch(r'[A-Za-z0-9_.-]{1,80}', value['deepseekModel']):
                raise ValueError('请填写有效的模型名称。')
        elif group == 'public':
            if set(value) != {'publicUrl'}:
                raise ValueError('请填写有效的 HTTPS 公开地址，或留空清除。')
            value = {'publicUrl': validate_public_url(value['publicUrl'])}
        else:
            raise ValueError('未知配置项目。')
        with self.lock:
            updated = {**self.values, **value}
            temporary = self.path.with_suffix('.next')
            fd = os.open(temporary, os.O_CREAT | os.O_TRUNC | os.O_WRONLY, 0o600)
            with os.fdopen(fd, 'w', encoding='utf-8') as file:
                json.dump(updated, file, ensure_ascii=False)
                file.flush()
                os.fsync(file.fileno())
            os.replace(temporary, self.path)
            self.values = updated

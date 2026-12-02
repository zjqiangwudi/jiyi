"""Export only project source and examples; never package local data or keys."""
from pathlib import Path
import hashlib
import re
import zipfile
import json
import os


ROOT = Path(__file__).resolve().parent.parent
ALLOWED_DIRS = {"lib","android","desktop_server","test","tools","assets","docs",".github"}
EXCLUDED_PARTS = {".local",".qa",".git",".gradle","build",".dart_tool",".idea","__pycache__","data","map"}
ALLOWED_EXTENSIONS = {".dart",".kt",".java",".xml",".kts",".pro",".properties",".example",".env.example",".txt",".md",".yaml",".yml",".json",".lock",".png",".jpg",".jpeg",".svg",".py",".ps1",".cjs",".js",".css",".html",".bat",".jar"}
ROOT_FILES = {"README.md","CHANGELOG.md","LICENSE","THIRD_PARTY_NOTICES.md","CONTRIBUTING.md","SECURITY.md","本地部署与开源说明.md","飞牛OS部署与调试.md","手动开启Cloudflare隧道.md","pubspec.yaml","pubspec.lock","analysis_options.yaml","Dockerfile","compose.yaml",".env.example",".gitignore",".dockerignore",".metadata","启动电脑存储.cmd"}
FORBIDDEN_NAMES = {"amap.properties","local.properties","key.properties","GeneratedPluginRegistrant.java",".env","amap-web.env","gradle.properties.local","build_demo_assets.py","START_BOOTSTRAP_LICENSE.txt","START_BOOTSTRAP_README.md"}
FORBIDDEN_NAMES |= {'private-config.json', 'private-config.next', 'device-settings.json'}


def project_version():
    return re.search(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)', (ROOT/'pubspec.yaml').read_text(encoding='utf-8'), re.M).group(1)


def source_files():
    for name in (project_version()+'体验步骤.md',):
        guide = ROOT/'交付'/name
        if guide.exists():
            yield guide
    for p in ROOT.iterdir():
        if p.is_file() and p.name in ROOT_FILES:
            yield p
    for directory in ALLOWED_DIRS:
        for p in (ROOT/directory).rglob('*'):
            relative = p.relative_to(ROOT)
            if p.is_symlink() or not p.is_file() or any(part in EXCLUDED_PARTS for part in relative.parts) or p.name in FORBIDDEN_NAMES:
                continue
            if p.name in ('gradlew','.gitignore') or p.suffix.lower() in ALLOWED_EXTENSIONS:
                yield p


def export(output: Path, computer_only=False):
    # Exact configured values are checked without writing them to logs.
    from desktop_server.amap import AmapConfig
    web = AmapConfig.load()
    secrets = [s.encode() for s in (web.key,web.security_code) if s]
    ai_key=os.environ.get('DEEPSEEK_API_KEY','').strip()
    private_ai=ROOT/'.local/nas-ai-key.json'
    if private_ai.exists():
        ai_key=json.loads(private_ai.read_text(encoding='utf-8')).get('key','')
    if ai_key: secrets.append(ai_key.encode())
    android = ROOT/'android/amap.properties'
    if android.exists():
        for line in android.read_text(encoding='utf-8-sig').splitlines():
            if line.startswith('AMAP_ANDROID_KEY='):
                secrets.append(line.split('=',1)[1].strip().encode())
    files=sorted(set(source_files()))
    if computer_only:
        desktop_roots = {"启动电脑存储.cmd", "本地部署与开源说明.md", "飞牛OS部署与调试.md", "手动开启Cloudflare隧道.md", "Dockerfile", "compose.yaml", ".env.example", "LICENSE", "THIRD_PARTY_NOTICES.md"}
        files = [p for p in files if (
            p.relative_to(ROOT).parts[0] == 'desktop_server'
            and not p.name.startswith('test_')
            or p.relative_to(ROOT).as_posix() in desktop_roots
            or p.relative_to(ROOT).parts[0] == '交付')]
    for p in files:
        content=p.read_bytes()
        if any(secret in content for secret in secrets):
            raise ValueError('检测到真实凭据，已停止导出：'+str(p.relative_to(ROOT)))
        if re.search(rb'\bsk-[A-Za-z0-9_-]{24,}', content):
            raise ValueError('检测到疑似 API 凭据，已停止导出：'+str(p.relative_to(ROOT)))
        if p.suffix.lower() not in {'.png','.jpg','.jpeg','.jar'} and (
            re.search(rb'^[ \t]*(AMAP_ANDROID_KEY|AMAP_WEB_KEY|AMAP_WEB_SECURITY_CODE)[ \t]*=[ \t]*[0-9a-fA-F]{32}[ \t]*\r?$', content, re.M)
            or re.search(rb'^[ \t]*DEEPSEEK_API_KEY[ \t]*=[ \t]*[A-Za-z0-9_-]{12,}[ \t]*\r?$', content, re.M)
        ):
            raise ValueError('检测到疑似地图或 AI 密钥配置，已停止导出：'+str(p.relative_to(ROOT)))
    output.parent.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(output,'w',zipfile.ZIP_DEFLATED) as archive:
        for p in files:
            archive.write(p,p.relative_to(ROOT).as_posix())
    return {'files':len(files),'bytes':output.stat().st_size,'sha256':hashlib.sha256(output.read_bytes()).hexdigest().upper()}


if __name__ == '__main__':
    import sys
    sys.path.insert(0,str(ROOT))
    computer_only = '--computer' in sys.argv
    name = '迹忆-'+('电脑存储-' if computer_only else '开源准备-')+project_version()+'.zip'
    print(export(ROOT/'交付'/name, computer_only=computer_only))

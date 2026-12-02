"""Private, bounded media staging for single-process resumable uploads."""
from __future__ import annotations

import asyncio
import hashlib
import os
from pathlib import Path
import re
import secrets
import shutil
import time

from fastapi import HTTPException


CHUNK_SIZE = 2 * 1024 * 1024
LIFETIME = 7 * 86400
MIN_FREE = 1024**3
IDENTIFIER = re.compile(r"^[A-Za-z0-9_-]{16,64}$")
SHA256 = re.compile(r"^[a-f0-9]{64}$")


def file_hash(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


class ResumableUploads:
    def __init__(self, store, save_photo, transcode_video, *, max_media, quota):
        self.store = store
        self.directory = store.directory / "uploads"
        self.directory.mkdir(exist_ok=True)
        self.save_photo = save_photo
        self.transcode_video = transcode_video
        self.max_media = max_media
        self.quota = quota
        self.locks = {}
        self.cleanup()

    def path(self, identifier):
        if not isinstance(identifier, str) or not IDENTIFIER.fullmatch(identifier):
            raise HTTPException(404, "上传任务不存在或已过期。")
        return self.directory / (identifier + ".part")

    def cleanup(self):
        with self.store.lock, self.store.db:
            for row in self.store.all("SELECT id FROM media_uploads WHERE expires<? LIMIT 500", (time.time(),)):
                if IDENTIFIER.fullmatch(row["id"]):
                    (self.directory / (row["id"] + ".part")).unlink(missing_ok=True)
                self.store.db.execute("DELETE FROM media_uploads WHERE id=?", (row["id"],))
                self.locks.pop(row["id"], None)

    def row(self, identifier, owner):
        self.path(identifier)
        row = self.store.one("SELECT * FROM media_uploads WHERE id=? AND owner=? AND expires>?",
                             (identifier, owner, time.time()))
        if row is None:
            raise HTTPException(404, "上传任务不存在或已过期。")
        return row

    def lock(self, identifier):
        return self.locks.setdefault(identifier, asyncio.Lock())

    def deduplicated(self, row):
        return self.store.one("SELECT id FROM media WHERE owner=? AND kind=? AND bytes=? AND hash=?",
                              (row["owner"], row["kind"], row["size"], row["sha256"]))

    def descriptor(self, row):
        return {"id": row["id"], "kind": row["kind"], "size": row["size"], "sha256": row["sha256"],
                "offset": row["offset"], "chunkSize": CHUNK_SIZE, "expires": row["expires"],
                "status": "complete" if row["media_id"] else "uploading", "mediaId": row["media_id"]}

    def synchronize(self, row):
        """DB offset is the committed prefix; discard an uncommitted tail after a crash."""
        existing = self.deduplicated(row)
        if existing:
            self.store.write("UPDATE media_uploads SET media_id=?,offset=size WHERE id=?", (existing["id"], row["id"]))
            self.path(row["id"]).unlink(missing_ok=True)
        elif row["media_id"]:
            raise HTTPException(404, "已完成的素材暂时不可用。")
        else:
            path = self.path(row["id"])
            if not path.exists() or path.stat().st_size < row["offset"]:
                path.write_bytes(b"")
                self.store.write("UPDATE media_uploads SET offset=0 WHERE id=?", (row["id"],))
            elif path.stat().st_size > row["offset"]:
                with path.open("r+b") as output:
                    output.truncate(row["offset"])
        return self.row(row["id"], row["owner"])

    def capacity(self, owner, size, excluding=None):
        used = self.store.one("SELECT COALESCE(SUM(bytes),0) n FROM media WHERE owner=?", (owner,))["n"]
        reserved = self.store.one("SELECT COALESCE(SUM(size),0) n FROM media_uploads WHERE owner=? AND media_id IS NULL AND expires>? AND id!=?",
                                  (owner, time.time(), excluding or ""))["n"]
        if used + reserved + size > self.quota:
            raise HTTPException(413, "此账号的素材和待上传任务已达到 10 GB 测试容量。")
        if shutil.disk_usage(self.store.directory).free < MIN_FREE + size:
            raise HTTPException(507, "电脑剩余空间不足，请先整理磁盘后重试。")

    async def initialize(self, owner, value):
        kind, size, hashed = value.get("kind"), value.get("size"), value.get("sha256")
        if kind not in ("photo", "video") or isinstance(size, bool) or not isinstance(size, int) or not 0 < size <= self.max_media:
            raise ValueError("上传类型或文件大小不正确，单个素材最多 250 MB。")
        if kind == "photo" and size > 25 * 1024 * 1024:
            raise ValueError("单张照片最多 25 MB。")
        if not isinstance(hashed, str) or not SHA256.fullmatch(hashed):
            raise ValueError("文件校验信息不正确。")
        self.cleanup()
        with self.store.lock, self.store.db:
            existing = self.store.one("SELECT * FROM media_uploads WHERE owner=? AND kind=? AND size=? AND sha256=?",
                                      (owner, kind, size, hashed))
            if existing:
                identifier = existing["id"]
            else:
                duplicate = self.store.one("SELECT id FROM media WHERE owner=? AND kind=? AND bytes=? AND hash=?", (owner, kind, size, hashed))
                if not duplicate:
                    self.capacity(owner, size)
                identifier = secrets.token_urlsafe(18)
                self.store.db.execute("INSERT INTO media_uploads VALUES(?,?,?,?,?,?,?,?)",
                                      (identifier, owner, kind, size, hashed, size if duplicate else 0,
                                       time.time() + LIFETIME, duplicate["id"] if duplicate else None))
        async with self.lock(identifier):
            row = self.synchronize(self.row(identifier, owner))
            self.store.write("UPDATE media_uploads SET expires=? WHERE id=?", (time.time() + LIFETIME, identifier))
            return self.descriptor(self.row(identifier, owner))

    async def status(self, identifier, owner):
        self.row(identifier, owner)
        async with self.lock(identifier):
            return self.descriptor(self.synchronize(self.row(identifier, owner)))

    async def append(self, identifier, owner, offset, content):
        self.row(identifier, owner)
        if isinstance(offset, bool) or not isinstance(offset, int) or offset < 0:
            raise ValueError("上传位置不正确。")
        if not 0 < len(content) <= CHUNK_SIZE:
            raise HTTPException(413, "每次最多上传 2 MB，请重新开始此分片。")
        async with self.lock(identifier):
            row = self.synchronize(self.row(identifier, owner))
            if row["offset"] != offset or row["media_id"]:
                raise HTTPException(409, "上传位置已变化，请查询任务进度后续传。")
            if offset + len(content) > row["size"]:
                raise HTTPException(413, "分片内容超过声明的文件大小。")
            if shutil.disk_usage(self.store.directory).free < MIN_FREE + len(content):
                raise HTTPException(507, "电脑剩余空间不足，请稍后续传。")
            path = self.path(identifier)
            try:
                with path.open("r+b") as output:
                    output.seek(offset)
                    output.write(content)
                    output.flush()
                    os.fsync(output.fileno())
                self.store.write("UPDATE media_uploads SET offset=?,expires=? WHERE id=? AND owner=?",
                                 (offset + len(content), time.time() + LIFETIME, identifier, owner))
            except BaseException:
                with path.open("r+b") as output:
                    output.truncate(offset)
                raise
            return {"offset": offset + len(content)}

    async def complete(self, identifier, owner):
        self.row(identifier, owner)
        async with self.lock(identifier):
            row = self.synchronize(self.row(identifier, owner))
            if row["media_id"]:
                return {"id": row["media_id"], "kind": row["kind"]}
            if row["offset"] != row["size"]:
                raise HTTPException(409, "文件尚未传完，请从已保存的位置继续上传。")
            self.store.write("UPDATE media_uploads SET expires=? WHERE id=?", (time.time() + LIFETIME, identifier))
            path = self.path(identifier)
            hashed = await asyncio.to_thread(file_hash, path)
            if not secrets.compare_digest(hashed, row["sha256"]):
                path.write_bytes(b"")
                self.store.write("UPDATE media_uploads SET offset=0 WHERE id=?", (identifier,))
                raise ValueError("文件校验失败，请重新上传此文件。")
            self.capacity(owner, row["size"], excluding=identifier)
            if row["kind"] == "photo":
                media_id = await asyncio.to_thread(self.save_photo, path.read_bytes(), owner)
            else:
                media_id = await asyncio.to_thread(self.transcode_video, path, owner, hashed)
            self.store.write("UPDATE media_uploads SET media_id=?,offset=size,expires=? WHERE id=? AND owner=?",
                             (media_id, time.time() + LIFETIME, identifier, owner))
            path.unlink(missing_ok=True)
            return {"id": media_id, "kind": row["kind"]}

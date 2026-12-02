"""Local, single-process storage for the small-circle preview."""
from __future__ import annotations

import hashlib
import json
import secrets
import sqlite3
import threading
import time
from pathlib import Path


def digest(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def password_hash(value: str, salt: str | None = None) -> str:
    salt = salt or secrets.token_hex(16)
    return salt + ":" + hashlib.scrypt(value.encode(), salt=bytes.fromhex(salt), n=16384, r=8, p=1).hex()


def password_matches(value: str, stored: str) -> bool:
    return secrets.compare_digest(password_hash(value, stored.split(":")[0]), stored)


class Store:
    def __init__(self, directory: Path):
        self.directory = directory.resolve()
        self.directory.mkdir(parents=True, exist_ok=True)
        (self.directory / "media").mkdir(exist_ok=True)
        self.lock = threading.RLock()
        self.db = sqlite3.connect(self.directory / "jiyi.sqlite3", check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.executescript("""
            PRAGMA journal_mode=WAL;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS users(id TEXT PRIMARY KEY, name TEXT UNIQUE NOT NULL,
                password TEXT NOT NULL, admin INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS sessions(hash TEXT PRIMARY KEY, owner TEXT NOT NULL,
                expires REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS invites(hash TEXT PRIMARY KEY, expires REAL NOT NULL,
                uses INTEGER NOT NULL DEFAULT 1);
            CREATE TABLE IF NOT EXISTS media(id TEXT PRIMARY KEY, owner TEXT NOT NULL,
                filename TEXT NOT NULL, mime TEXT NOT NULL, bytes INTEGER NOT NULL,
                preview TEXT, kind TEXT NOT NULL, hash TEXT);
            CREATE TABLE IF NOT EXISTS records(id TEXT PRIMARY KEY, owner TEXT NOT NULL,
                local_id TEXT NOT NULL, title TEXT NOT NULL, payload TEXT NOT NULL,
                visibility TEXT NOT NULL DEFAULT 'private', updated REAL NOT NULL,
                UNIQUE(owner, local_id));
            CREATE TABLE IF NOT EXISTS shares(id TEXT PRIMARY KEY, owner TEXT NOT NULL,
                title TEXT NOT NULL, payload TEXT NOT NULL, expires REAL NOT NULL,
                created REAL NOT NULL, created_by TEXT);
            CREATE TABLE IF NOT EXISTS discoveries(id TEXT PRIMARY KEY, owner TEXT NOT NULL,
                record_id TEXT NOT NULL, title TEXT NOT NULL, payload TEXT NOT NULL,
                published REAL NOT NULL, UNIQUE(owner,record_id));
            CREATE TABLE IF NOT EXISTS media_uploads(id TEXT PRIMARY KEY, owner TEXT NOT NULL,
                kind TEXT NOT NULL, size INTEGER NOT NULL, sha256 TEXT NOT NULL,
                offset INTEGER NOT NULL DEFAULT 0, expires REAL NOT NULL, media_id TEXT,
                UNIQUE(owner,kind,size,sha256));
        """)
        if "hash" not in {r[1] for r in self.db.execute("PRAGMA table_info(media)")}:
            self.db.execute("ALTER TABLE media ADD COLUMN hash TEXT")
        if "disabled" not in {r[1] for r in self.db.execute("PRAGMA table_info(users)")}:
            self.db.execute("ALTER TABLE users ADD COLUMN disabled INTEGER NOT NULL DEFAULT 0")
        if "created_by" not in {r[1] for r in self.db.execute("PRAGMA table_info(shares)")}:
            self.db.execute("ALTER TABLE shares ADD COLUMN created_by TEXT")
            self.db.execute("UPDATE shares SET created_by=owner WHERE created_by IS NULL")
        discovery_columns = {r[1] for r in self.db.execute("PRAGMA table_info(discoveries)")}
        for name, definition in (("revision", "INTEGER NOT NULL DEFAULT 1"), ("source_digest", "TEXT"), ("source_marker", "TEXT"), ("selection", "TEXT")):
            if name not in discovery_columns:
                self.db.execute("ALTER TABLE discoveries ADD COLUMN " + name + " " + definition)
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS discovery_history(discovery_id TEXT NOT NULL, revision INTEGER NOT NULL,
                created REAL NOT NULL, note TEXT NOT NULL, PRIMARY KEY(discovery_id, revision));
            CREATE TABLE IF NOT EXISTS comments(id TEXT PRIMARY KEY, discovery_id TEXT NOT NULL,
                owner TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS comments_discovery ON comments(discovery_id,created);
            CREATE TABLE IF NOT EXISTS ai_requests(owner TEXT NOT NULL, created REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS favorites(owner TEXT NOT NULL,route_key TEXT NOT NULL,
                kind TEXT NOT NULL,title TEXT NOT NULL,author TEXT NOT NULL DEFAULT '',created REAL NOT NULL,
                PRIMARY KEY(owner,route_key));
        """)
        comment_columns={r[1] for r in self.db.execute('PRAGMA table_info(comments)')}
        for name,definition in (('parent_id','TEXT'),('deleted','INTEGER NOT NULL DEFAULT 0')):
            if name not in comment_columns: self.db.execute('ALTER TABLE comments ADD COLUMN '+name+' '+definition)
        self.db.execute("CREATE TABLE IF NOT EXISTS service_metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL)")
        self.db.execute("INSERT OR IGNORE INTO service_metadata VALUES('instance_id',?)", (secrets.token_hex(4).upper(),))
        self.instance_id = self.db.execute("SELECT value FROM service_metadata WHERE key='instance_id'").fetchone()[0]
        self.db.commit()
        if self.one("SELECT id FROM users LIMIT 1") is None:
            code_file = self.directory / "首次设置码.txt"
            if not code_file.exists():
                code_file.write_text(secrets.token_urlsafe(24), encoding="utf-8")

    def one(self, sql: str, args=()):
        with self.lock:
            return self.db.execute(sql, args).fetchone()

    def all(self, sql: str, args=()):
        with self.lock:
            return self.db.execute(sql, args).fetchall()

    def write(self, sql: str, args=()):
        with self.lock, self.db:
            return self.db.execute(sql, args)

    def session(self, owner: str) -> str:
        token = secrets.token_urlsafe(32)
        self.write("INSERT INTO sessions VALUES(?,?,?)", (digest(token), owner, time.time() + 30 * 86400))
        return token

    def cleanup_expired(self):
        now = time.time()
        with self.lock, self.db:
            # Keep recently expired sessions so clients can prove previousSessionMatched on re-login.
            self.db.execute("DELETE FROM sessions WHERE expires<=?", (now - 90 * 86400,))
            self.db.execute("DELETE FROM shares WHERE expires<=?", (now,))
            # Keep recently expired invites for clear "expired" feedback.
            self.db.execute("DELETE FROM invites WHERE expires<=?", (now - 30 * 86400,))

    def save_record(self, owner: str, payload: dict) -> str:
        record_id = secrets.token_urlsafe(18)
        with self.lock, self.db:
            existing = self.db.execute("SELECT id FROM records WHERE owner=? AND local_id=?", (owner, payload["id"])).fetchone()
            if existing:
                record_id = existing["id"]
            self.db.execute("""INSERT INTO records(id,owner,local_id,title,payload,updated) VALUES(?,?,?,?,?,?)
                ON CONFLICT(owner,local_id) DO UPDATE SET title=excluded.title,payload=excluded.payload,updated=excluded.updated,visibility='private'""",
                (record_id, owner, payload["id"], payload["title"], json.dumps(payload, ensure_ascii=False), time.time()))
        return record_id

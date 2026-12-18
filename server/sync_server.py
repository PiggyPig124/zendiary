"""Private, single-workspace ZenDiary sync service. Python 3.12+, no packages.

Every accepted change and every rejected conflict is retained in SQLite.
The HTTP service never reads client settings, AI credentials, or file contents.
"""
import argparse
import copy
import hashlib
import hmac
import json
import os
from pathlib import Path
import signal
import socket
import sqlite3
import ssl
import threading
import time
from contextlib import contextmanager, closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BOXES = {"todo_box_v2", "diary_box_v2", "note_box_v2", "reminder_rule_box_v2"}
MISSING = object()
MAX_BODY = 8 * 1024 * 1024
MAX_RECORD = 2 * 1024 * 1024


def encode(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)


def merge(base, local, remote, path=""):
    """Three-way field merge. Arrays and completion state are indivisible."""
    if local == remote:
        return copy.deepcopy(local), []
    if local == base:
        return copy.deepcopy(remote), []
    if remote == base:
        return copy.deepcopy(local), []
    if not all(isinstance(value, dict) for value in (base, local, remote)):
        return local, [path or "record"]
    result, conflicts = {}, []
    keys = set(base) | set(local) | set(remote)
    if not path and keys & {"isCompleted", "completedAt", "isArchived"}:
        status = {"isCompleted", "completedAt", "isArchived"}
        def state(value):
            return {key: value[key] for key in status if key in value}
        # Treat the whole status group atomically, rather than recursively
        # combining a completion timestamp with a different completion flag.
        b, l, r = state(base), state(local), state(remote)
        if l == r or r == b:
            result.update(l)
        elif l == b:
            result.update(r)
        else:
            result.update(l)
            conflicts.append("completion")
        keys -= status
    for key in sorted(keys):
        b, l, r = base.get(key, MISSING), local.get(key, MISSING), remote.get(key, MISSING)
        field = f"{path}.{key}" if path else key
        if l == r or r == b:
            value, failures = l, []
        elif l == b:
            value, failures = r, []
        elif MISSING in (b, l, r):
            value, failures = l, [field]
        else:
            value, failures = merge(b, l, r, field)
        conflicts.extend(failures)
        if value is not MISSING:
            result[key] = value
    return result, conflicts


class Store:
    def __init__(self, path):
        self.path = str(path)
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS history (
                    revision INTEGER PRIMARY KEY AUTOINCREMENT,
                    box TEXT NOT NULL, id TEXT NOT NULL, data TEXT,
                    device TEXT NOT NULL, created REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS records (
                    box TEXT NOT NULL, id TEXT NOT NULL, data TEXT,
                    revision INTEGER NOT NULL, PRIMARY KEY(box,id));
                CREATE INDEX IF NOT EXISTS records_revision ON records(revision);
                CREATE TABLE IF NOT EXISTS operations (
                    op_id TEXT PRIMARY KEY, device TEXT NOT NULL,
                    digest TEXT NOT NULL, result TEXT NOT NULL, created REAL NOT NULL);
            """)
        os.chmod(self.path, 0o600)

    @contextmanager
    def connect(self):
        db = sqlite3.connect(self.path, timeout=10)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("PRAGMA synchronous=FULL")
        try:
            with db:
                yield db
        finally:
            db.close()

    @staticmethod
    def record(row, box=None, id=None):
        if row is None:
            return {"box": box, "id": id, "revision": 0, "data": None}
        return {"box": row["box"], "id": row["id"], "revision": row["revision"],
                "data": json.loads(row["data"]) if row["data"] is not None else None}

    def sync(self, payload):
        device, cursor = payload.get("device"), payload.get("cursor", 0)
        changes = payload.get("changes", [])
        if not isinstance(device, str) or not 1 <= len(device) <= 100:
            raise ValueError("invalid device")
        if type(cursor) is not int or cursor < 0 or not isinstance(changes, list) or len(changes) > 100:
            raise ValueError("invalid cursor or batch")
        with self.connect() as db:
            db.execute("BEGIN IMMEDIATE")
            head = db.execute("SELECT COALESCE(MAX(revision),0) FROM history").fetchone()[0]
            if cursor > head:
                # A restored older server must never silently strand clients
                # behind a cursor that the restored database cannot reach.
                return {"resetRequired": True, "cursor": head, "acks": [], "records": []}
            acks = []
            for change in changes:
                box, id = change.get("box"), change.get("id")
                op_id, base_revision = change.get("opId"), change.get("baseRevision")
                data = change.get("data")
                if box not in BOXES or not isinstance(id, str) or not 1 <= len(id) <= 250:
                    raise ValueError("invalid record")
                if not isinstance(op_id, str) or not 1 <= len(op_id) <= 100 or type(base_revision) is not int or base_revision < 0:
                    raise ValueError("invalid operation")
                if data is not None and (not isinstance(data, dict) or data.get("id", id) != id):
                    raise ValueError("invalid record data")
                serialized = encode(data) if data is not None else None
                if serialized is not None and len(serialized.encode()) > MAX_RECORD:
                    raise ValueError("record exceeds 2 MiB")
                digest = hashlib.sha256(encode(change).encode()).hexdigest()
                old_op = db.execute("SELECT * FROM operations WHERE op_id=?", (op_id,)).fetchone()
                if old_op is not None:
                    if old_op["device"] != device or old_op["digest"] != digest:
                        raise ValueError("operation id reused with different content")
                    acks.append(json.loads(old_op["result"]))
                    continue
                current = self.record(db.execute("SELECT * FROM records WHERE box=? AND id=?", (box, id)).fetchone(), box, id)
                if data == current["data"]:
                    result = {"opId": op_id, "status": "ok", "record": current}
                else:
                    conflicts = []
                    merged = data
                    if base_revision != current["revision"]:
                        base_row = db.execute("SELECT * FROM history WHERE revision=? AND box=? AND id=?", (base_revision, box, id)).fetchone()
                        if base_revision == 0 or base_row is None:
                            conflicts = ["record"]
                        else:
                            base = json.loads(base_row["data"]) if base_row["data"] is not None else None
                            merged, conflicts = merge(base, data, current["data"])
                    if conflicts:
                        result = {"opId": op_id, "status": "conflict", "fields": conflicts,
                                  "local": data, "record": current}
                    else:
                        text = encode(merged) if merged is not None else None
                        revision = db.execute("INSERT INTO history(box,id,data,device,created) VALUES(?,?,?,?,?)",
                                              (box, id, text, device, time.time())).lastrowid
                        db.execute("INSERT INTO records VALUES(?,?,?,?) ON CONFLICT(box,id) DO UPDATE SET data=excluded.data,revision=excluded.revision",
                                   (box, id, text, revision))
                        result = {"opId": op_id, "status": "ok", "record": {"box": box, "id": id, "data": merged, "revision": revision}}
                db.execute("INSERT INTO operations VALUES(?,?,?,?,?)", (op_id, device, digest, encode(result), time.time()))
                acks.append(result)
            rows = db.execute("SELECT * FROM records WHERE revision>? ORDER BY revision LIMIT 300", (cursor,)).fetchall()
            head = db.execute("SELECT COALESCE(MAX(revision),0) FROM history").fetchone()[0]
            next_cursor = rows[-1]["revision"] if rows else head
            return {"protocol": 1, "cursor": next_cursor, "hasMore": next_cursor < head,
                    "acks": acks, "records": [self.record(row) for row in rows]}

    def backup(self, directory):
        directory = Path(directory)
        directory.mkdir(parents=True, exist_ok=True)
        target = directory / (time.strftime("sync-%Y%m%d-%H%M%S") + ".sqlite3")
        with self.connect() as source, closing(sqlite3.connect(target)) as destination:
            source.backup(destination)
        os.chmod(target, 0o600)
        for old in sorted(directory.glob("sync-*.sqlite3"))[:-14]:
            old.unlink()
        return target


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 8

    def __init__(self, address, store, config):
        self.store, self.config = store, config
        self.slots = threading.BoundedSemaphore(8)
        super().__init__(address, Handler)

    def get_request(self):
        connection, address = super().get_request()
        connection.settimeout(12)
        try:
            return self.tls.wrap_socket(connection, server_side=True), address
        except (ssl.SSLError, OSError):
            connection.close()
            raise

    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            self.slots.release()


class Handler(BaseHTTPRequestHandler):
    server_version = "ZenDiarySync/1"
    sys_version = ""

    def log_message(self, *_):
        pass  # Never log tokens, record bodies, or private titles.

    def send(self, status, body):
        content = encode(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(content)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(content)

    def do_GET(self):
        if self.path == "/health":
            self.send(200, {"service": "zendiary-sync", "protocol": 1})
        else:
            self.send(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/v1/sync":
            self.send(404, {"error": "not found"})
            return
        supplied = self.headers.get("Authorization", "")
        digest = hashlib.sha256(supplied.removeprefix("Bearer ").encode()).hexdigest()
        if not supplied.startswith("Bearer ") or not hmac.compare_digest(digest, self.server.config["token_sha256"]):
            self.send(401, {"error": "unauthorized"})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= MAX_BODY or self.headers.get("Transfer-Encoding"):
                self.send(413, {"error": "invalid request size"})
                return
            payload = json.loads(self.rfile.read(size), parse_constant=lambda _: (_ for _ in ()).throw(ValueError("nonfinite number")))
            if not isinstance(payload, dict):
                raise ValueError("invalid payload")
            self.send(200, self.server.store.sync(payload))
        except (ValueError, TypeError, KeyError, AttributeError) as error:
            self.send(400, {"error": str(error)[:160]})
        except sqlite3.Error:
            self.send(503, {"error": "storage unavailable; retry later"})


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", required=True)
    parser.add_argument("--backup", action="store_true")
    args = parser.parse_args()
    config = json.loads(Path(args.config).read_text())
    store = Store(config["database"])
    if args.backup:
        print(store.backup(config["backups"]))
        return
    store.backup(config["backups"])
    server = Server((config.get("host", "0.0.0.0"), config.get("port", 18443)), store, config)
    server.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    server.tls.minimum_version = ssl.TLSVersion.TLSv1_2
    server.tls.load_cert_chain(config["certificate"], config["private_key"])
    signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=server.shutdown, daemon=True).start())
    print("ZenDiary sync ready", flush=True)
    server.serve_forever(poll_interval=0.5)
    server.server_close()


if __name__ == "__main__":
    main()

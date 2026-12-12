"""Local reference implementation of the v1 passphrase hint vault."""

import argparse
import base64
from contextlib import closing, contextmanager
from hashlib import sha256
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import sqlite3
import sys


DEFAULT_DB = Path(__file__).resolve().with_name("hint.db")
MAX_BOX = 4096
MAX_REQUEST = 64 * 1024  # Allow room for JSON escaping while bounding HTTP reads.
LOCKER_PATH = re.compile(r"/v1/lockers/([0-9a-f]{64})")
BEARER = re.compile(r"Bearer ([0-9a-fA-F]{64})")


class SQLiteStore:
    def __init__(self, db=DEFAULT_DB):
        self.db = db
        with self._connection() as conn:
            conn.execute("""
                CREATE TABLE IF NOT EXISTS lockers (
                    id TEXT PRIMARY KEY, box BLOB NOT NULL,
                    token_hash TEXT NOT NULL, etag TEXT NOT NULL
                )
            """)

    @contextmanager
    def _connection(self, write=False):
        with closing(sqlite3.connect(self.db, isolation_level=None)) as conn, conn:
            if write:
                conn.execute("BEGIN IMMEDIATE")
            yield conn

    def read(self, locker_id):
        with self._connection() as conn:
            return conn.execute(
                "SELECT box, etag FROM lockers WHERE id = ?", (locker_id,)
            ).fetchone()

    def create(self, locker_id, box, token_hash, etag):
        with self._connection(write=True) as conn:
            if conn.execute("SELECT 1 FROM lockers WHERE id = ?", (locker_id,)).fetchone():
                return 409
            conn.execute(
                "INSERT INTO lockers (id, box, token_hash, etag) VALUES (?, ?, ?, ?)",
                (locker_id, box, token_hash, etag),
            )
            return 201

    @staticmethod
    def _authorize(conn, locker_id, token_hash, expected=None):
        row = conn.execute(
            "SELECT token_hash, etag FROM lockers WHERE id = ?", (locker_id,)
        ).fetchone()
        if row is None:
            return 404
        if not hmac.compare_digest(row[0], token_hash):
            return 403
        if expected is not None and row[1] != expected:
            return 412
        return None

    def update(self, locker_id, box, token_hash, etag, expected):
        with self._connection(write=True) as conn:
            error = self._authorize(conn, locker_id, token_hash, expected)
            if error:
                return error
            conn.execute(
                "UPDATE lockers SET box = ?, etag = ? WHERE id = ?", (box, etag, locker_id)
            )
            return 200

    def delete(self, locker_id, token_hash):
        with self._connection(write=True) as conn:
            error = self._authorize(conn, locker_id, token_hash)
            if error:
                return error
            conn.execute("DELETE FROM lockers WHERE id = ?", (locker_id,))
            return 204


def _response(status, **data):
    headers = {"Cache-Control": "no-store"}
    if status == 404:
        data = {"absent": True}
    if not data:
        return status, headers, b""
    headers["Content-Type"] = "application/json"
    return status, headers, json.dumps(data).encode()


def _reject_constant(value):
    # json.loads otherwise accepts NaN and Infinity outside the JSON grammar.
    raise ValueError("invalid JSON constant")


def _decode_box(body_bytes):
    payload = json.loads(body_bytes.decode("utf-8"), parse_constant=_reject_constant)
    if not isinstance(payload, dict) or not isinstance(payload.get("box"), str):
        raise ValueError("missing box")
    encoded = payload["box"]
    box = base64.b64decode(encoded, validate=True)
    # Older Python versions accept excess padding even with validate=True.
    if not box or len(encoded) != 4 * ((len(box) + 2) // 3):
        raise ValueError("empty box or invalid padding")
    return box


def handle(method, path, headers, body_bytes, store):
    if method not in ("GET", "PUT", "DELETE"):
        return _response(405)
    match = LOCKER_PATH.fullmatch(path)
    if not match:
        return _response(400)
    locker_id = match[1]

    try:
        if method == "GET":
            row = store.read(locker_id)
            if row is None:
                return _response(404)
            box, etag = row
            return _response(200, box=base64.b64encode(box).decode("ascii"), etag=etag)

        fields = {}
        for name, value in headers.items():
            name = name.lower()
            if name in ("authorization", "if-match", "if-none-match"):
                if name in fields:
                    return _response(400)
                fields[name] = value
        auth = BEARER.fullmatch(fields.get("authorization", ""))
        if not auth:
            return _response(400)
        token_hash = sha256(bytes.fromhex(auth[1])).hexdigest()
        if method == "DELETE":
            return _response(store.delete(locker_id, token_hash))

        expected = fields.get("if-match")
        if "if-none-match" in fields:
            if fields["if-none-match"] != "*" or expected is not None:
                return _response(400)
        elif expected and re.fullmatch(r'"[0-9a-f]{64}"', expected):
            expected = expected[1:-1]
        else:
            return _response(400)

        try:
            box = _decode_box(body_bytes)
        except (ValueError, RecursionError):
            return _response(400)
        if len(box) > MAX_BOX:
            return _response(413)

        etag = sha256(box).hexdigest()
        if expected is None:
            status = store.create(locker_id, box, token_hash, etag)
        else:
            status = store.update(locker_id, box, token_hash, etag, expected)
        if status in (200, 201):
            return _response(status, etag=etag)
        return _response(status)
    except sqlite3.Error:
        return _response(500)


class RequestHandler(BaseHTTPRequestHandler):
    timeout = 10

    def log_request(self, code="-", size="-"):
        self.log_message("%s %s", self.command, code)

    def log_message(self, format, *args):
        # Never interpolate the default request line or parser diagnostics.
        if format == "%s %s":
            method, status = args
            if not re.fullmatch(r"[A-Z]{1,16}", method or ""):
                method = "OTHER"
            print(method, status, file=sys.stderr)

    def send_error(self, code, message=None, explain=None):
        # BaseHTTPRequestHandler otherwise sends HTML and returns 501 for
        # methods without a do_* handler.
        self._send(*_response(405 if code == 501 else code))

    def _send(self, status, headers, body):
        self.send_response(status)
        for name, value in headers.items():
            self.send_header(name, value)
        if status != 204:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _dispatch(self):
        body = b""
        if self.command == "PUT":
            lengths = self.headers.get_all("Content-Length", [])
            if (
                len(lengths) != 1
                or "Transfer-Encoding" in self.headers
                or not re.fullmatch(r"[0-9]+", lengths[0])
            ):
                return self.send_error(400)
            if len(lengths[0]) > 10 or int(lengths[0]) > MAX_REQUEST:
                return self.send_error(413)
            length = int(lengths[0])
            body = self.rfile.read(length)
            if len(body) != length:
                return self.send_error(400)
        self._send(*handle(self.command, self.path, self.headers, body, self.server.store))

    do_GET = do_PUT = do_DELETE = _dispatch


class HintServer(ThreadingHTTPServer):
    request_queue_size = 32

    def __init__(self, address, db=DEFAULT_DB):
        self.store = SQLiteStore(db)
        super().__init__(address, RequestHandler)

    def handle_error(self, request, client_address):
        # The default traceback includes the client's address.
        pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--db", default=DEFAULT_DB, metavar="FILE")
    args = parser.parse_args()
    if args.db in ("", ":memory:"):
        parser.error("--db requires a SQLite file path")
    with HintServer((args.host, args.port), args.db) as server:
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass

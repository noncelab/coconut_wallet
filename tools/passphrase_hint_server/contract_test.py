"""Exercise the v1 locker contract against a local or remote provider."""

import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import secrets
import sys
import tempfile
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener


def encoded(box):
    return base64.b64encode(box).decode("ascii")


def body(box):
    return json.dumps({"box": encoded(box)}).encode()


def digest(box):
    return sha256(box).hexdigest()


def bearer(token):
    return {"Authorization": "Bearer " + token}


def if_match(box):
    return {"If-Match": f'"{digest(box)}"'}


CREATE = {"If-None-Match": "*"}
ABSENT = (404, {"absent": True})
FIRST = b"\x00\xfffirst"
SECOND = b"\x01\xfesecond"


class NoRedirect(HTTPRedirectHandler):
    """The app never follows redirects, so a provider must answer at the given address."""

    def redirect_request(self, *args):
        return None


OPEN = build_opener(NoRedirect).open


class ContractTest(unittest.TestCase):
    base = None
    direct = False

    @classmethod
    def setUpClass(cls):
        if cls.base:
            return
        import server

        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        db = Path(directory.name) / "hint.db"
        if cls.direct:
            cls.store = server.SQLiteStore(db)
            return
        httpd = server.HintServer(("127.0.0.1", 0), db)
        cls.addClassCleanup(httpd.server_close)
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        cls.addClassCleanup(thread.join)
        cls.addClassCleanup(httpd.shutdown)
        cls.base = f"http://127.0.0.1:{httpd.server_port}"

    def setUp(self):
        self.locker_id = secrets.token_hex(32)
        self.token = secrets.token_hex(32)
        self.auth = bearer(self.token)
        self.addCleanup(self.cleanup_locker)

    def cleanup_locker(self):
        status, _ = self.request("DELETE", self.auth)
        self.assertIn(status, (204, 404))

    def request(self, method, headers=None, data=None, locker_id=None):
        path = "/v1/lockers/" + (self.locker_id if locker_id is None else locker_id)
        headers = dict(headers or {})
        if data is not None:
            headers["Content-Type"] = "application/json"
        if self.direct:
            import server

            status, fields, raw = server.handle(method, path, headers, data or b"", self.store)
        else:
            request = Request(self.base + path, data=data, headers=headers, method=method)
            try:
                response = OPEN(request, timeout=10)
            except HTTPError as error:
                response = error
            with response:
                status, fields, raw = response.status, response.headers, response.read()
        directives = fields.get("Cache-Control", "").lower().split(",")
        self.assertIn("no-store", [item.strip() for item in directives])
        if status in (200, 201, 404):
            content_type = fields.get("Content-Type", "").split(";")[0].lower()
            self.assertEqual(content_type, "application/json")
            payload = json.loads(raw)
            if status == 404:
                self.assertIs(payload["absent"], True)
            return status, payload
        return status, None

    def put(self, box, condition=CREATE, auth=None):
        headers = self.auth if auth is None else auth
        return self.request("PUT", {**headers, **condition}, body(box))

    def assert_read(self, box):
        self.assertEqual(self.request("GET"), (200, {"box": encoded(box), "etag": digest(box)}))

    def test_read_after_write_on_create_and_update(self):
        self.assertEqual(self.put(FIRST), (201, {"etag": digest(FIRST)}))
        self.assert_read(FIRST)
        match = if_match(FIRST)
        self.assertEqual(self.put(SECOND, match), (200, {"etag": digest(SECOND)}))
        self.assert_read(SECOND)
        self.assertEqual(self.put(FIRST, match), (412, None))
        wrong = bearer(secrets.token_hex(32))
        self.assertEqual(self.put(FIRST, if_match(SECOND), wrong), (403, None))
        self.assertEqual(self.request("DELETE", wrong), (403, None))
        self.assert_read(SECOND)
        self.assertEqual(self.request("DELETE", self.auth), (204, None))
        self.assertEqual(self.request("GET"), ABSENT)

    def test_create_conflict(self):
        self.assertEqual(self.put(FIRST)[0], 201)
        self.assertEqual(self.put(SECOND), (409, None))
        self.assertEqual(self.put(SECOND, auth=bearer(secrets.token_hex(32))), (409, None))
        self.assert_read(FIRST)

    def test_missing_locker_marker(self):
        self.assertEqual(self.request("GET"), ABSENT)
        self.assertEqual(self.put(FIRST, if_match(SECOND)), ABSENT)
        self.assertEqual(self.request("DELETE", self.auth), ABSENT)

    def test_bad_id(self):
        invalid = [
            self.locker_id[:-1], self.locker_id + "0",
            "A" + self.locker_id[1:], "g" + self.locker_id[1:],
        ]
        for index, bad in enumerate(invalid):
            with self.subTest(case=index):
                self.assertEqual(self.request("GET", locker_id=bad), (400, None))

    def test_bad_authorization(self):
        invalid = [
            {}, {"Authorization": self.token}, {"Authorization": "Basic " + self.token},
            bearer(self.token[:-1]), bearer(self.token + "0"), bearer("g" + self.token[1:]),
        ]
        self.assertEqual(self.put(FIRST)[0], 201)
        for index, auth in enumerate(invalid):
            with self.subTest(case=index):
                self.assertEqual(self.put(SECOND, auth=auth), (400, None))
                self.assertEqual(self.put(SECOND, if_match(FIRST), auth), (400, None))
                self.assertEqual(self.request("DELETE", auth), (400, None))
        self.assert_read(FIRST)

    def test_bad_conditions(self):
        invalid = [
            {}, {**CREATE, **if_match(FIRST)},
            {"If-None-Match": digest(FIRST)}, {"If-Match": ""},
        ]
        for condition in invalid:
            with self.subTest(condition=condition):
                self.assertEqual(self.put(FIRST, condition), (400, None))
        self.assertEqual(self.request("GET"), ABSENT)

    def test_bad_if_match(self):
        self.assertEqual(self.put(FIRST)[0], 201)
        value = digest(FIRST)
        tag = f'"{value}"'
        invalid = [
            value, tag.upper(), f'"g{value[1:]}"', f'"{value[1:]}"', f'"{value}0"',
            "W/" + tag, "*", f"{tag}, {tag}",
        ]
        for condition in invalid:
            with self.subTest(condition=condition):
                self.assertEqual(self.put(SECOND, {"If-Match": condition}), (400, None))
        self.assert_read(FIRST)

    def test_bad_body(self):
        invalid = [
            b"", b"{", b"\xff", b"[]", b"{}", b'{"box":null}', b'{"box":42}',
            b'{"box":"AQ==","extra":NaN}', b'{"box":"AQ==!"}', b'{"box":"A Q=="}',
            b'{"box":"YWJj="}', b'{"box":"AQ"}', body(b""),
        ]
        for index, data in enumerate(invalid):
            with self.subTest(case=index):
                self.assertEqual(self.request("PUT", {**self.auth, **CREATE}, data), (400, None))
        self.assertEqual(self.request("GET"), ABSENT)

    def test_size_limit(self):
        box = secrets.token_bytes(4096)
        self.assertEqual(self.put(box + b"x"), (413, None))
        self.assertEqual(self.put(box), (201, {"etag": digest(box)}))
        self.assertEqual(self.put(box + b"x", if_match(box)), (413, None))
        self.assert_read(box)

    def race(self, condition, success, conflict):
        barrier = threading.Barrier(8, timeout=10)
        boxes = [bytes([i]) + SECOND for i in range(8)]

        def attempt(box):
            barrier.wait()
            return self.put(box, condition)

        with ThreadPoolExecutor(max_workers=8) as pool:
            results = list(pool.map(attempt, boxes))
        statuses = [status for status, _ in results]
        self.assertCountEqual(statuses, [success] + [conflict] * 7)
        winner = statuses.index(success)
        self.assertEqual(results[winner][1], {"etag": digest(boxes[winner])})
        self.assert_read(boxes[winner])

    def test_concurrent_create(self):
        self.race(CREATE, 201, 409)

    def test_concurrent_update(self):
        self.assertEqual(self.put(FIRST)[0], 201)
        self.race(if_match(FIRST), 200, 412)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--base", help="provider base URL")
    target.add_argument("--direct", action="store_true", help="call the handler without sockets")
    args, remaining = parser.parse_known_args()
    ContractTest.base = args.base.rstrip("/") if args.base else None
    ContractTest.direct = args.direct
    unittest.main(argv=[sys.argv[0], *remaining])

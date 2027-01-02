"""Keeps one locked copy of someone's Lindero workspaces and tells their devices when it changes.

It can't read what it keeps: the devices lock it with a key that never comes here. Only Python's own library is used.
"""
import base64, hashlib, json, os, re, signal, socketserver, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(os.environ.get("LINDERO_DATA", "/data"))
PORT = int(os.environ.get("LINDERO_PORT", "8790"))
# How many accounts may be made. One person needs one, whatever number of devices they have.
ACCOUNTS = int(os.environ.get("LINDERO_ACCOUNTS", "1"))
LARGEST = 4 * 1024 * 1024
RECENT, DAYS = 30, 30

changed = threading.Condition()


class Account:
    """One folder: doc.json is the newest copy, history/ has older ones."""

    def __init__(self, token):
        # The name is made from the token, so the token itself is never on disk.
        self.folder = ROOT / hashlib.sha256(token.encode()).hexdigest()
        self.file = self.folder / "doc.json"

    def read(self):
        try:
            return json.loads(self.file.read_text())
        except FileNotFoundError:
            return None

    def write(self, old, data):
        new = {"version": (old["version"] if old else 0) + 1, "time": int(time.time()), "data": data}
        history = self.folder / "history"
        history.mkdir(parents=True, exist_ok=True)
        if old:
            self.keep(history, old)
        part = self.folder / "doc.part"
        with open(part, "w") as out:
            json.dump(new, out)
            out.flush()
            os.fsync(out.fileno())
        os.replace(part, self.file)
        return new

    def keep(self, history, old):
        (history / f"recent-{old['version']:010d}.json").write_text(json.dumps(old))
        day = history / time.strftime("day-%Y-%m-%d.json", time.gmtime(old["time"]))
        if not day.exists():
            day.write_text(json.dumps(old))
        for kind, limit in (("recent", RECENT), ("day", DAYS)):
            for extra in sorted(history.glob(kind + "-*.json"))[:-limit]:
                extra.unlink()


def accounts():
    return sum(1 for one in ROOT.iterdir() if (one / "doc.json").exists())


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version, sys_version = "Lindero", ""
    timeout = 70

    def answer(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def account(self):
        """Nothing for a wrong token, with a short wait so nobody gets to guess quickly."""
        kind, _, token = self.headers.get("Authorization", "").partition(" ")
        if kind == "Bearer" and re.fullmatch(r"[A-Za-z0-9_-]{43}", token):
            return Account(token)
        time.sleep(0.5)
        self.close_connection = True
        self.answer(401, {"error": "wrong code"})

    def do_GET(self):
        path, _, query = self.path.partition("?")
        if path == "/health":
            return self.answer(200, {"lindero": 1})
        if path != "/v1/doc":
            return self.answer(404, {"error": "nothing here"})
        account = self.account()
        if not account:
            return
        asked = dict(part.partition("=")[::2] for part in query.split("&"))
        after = int(asked["after"]) if asked.get("after", "").isdigit() else 0
        end = time.monotonic() + min(int(asked["wait"]) if asked.get("wait", "").isdigit() else 0, 50)
        with changed:
            doc = account.read()
            # Version numbers only go up, so a lower one means the data was put back from a backup.
            while (doc["version"] if doc else 0) == after and (left := end - time.monotonic()) > 0:
                changed.wait(left)
                doc = account.read()
        if not doc:
            return self.answer(200, {"version": 0, "data": None, "open": accounts() < ACCOUNTS})
        if doc["version"] == after:
            return self.answer(200, {"version": after})
        self.answer(200, {"version": doc["version"], "data": doc["data"]})

    def do_PUT(self):
        size = self.headers.get("Content-Length", "")
        if self.path != "/v1/doc" or not size.isdigit() or int(size) > LARGEST:
            self.close_connection = True
            return self.answer(413 if size.isdigit() and int(size) > LARGEST else 400, {"error": "not accepted"})
        body = self.rfile.read(int(size))
        account = self.account()
        if not account:
            return
        try:
            sent = json.loads(body)
            based_on, data = sent["basedOn"], sent["data"]
            base64.b64decode(data, validate=True)
            assert isinstance(based_on, int)
        except Exception:
            return self.answer(400, {"error": "not accepted"})
        with changed:
            doc = account.read()
            if doc is None and accounts() >= ACCOUNTS:
                refused = True
            else:
                refused = False
                version = doc["version"] if doc else 0
                if version != based_on:
                    return self.answer(409, {"version": version, "data": doc["data"] if doc else None})
                new = account.write(doc, data)
                changed.notify_all()
        if refused:
            time.sleep(0.5)
            return self.answer(403, {"error": "this server has its account already"})
        self.answer(200, {"version": new["version"]})

    def log_message(self, form, *details):
        pass

    def log_request(self, code="-", size="-"):
        # Who, what and how it went. Never the token. Waiting requests would fill the log.
        if self.command != "GET" or int(code) >= 400:
            print(time.strftime("%Y-%m-%d %H:%M:%S"), self.client_address[0], self.command, self.path.partition("?")[0], int(code), flush=True)


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # The usual way also looks up this computer's name, which can take half a minute and is never used.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "lindero", self.server_address[1]

    def handle_error(self, request, client_address):
        # A device that left while it was waiting isn't worth a word.
        if not isinstance(sys.exc_info()[1], (ConnectionError, TimeoutError)):
            super().handle_error(request, client_address)

    request_queue_size = 32


if __name__ == "__main__":
    ROOT.mkdir(parents=True, exist_ok=True)
    (ROOT / ".writable").write_text("")
    server = Server(("", PORT), Handler)
    signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=server.shutdown).start())
    print(f"Lindero sync on port {PORT}, {accounts()} of {ACCOUNTS} accounts", flush=True)
    server.serve_forever()

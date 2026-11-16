"""The workload: a small HTTP API backed by Postgres. Identical on every setup (Compose, k3s, kubeadm).

GET /         reads one row from Postgres, returns {"version", "host", "value"}
GET /healthz  200 when the database answers and the app is not draining, else 503

SIGTERM: the app starts draining (healthz answers 503, normal requests still served) for DRAIN_SECONDS, then stops
accepting connections, finishes the requests in flight and exits. Standard library plus psycopg only.
"""
import json
import os
import signal
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import psycopg

VERSION = os.environ.get("APP_VERSION", "dev")
PORT = int(os.environ.get("PORT", "8080"))
DRAIN_SECONDS = float(os.environ.get("DRAIN_SECONDS", "0"))
DSN = os.environ.get("DATABASE_URL", "postgresql://bench:bench@db:5432/bench")
HOST = socket.gethostname()

draining = threading.Event()
local = threading.local()


def log(msg):
    print(f"{time.time():.3f} {msg}", flush=True)


def conn():
    c = getattr(local, "c", None)
    if c is None or c.closed:
        c = psycopg.connect(DSN, connect_timeout=2, autocommit=True)
        local.c = c
    return c


def query():
    try:
        return conn().execute("SELECT v FROM kv WHERE k = 'hello'").fetchone()[0]
    except psycopg.Error:
        local.c = None
        raise


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 5  # idle keep-alive connections close after 5 s, so a stopping server never waits on them for long

    def send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if draining.is_set():
            self.send_header("Connection", "close")
            self.close_connection = True
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        try:
            if self.path == "/healthz":
                if draining.is_set() or os.path.exists("/tmp/drain"):  # /tmp/drain: docker-rollout's drain hook
                    return self.send(503, {"status": "draining"})
                query()
                return self.send(200, {"status": "ok", "version": VERSION})
            if self.path == "/":
                return self.send(200, {"version": VERSION, "host": HOST, "value": query()})
            self.send(404, {"error": "not found"})
        except psycopg.Error as e:
            self.send(503, {"error": type(e).__name__})

    def log_message(self, *a):
        pass


def wait_for_db():
    t0 = time.time()
    while True:
        try:
            c = conn()
            c.execute("CREATE TABLE IF NOT EXISTS kv (k text PRIMARY KEY, v text)")
            c.execute("INSERT INTO kv VALUES ('hello', 'world') ON CONFLICT (k) DO NOTHING")
            log(f"db ready after {time.time() - t0:.2f}s")
            return
        except psycopg.Error as e:
            local.c = None
            log(f"waiting for db: {type(e).__name__}")
            time.sleep(0.5)


def main():
    log(f"start version={VERSION} host={HOST}")
    wait_for_db()
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    server.daemon_threads = False
    server.block_on_close = True

    def on_term(signum, frame):
        if draining.is_set():
            return
        draining.set()
        log(f"SIGTERM: draining {DRAIN_SECONDS}s")

        def stop():
            time.sleep(DRAIN_SECONDS)
            server.shutdown()

        threading.Thread(target=stop, daemon=True).start()

    signal.signal(signal.SIGTERM, on_term)
    signal.signal(signal.SIGINT, on_term)
    log(f"listening on {PORT}")
    server.serve_forever()
    server.server_close()
    log("stopped")
    sys.exit(0)


if __name__ == "__main__":
    main()

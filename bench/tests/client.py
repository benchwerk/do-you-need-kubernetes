"""Traffic and probing from x86-vm-c (never from a machine under test). Standard library only.

  python3 client.py probe URL OUT.jsonl --seconds S [--interval 0.1] [--timeout 1]
      one request at a time, every INTERVAL s: used to time recovery (T3, T4)
  python3 client.py load URL OUT.jsonl --seconds S [--rate 50] [--timeout 2]
      open loop: a new request every 1/RATE s whatever happens to earlier ones, no retries (T5, T6)
  python3 client.py wait URL [--seconds 600] [--version v1]
      block until URL answers 200 (from that app version, if given), exit 1 on timeout

Every request is one line: t0 (send, epoch s), t1 (done), code (HTTP status or 0), err (exception name or ""),
ver (app version from the body). A new connection per request (Connection: close), so no request rides on a
connection that the platform has already decided to drop.
"""
import argparse
import http.client
import json
import sys
import threading
import time
from urllib.parse import urlparse


def one(url, timeout):
    u = urlparse(url)
    t0 = time.time()
    code, err, ver = 0, "", ""
    try:
        c = http.client.HTTPConnection(u.hostname, u.port or 80, timeout=timeout)
        c.request("GET", u.path or "/", headers={"Connection": "close"})
        r = c.getresponse()
        body = r.read()
        code = r.status
        if code == 200:
            try:
                ver = json.loads(body).get("version", "")
            except ValueError:
                pass
        c.close()
    except Exception as e:  # noqa: BLE001  every failure is data
        err = type(e).__name__
    return {"t0": round(t0, 4), "t1": round(time.time(), 4), "code": code, "err": err, "ver": ver}


def probe(a):
    end = time.time() + a.seconds
    with open(a.out, "w") as f:
        while time.time() < end:
            t = time.time()
            f.write(json.dumps(one(a.url, a.timeout)) + "\n")
            f.flush()
            time.sleep(max(0.0, a.interval - (time.time() - t)))


def load(a):
    lock = threading.Lock()
    f = open(a.out, "w")
    threads = []

    def worker():
        rec = one(a.url, a.timeout)
        with lock:
            f.write(json.dumps(rec) + "\n")

    start = time.time()
    n = int(a.seconds * a.rate)
    for i in range(n):
        target = start + i / a.rate
        delay = target - time.time()
        if delay > 0:
            time.sleep(delay)
        th = threading.Thread(target=worker, daemon=True)
        th.start()
        threads.append(th)
        if len(threads) > 2000:
            threads = [t for t in threads if t.is_alive()]
    for th in threads:
        th.join()  # every request ends within its own timeout; never close the file under a running worker
    f.close()
    lag = time.time() - start - a.seconds
    print(json.dumps({"sent": n, "end_lag_s": round(lag, 2)}))


def wait(a):
    end = time.time() + a.seconds
    while time.time() < end:
        r = one(a.url, 1)
        if r["code"] == 200 and (not a.version or r["ver"] == a.version):
            return 0
        time.sleep(0.2)
    return 1


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("mode", choices=["probe", "load", "wait"])
    p.add_argument("url")
    p.add_argument("out", nargs="?")
    p.add_argument("--seconds", type=float, default=60)
    p.add_argument("--interval", type=float, default=0.1)
    p.add_argument("--rate", type=float, default=50)
    p.add_argument("--timeout", type=float, default=None)
    p.add_argument("--version", default="")
    a = p.parse_args()
    if a.timeout is None:
        a.timeout = 1.0 if a.mode == "probe" else 2.0
    if a.mode == "probe":
        probe(a)
    elif a.mode == "load":
        load(a)
    else:
        sys.exit(wait(a))

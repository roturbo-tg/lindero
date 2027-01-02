"""python3 Tests/server.py: starts server/server.py and asks it things."""
import base64, json, os, subprocess, sys, tempfile, threading, time, urllib.request, urllib.error
data = tempfile.mkdtemp(); port = 18790
run = lambda: subprocess.Popen([sys.executable, "-I", "-u", "server/server.py"], env={**os.environ, "LINDERO_DATA": data, "LINDERO_PORT": str(port)}, stdout=subprocess.DEVNULL)
server = run()
A, B = "a" * 43, "b" * 43
def ask(method, path, token=A, body=None):
    request = urllib.request.Request(f"http://127.0.0.1:{port}{path}", method=method, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Authorization": f"Bearer {token}"} if token else {})
    try:
        with urllib.request.urlopen(request, timeout=30) as r: return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read())
def wait():
    for _ in range(50):
        try: return ask("GET", "/health", None)
        except urllib.error.URLError: time.sleep(0.1)
failures = 0
def check(ok, what):
    global failures
    if not ok: failures += 1; print("FAILED", what)
text = lambda t: base64.b64encode(t.encode()).decode()
check(wait() == (200, {"lindero": 1}), "health")
check(ask("GET", "/v1/doc", None)[0] == 401 and ask("GET", "/v1/doc", "short")[0] == 401, "needs a token")
check(ask("GET", "/v1/doc") == (200, {"version": 0, "data": None, "open": True}), "empty and open")
check(ask("PUT", "/v1/doc", A, {"basedOn": 0, "data": text("one")}) == (200, {"version": 1}), "first")
check(ask("PUT", "/v1/doc", B, {"basedOn": 0, "data": text("x")})[0] == 403, "no second account")
check(ask("GET", "/v1/doc", B)[1] == {"version": 0, "data": None, "open": False}, "another code sees nothing")
check(ask("PUT", "/v1/doc", A, {"basedOn": 0, "data": text("late")}) == (409, {"version": 1, "data": text("one")}), "late change is refused with the newest")
check(ask("PUT", "/v1/doc", A, {"basedOn": 1, "data": "not base64!"})[0] == 400 and ask("PUT", "/v1/doc", A, {"data": ""})[0] == 400, "nonsense")
got = []
thread = threading.Thread(target=lambda: got.append((ask("GET", "/v1/doc?after=1&wait=20"), time.time()))); thread.start()
time.sleep(1); start = time.time()
ask("PUT", "/v1/doc", A, {"basedOn": 1, "data": text("two")}); thread.join()
check(got[0][0][1] == {"version": 2, "data": text("two")} and got[0][1] - start < 0.5, "waiting devices hear at once")
start = time.time()
check(ask("GET", "/v1/doc?after=2&wait=1")[1] == {"version": 2} and 0.9 < time.time() - start < 2, "waits and gives up")
results = []
threads = [threading.Thread(target=lambda n=n: results.append(ask("PUT", "/v1/doc", A, {"basedOn": 2, "data": text(str(n))})[0])) for n in range(10)]
[t.start() for t in threads]; [t.join() for t in threads]
check(sorted(results) == [200] + [409] * 9, "only one of ten at once")
for n in range(3, 45): ask("PUT", "/v1/doc", A, {"basedOn": n, "data": text(str(n))})
server.terminate(); server.wait(5); server = run(); wait()
check(ask("GET", "/v1/doc")[1]["version"] == 45, "still there after a restart")
folder = [os.path.join(r, f) for r, _, fs in os.walk(data) for f in fs]
check(sum("recent-" in f for f in folder) == 30 and sum("day-" in f for f in folder) == 1, "history has a limit")
check(not any(A in f or A in open(f).read() for f in folder), "the token isn't on disk")
server.terminate()
print("FAILED" if failures else "All server checks passed"); sys.exit(1 if failures else 0)

"""Run against the packaged helper with an isolated home and loopback-only port."""
import http.client
import json
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import tempfile
import time
from urllib.parse import quote


def test(binary, home):
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    secret = secrets.token_hex(24)
    process = subprocess.Popen([str(binary)], cwd=home, stdin=subprocess.PIPE)
    process.stdin.write((json.dumps({"secret": secret, "home": str(home), "port": port}) + "\n").encode())
    process.stdin.flush()

    def call(path, status=200, auth="", method="GET", body=b"", headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        fields = dict(headers or {})
        if auth:
            fields["Authorization"] = "Bearer " + auth
        conn.request(method, path, body, fields)
        response = conn.getresponse()
        data = response.read()
        conn.close()
        assert response.status == status, (path.split("?")[0], response.status, data[:90])
        return json.loads(data) if response.getheader("Content-Type", "").startswith("application/json") else data

    try:
        for _ in range(150):
            if process.poll() is not None:
                raise RuntimeError("Packaged server exited early")
            try:
                assert b"Nestory" in call("/")
                break
            except OSError:
                time.sleep(.1)
        else:
            raise RuntimeError("Startup timeout")
        assert b"connect" in call("/app.js") and b"brand" in call("/style.css")
        call("/", 400, headers={"Host": "untrusted.invalid"})
        call("/state", 401)
        call("/api/v1/health", 403)
        assert call("/api/v1/health", auth=secret)["status"] == "ok"
        code = call("/api/v1/pair/new", auth=secret, method="POST")["code"]
        pair = {"X-Pair-Code": code}
        call("/pair", 403, method="POST", headers={"X-Pair-Code": "wrong"})
        token = call("/pair", method="POST", headers=pair)["token"]
        call("/pair", 403, method="POST", headers=pair)
        call("/api/v1/drop/feed", 403, token)
        call("/api/v1/files/item?path=x", 403, token, "DELETE")
        call("/file?name=..%2Foutside", 400, token, "PUT", b"bad")
        name = quote("一张照片.jpg")
        payload = secrets.token_bytes(1048577)
        for _ in range(2):
            call("/file?name=" + name, auth=token, method="PUT", body=payload)
        (home / "Shared" / "link").symlink_to(home / "transfers.json")
        state = call("/state", auth=token)
        assert len(state["files"]) == 2
        url = call("/ticket?name=" + name, auth=token, method="POST")["url"]
        assert call(url) == payload
        call(url, 403)
        call(call("/ticket?name=link", auth=token, method="POST")["url"], 404)
        for route, key in [("/message", token), ("/api/v1/drop/push-text", secret)]:
            call(route, auth=key, method="POST", body=b'{"content":"hello"}',
                 headers={"Content-Type": "application/json"})
        assert len(call("/state", auth=token)["texts"]) == 2
        assert len(call("/api/v1/drop/feed", auth=secret)["items"]) == 4
        call("/logout", auth=token, method="POST")
        call("/state", 401, token)
    finally:
        process.stdin.close()
        assert process.wait(timeout=15) == 0
    print("PASS: bundled assets, pairing, isolated access, duplicate files, download, messages, logout and shutdown")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        test(Path(sys.argv[1]).resolve(), Path(folder))

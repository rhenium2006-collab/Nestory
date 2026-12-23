"""Standalone Nestory web companion. Never mount the full disk-management API here."""
import asyncio
from contextlib import ExitStack
from dataclasses import dataclass
from datetime import datetime, timezone
import ipaddress
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import stat
import sys
import time
from urllib.parse import quote

import aiofiles
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse, StreamingResponse
from pydantic import BaseModel, Field
import uvicorn

from app.core.persistence import write_json

WEB = Path(__file__).parent / "web"
MAX_FILE = 2 * 1024 ** 3


class Message(BaseModel):
    content: str = Field(min_length=1, max_length=10000)


@dataclass
class Access:
    code: str = ""
    expires: float = 0
    attempts: int = 0


def application(home: Path, secret: str, address: str, port: int):
    shared = home / "Shared"
    shared.mkdir(mode=0o700, parents=True, exist_ok=True)
    if shared.is_symlink():
        raise ValueError("Shared must be a real folder")
    history = home / "transfers.json"
    allowed = {f"{host}:{port}" for host in ("127.0.0.1", "localhost", address) if host}
    pairing = Access()
    sessions = {}
    tickets = {}
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)

    def messages():
        return json.loads(history.read_text(encoding="utf8")) if history.exists() else []

    def record(direction, kind, title, content, file=None, size=None):
        entry = dict(id=secrets.token_hex(8), direction=direction, kind=kind,
                     title=title, content=content, file_path=str(file) if file else None,
                     file_size=size, created_at=datetime.now(timezone.utc).isoformat())
        write_json(history, (messages() + [entry])[-100:])
        return entry

    @app.middleware("http")
    async def authorize(request: Request, next_handler):
        path = request.url.path
        if request.headers.get("host") not in allowed:
            return JSONResponse({}, 400)
        auth = request.headers.get("authorization", "")
        token = auth[7:] if auth.startswith("Bearer ") else ""
        local = request.client and request.client.host == "127.0.0.1"
        admin = local and secrets.compare_digest(token.encode(), secret.encode())
        if path.startswith("/api/"):
            if not admin:
                return JSONResponse({}, 403)
        elif path.startswith("/download/") and request.method == "GET":
            ticket = tickets.pop(path.split("/")[-1], None)
            if not ticket or min(ticket[1], sessions.get(ticket[2], 0)) <= time.monotonic():
                return JSONResponse({}, 403)
            request.state.filename = ticket[0]
        elif path not in ("/", "/app.js", "/style.css", "/pair"):
            if sessions.get(token, 0) <= time.monotonic():
                return JSONResponse({}, 401)
        response = await next_handler(request)
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers["Content-Security-Policy"] = "default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'; form-action 'self'"
        return response

    @app.get("/")
    async def index():
        return FileResponse(WEB / "index.html")

    @app.get("/app.js")
    async def script():
        return FileResponse(WEB / "app.js", media_type="text/javascript")

    @app.get("/style.css")
    async def style():
        return FileResponse(WEB / "style.css", media_type="text/css")

    @app.post("/api/v1/pair/new")
    async def create_code():
        pairing.code = secrets.token_hex(6)
        pairing.expires = time.monotonic() + 120
        pairing.attempts = 0
        return {"code": pairing.code}

    @app.post("/pair")
    async def pair(request: Request):
        value = request.headers.get("x-pair-code", "").strip().lower()
        now = time.monotonic()
        if not pairing.code or pairing.expires <= now or pairing.attempts >= 6:
            raise HTTPException(403)
        pairing.attempts += 1
        if not secrets.compare_digest(value.encode(), pairing.code.encode()):
            raise HTTPException(403)
        pairing.code = ""
        for key in list(sessions):
            if sessions[key] <= now:
                del sessions[key]
        key = secrets.token_urlsafe(32)
        sessions[key] = now + 12 * 3600
        return {"token": key}

    @app.post("/logout")
    async def logout(request: Request):
        sessions.pop(request.headers["authorization"][7:], None)
        return {"ok": True}

    @app.get("/api/v1/health")
    async def health():
        total, _, free = shutil.disk_usage(shared)
        return {"status": "ok", "storage": dict(mounted=True, volume=str(shared),
                free_gb=round(free / 1024**3, 1), total_gb=round(total / 1024**3, 1))}

    @app.get("/api/v1/drop/feed")
    async def feed():
        return {"items": messages()[-80:]}

    @app.delete("/api/v1/drop/feed")
    async def clear():
        write_json(history, [])
        return {"ok": True}

    @app.post("/api/v1/drop/push-text")
    async def from_mac(body: Message):
        return record("mac_to_phone", "text", "Message from Mac", body.content)

    @app.post("/message")
    async def from_phone(body: Message):
        return record("phone_to_mac", "text", "Web message", body.content)

    def verify_folder():
        if shared.is_symlink() or not shared.is_dir():
            raise HTTPException(409, "Shared folder unavailable")

    def safe_name(name):
        if not name or name[0] == "." or any(c in "/\\:" or ord(c) < 32 for c in name) or len(name.encode()) > 255:
            raise HTTPException(400, "Invalid filename")
        return name

    @app.get("/state")
    async def state():
        verify_folder()
        files = []
        for entry in shared.iterdir():
            if entry.name.startswith("."):
                continue
            try:
                info = entry.lstat()
                if stat.S_ISREG(info.st_mode):
                    files.append(dict(name=safe_name(entry.name), size=info.st_size, date=info.st_mtime))
            except (FileNotFoundError, HTTPException):
                continue
        texts = [{k: item[k] for k in ("content", "direction", "created_at")}
                 for item in messages() if item["kind"] == "text"]
        return {"files": sorted(files, key=lambda f: -f["date"]), "texts": texts[-50:]}

    @app.put("/file")
    async def upload(request: Request, name: str):
        verify_folder()
        name = safe_name(name)
        if len(name.encode()) > 240:
            raise HTTPException(400, "Filename too long")
        temp = shared / (".upload-" + secrets.token_hex(16))
        written = 0
        try:
            async with aiofiles.open(temp, "xb") as output:
                async for chunk in request.stream():
                    written += len(chunk)
                    if written > MAX_FILE:
                        raise HTTPException(413, "Each file must be 2 GiB or smaller.")
                    await output.write(chunk)
            dest = shared / name
            while True:
                try:
                    os.link(temp, dest)
                    break
                except FileExistsError:
                    dest = shared / (secrets.token_hex(4) + "-" + name)
            record("phone_to_mac", "file", "Web upload", dest.name, dest, written)
            return {"name": dest.name}
        except OSError as exc:
            raise HTTPException(507, "Check free space and shared folder permissions on your Mac.") from exc
        finally:
            temp.unlink(missing_ok=True)

    @app.post("/ticket")
    async def ticket(request: Request, name: str):
        now = time.monotonic()
        for key in list(tickets):
            if tickets[key][1] <= now:
                del tickets[key]
        key = secrets.token_urlsafe(24)
        tickets[key] = (safe_name(name), now + 60, request.headers["authorization"][7:])
        return {"url": "/download/" + key}

    @app.get("/download/{key}")
    async def download(request: Request, key: str):
        name = request.state.filename
        verify_folder()
        try:
            fd = os.open(shared / safe_name(name), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        except OSError as exc:
            raise HTTPException(404) from exc
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            os.close(fd)
            raise HTTPException(404)

        async def stream():
            async with aiofiles.open(fd, "rb") as source:
                while block := await source.read(256 * 1024):
                    yield block
        return StreamingResponse(stream(), media_type="application/octet-stream", headers={
            "Content-Length": str(info.st_size),
            "Content-Disposition": "attachment; filename*=UTF-8''" + quote(name, safe="")})

    return app


async def main():
    os.umask(0o077)
    config = json.loads(sys.stdin.readline())
    address = config.get("address", "")
    if address and ipaddress.ip_address(address) not in ipaddress.ip_network("100.64.0.0/10"):
        raise ValueError("Only a private tunnel IP is allowed")
    secret = config["secret"]
    if len(secret) < 32:
        raise ValueError("Missing local authentication")
    port = config["port"]
    home = Path(config["home"])
    app = application(home, secret, address, port)
    server = uvicorn.Server(uvicorn.Config(app, loop="asyncio", http="h11", ws="none",
                            proxy_headers=False, access_log=False, timeout_graceful_shutdown=4))
    loop = asyncio.get_running_loop()

    def parent_closed():
        loop.remove_reader(sys.stdin.fileno())
        server.should_exit = True

    with ExitStack() as stack:
        sockets = []
        for host in ("127.0.0.1", address):
            if host:
                sock = stack.enter_context(socket.socket())
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                sock.bind((host, port))
                sock.listen()
                sockets.append(sock)
        loop.add_reader(sys.stdin.fileno(), parent_closed)
        await server.serve(sockets=sockets)


if __name__ == "__main__":
    asyncio.run(main())

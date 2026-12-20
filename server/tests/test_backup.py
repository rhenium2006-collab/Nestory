import asyncio
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from fastapi import HTTPException, UploadFile

with patch.dict(os.environ, API_TOKEN="test", PHOTO_BACKUP_DIR=".", FILE_BACKUP_DIR=".",
                EXTERNAL_VOLUME_PATH=".", LOCAL_DATA_DIR="."):
    from app.core.config import settings
    from app.core.feed import load_feed, clear_feed
    from app.main import app
    from app.modules.photos import service
    from app.modules.photos.models import init_photo_tables
    from app.modules.files.router import upload_file
    from app.modules.drop import router as drop


def upload(data):
    return UploadFile(filename="same.jpg", file=BytesIO(data))


class BackupTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.root = root
        for mock in [
            patch.multiple(settings, LOCAL_DATA_DIR=root, EXTERNAL_VOLUME_PATH=root,
                           PHOTO_BACKUP_DIR=root / "photos", FILE_BACKUP_DIR=root / "files"),
            patch("os.path.ismount", return_value=True),
            patch.object(drop, "DROP_DIR", root / "drop"),
            patch.object(drop, "_notify_mac"),
        ]:
            mock.start()
            self.addCleanup(mock.stop)
        settings.PHOTO_BACKUP_DIR.mkdir()
        init_photo_tables()

    def test_unique_routes(self):
        routes = [(m, r.path) for r in app.routes for m in r.methods if r.path.startswith("/api/")]
        self.assertEqual(len(routes), len(set(routes)))
        self.assertEqual(len(routes), 25)
        app.openapi()

    async def test_resume_merge_and_recheck(self):
        args = ("phone", "asset", "same.jpg", 6, 2)
        service.init_chunked_upload(*args, upload_id="session")
        await service.save_chunk_part("session", 0, upload(b"abc"))
        with self.assertRaises(HTTPException):
            service.complete_chunked_upload("session")
        resumed = service.init_chunked_upload(*args, upload_id="session")
        self.assertEqual(resumed["uploaded_chunks"], [0])
        with self.assertRaises(HTTPException):
            service.init_chunked_upload("phone", "other", "same.jpg", 6, 2, upload_id="session")
        await service.save_chunk_part("session", 1, upload(b"def"))
        result = service.complete_chunked_upload("session")
        path = Path(result["file_path"])
        self.assertEqual(path.read_bytes(), b"abcdef")
        self.assertEqual(service.find_missing_identifiers("phone", ["asset"]), [])
        duplicate = await service.save_uploaded_photo(upload(b"abcdef"), "phone", "asset")
        self.assertEqual(duplicate["file_path"], str(path))
        path.unlink()
        self.assertEqual(service.find_missing_identifiers("phone", ["asset"]), ["asset"])

    async def test_incomplete_size(self):
        service.init_chunked_upload("phone", "item", "x", 5, 1, upload_id="short")
        await service.save_chunk_part("short", 0, upload(b"abc"))
        with self.assertRaises(HTTPException) as error:
            service.complete_chunked_upload("short")
        self.assertEqual(error.exception.status_code, 409)
        self.assertEqual(service.find_missing_identifiers("phone", ["item"]), ["item"])

    async def test_concurrent_names(self):
        payloads = [bytes([n]) for n in range(10)]
        await asyncio.gather(*(upload_file(upload(data), None) for data in payloads))
        await asyncio.gather(*(drop.receive_drop(upload(data)) for data in payloads))
        for folder in ("files", "drop"):
            actual = [path.read_bytes() for path in (self.root / folder).rglob("*.jpg")]
            self.assertCountEqual(actual, payloads)

    def test_concurrent_messages(self):
        with ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(drop.push_text_to_phone, map(str, range(25))))
        self.assertEqual(len(load_feed()), 25)
        clear_feed()
        self.assertEqual(load_feed(), [])
        self.assertEqual(len(drop.get_inbox()["items"]), 25)

    async def test_http_storage_errors(self):
        """Exercise FastAPI exception mapping and auth through the ASGI entry point."""
        import errno
        from app.modules.photos import router

        async def check(error, expected):
            messages = []
            sent = False

            async def receive():
                nonlocal sent
                if sent:
                    return {"type": "http.disconnect"}
                sent = True
                return {"type": "http.request", "body": b'{"device_id":"p","local_identifiers":["a"]}'}

            async def send(message):
                messages.append(message)

            scope = {
                "type": "http", "method": "POST", "path": "/api/v1/photos/check",
                "query_string": b"", "headers": [(b"authorization", b"Bearer test"),
                                                  (b"content-type", b"application/json")],
            }
            with patch.object(router, "find_missing_identifiers", side_effect=error):
                await app(scope, receive, send)
            self.assertEqual(messages[0]["status"], expected)

        await check(PermissionError(errno.EPERM, "permission"), 403)
        await check(OSError(errno.ENOSPC, "full"), 507)
        await check(OSError(errno.EROFS, "readonly"), 403)

import json
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

import aiofiles
from fastapi import APIRouter, Body, Depends, File, HTTPException, UploadFile, status

from app.core.auth import verify_token
from app.core.config import settings
from app.core.persistence import publish, records_lock, write_json
from app.core.feed import append_feed_event, clear_feed, load_feed

router = APIRouter(
    prefix="/drop",
    tags=["Drop"],
    dependencies=[Depends(verify_token)],
)

DROP_DIR = settings.LOCAL_DATA_DIR / "Transfers"


def _inbox_path() -> Path:
    path = settings.LOCAL_DATA_DIR / "drop_inbox.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def _load_inbox() -> list:
    path = _inbox_path()
    if not path.exists():
        return []
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []


def _save_inbox(items: list) -> None:
    write_json(_inbox_path(), items)


def _notify_mac() -> None:
    """Show a macOS notification."""
    try:
        subprocess.run(
            [
                "osascript",
                "-e",
                'display notification "File saved to the transfer folder" with title "Nestory Transfers"',
            ],
            check=False,
        )
    except Exception:
        pass


@router.post("/send")
async def receive_drop(file: UploadFile = File(...)):
    """Save a file from the phone to the transfer folder."""
    DROP_DIR.mkdir(parents=True, exist_ok=True)
    safe_name = Path(file.filename or "drop_file.bin").name

    tmp_path = DROP_DIR / f".{uuid.uuid4().hex}.uploading"
    file_size = 0
    try:
        async with aiofiles.open(tmp_path, "wb") as out_file:
            while True:
                chunk = await file.read(1024 * 1024)
                if not chunk:
                    break
                await out_file.write(chunk)
                file_size += len(chunk)
    except Exception:
        if tmp_path.exists():
            tmp_path.unlink()
        raise

    final_path = publish(tmp_path, DROP_DIR / safe_name)
    _notify_mac()
    append_feed_event(
        direction="phone_to_mac",
        kind="file",
        title="File transfer",
        content=final_path.name,
        file_path=str(final_path),
        file_size=file_size,
    )
    return {"status": "received", "file_name": final_path.name, "file_size": file_size}


@router.post("/send-text")
def receive_text_from_phone(content: str = Body(..., embed=True)):
    """Send text or a link to the Mac."""
    text = content.strip()
    if not text:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Message cannot be empty")
    entry = append_feed_event(
        direction="phone_to_mac",
        kind="text",
        title="Message from phone",
        content=text,
    )
    try:
        subprocess.run(
            [
                "osascript",
                "-e",
                'display notification "New message from your phone" with title "Nestory Transfers"',
            ],
            check=False,
        )
    except Exception:
        pass
    return entry


@router.post("/push-text")
def push_text_to_phone(content: str = Body(..., embed=True)):
    """Send text or a link to the phone inbox."""
    text = content.strip()
    if not text:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Message cannot be empty")
    entry = {
        "id": uuid.uuid4().hex[:12],
        "content": text,
        "created_at": datetime.now(timezone.utc).isoformat(),
    }
    with records_lock:
        _save_inbox([entry, *_load_inbox()[:29]])
    append_feed_event(
        direction="mac_to_phone",
        kind="text",
        title="Message from Mac",
        content=text,
    )
    return entry


@router.get("/feed")
def get_transfer_feed(limit: int = 80):
    """Read recent activity."""
    items = load_feed()
    return {"items": items[-limit:]}


@router.delete("/feed")
def clear_transfer_feed():
    """Clear activity history."""
    clear_feed()
    return {"status": "cleared"}


@router.get("/inbox")
def get_inbox():
    """List messages from the Mac."""
    return {"items": _load_inbox()}


@router.delete("/inbox/{item_id}")
def delete_inbox_item(item_id: str):
    """Delete an inbox item."""
    with records_lock:
        items = [it for it in _load_inbox() if it.get("id") != item_id]
        _save_inbox(items)
    return {"status": "deleted", "id": item_id}

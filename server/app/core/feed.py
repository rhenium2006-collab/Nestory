import json
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

from app.core.config import settings
from app.core.persistence import records_lock, write_json

MAX_FEED_ITEMS = 100


def _feed_path() -> Path:
    path = settings.LOCAL_DATA_DIR / "transfer_feed.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def load_feed() -> list:
    path = _feed_path()
    if not path.exists():
        return []
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []


def clear_feed() -> None:
    with records_lock:
        write_json(_feed_path(), [])


def append_feed_event(
    direction: str,
    kind: str,
    title: str,
    content: str,
    file_path: Optional[str] = None,
    file_size: Optional[int] = None,
) -> dict:
    """记录手机与 Mac 之间的传输与操作事件，供 Mac 端传输助手时间线展示。"""
    entry = {
        "id": uuid.uuid4().hex[:12],
        "direction": direction,
        "kind": kind,
        "title": title,
        "content": content,
        "file_path": file_path,
        "file_size": file_size,
        "created_at": datetime.now(timezone.utc).isoformat(),
    }
    with records_lock:
        write_json(_feed_path(), (load_feed() + [entry])[-MAX_FEED_ITEMS:])
    return entry

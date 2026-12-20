"""Single-worker file publication and JSON transactions."""
import json
import os
import threading
import uuid
from pathlib import Path

records_lock = threading.RLock()
_publish_lock = threading.Lock()


def write_json(path: Path, value) -> None:
    temp = path.with_name(f".{uuid.uuid4().hex}.tmp")
    try:
        temp.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def publish(temp: Path, destination: Path) -> Path:
    with _publish_lock:
        candidate = destination
        while os.path.lexists(candidate):
            candidate = destination.with_name(
                f"{destination.stem}_{uuid.uuid4().hex[:12]}{destination.suffix}"
            )
        os.replace(temp, candidate)
        return candidate

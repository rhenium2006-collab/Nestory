import sqlite3
from pathlib import Path
from app.core.config import settings


def get_db_path() -> Path:
    db_path = settings.LOCAL_DATA_DIR / "db" / "hub.db"
    db_path.parent.mkdir(parents=True, exist_ok=True)
    return db_path


def get_connection() -> sqlite3.Connection:
    conn = sqlite3.connect(get_db_path(), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA synchronous=NORMAL;")
    return conn
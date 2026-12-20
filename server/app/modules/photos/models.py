from app.core.database import get_connection


def init_photo_tables() -> None:
    conn = get_connection()
    try:
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS photo_assets (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                device_id TEXT NOT NULL,
                local_identifier TEXT NOT NULL,
                sha256 TEXT NOT NULL,
                file_name TEXT NOT NULL,
                file_path TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                taken_at TEXT,
                created_at TEXT NOT NULL,
                UNIQUE(device_id, local_identifier)
            );
            """
        )
        conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_photo_sha256 ON photo_assets(sha256);"
        )
        conn.commit()
    finally:
        conn.close()
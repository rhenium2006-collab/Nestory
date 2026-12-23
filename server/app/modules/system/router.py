from fastapi import APIRouter, Depends
from app.core.auth import verify_token
from app.core.database import get_connection
from app.core.storage import check_external_storage

router = APIRouter(tags=["System"])


@router.get("/health")
def health_check():
    """Check server and drive availability."""
    storage = check_external_storage()
    return {"status": "ok", "storage": storage}


@router.get("/auth-test", dependencies=[Depends(verify_token)])
def auth_test():
    """Verify the API token."""
    return {"authenticated": True, "message": "Token is valid!"}


@router.get("/stats", dependencies=[Depends(verify_token)])
def backup_stats():
    """Return backup statistics and drive status."""
    storage = check_external_storage()
    conn = get_connection()
    try:
        row = conn.execute(
            """
            SELECT
                COUNT(*) AS total_photos,
                COUNT(DISTINCT sha256) AS unique_files,
                COALESCE(SUM(file_size), 0) AS indexed_size_bytes,
                MAX(created_at) AS latest_backup_at
            FROM photo_assets
            """
        ).fetchone()
        return {
            "storage": storage,
            "photos": {
                "total_records": row["total_photos"],
                "unique_files": row["unique_files"],
                "indexed_size_gb": round(row["indexed_size_bytes"] / (1024**3), 2),
                "latest_backup_at": row["latest_backup_at"],
            },
        }
    finally:
        conn.close()

import os
import shutil
from fastapi import HTTPException, status
from app.core.config import settings


def check_external_storage() -> dict:
    """Verify the external mount and backup folder before writing."""
    volume = settings.EXTERNAL_VOLUME_PATH
    backup_dir = settings.PHOTO_BACKUP_DIR

    if not os.path.ismount(volume) or not backup_dir.exists():
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="External storage is not mounted or PhotoBackup directory is missing.",
        )

    total, used, free = shutil.disk_usage(volume)
    return {
        "mounted": True,
        "volume": str(volume),
        "free_gb": round(free / (1024**3), 2),
        "total_gb": round(total / (1024**3), 2),
    }
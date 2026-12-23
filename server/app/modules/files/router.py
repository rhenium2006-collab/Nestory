import uuid
import os
import shutil
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional
import aiofiles
from fastapi import APIRouter, Body, Depends, File, Form, HTTPException, Query, UploadFile, status
from fastapi.responses import FileResponse

from app.core.auth import verify_token
from app.core.config import settings
from app.core.persistence import publish
from app.core.feed import append_feed_event
from app.core.storage import check_external_storage

router = APIRouter(
    prefix="/files",
    tags=["Files"],
    dependencies=[Depends(verify_token)],
)


@router.post("/upload")
async def upload_file(
    file: UploadFile = File(...),
    target_dir: Optional[str] = Form(None),
):
    """Stream a file to the selected folder or FileBackup/YYYY/MM."""
    check_external_storage()

    safe_name = Path(file.filename or "unnamed.bin").name
    cleaned_target = (target_dir or "").strip().strip("/")
    if cleaned_target:
        dest_dir = _resolve_volume_path(cleaned_target)
    else:
        date_folder = datetime.now(timezone.utc).strftime("%Y/%m")
        dest_dir = settings.FILE_BACKUP_DIR / date_folder
    dest_dir.mkdir(parents=True, exist_ok=True)

    tmp_path = dest_dir / f".{uuid.uuid4().hex}.uploading"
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

    final_path = publish(tmp_path, dest_dir / safe_name)
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    rel_saved = str(final_path.resolve().relative_to(root_dir))
    append_feed_event(
        direction="phone_to_mac",
        kind="file_backup",
        title="File backup",
        content=rel_saved,
        file_path=str(final_path.resolve()),
        file_size=file_size,
    )
    return {"status": "saved", "file_name": final_path.name, "file_size": file_size, "relative_path": rel_saved}


@router.get("/list")
def list_files(
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
):
    """List files in FileBackup by page."""
    check_external_storage()
    root_dir = settings.FILE_BACKUP_DIR
    if not root_dir.exists():
        return {"total": 0, "items": []}

    entries = []
    for path in root_dir.rglob("*"):
        if not path.is_file() or path.name.startswith("."):
            continue
        stat = path.stat()
        entries.append(
            {
                "relative_path": str(path.relative_to(root_dir)),
                "file_name": path.name,
                "file_size": stat.st_size,
                "modified_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(),
            }
        )

    entries.sort(key=lambda item: item["modified_at"], reverse=True)
    return {"total": len(entries), "items": entries[offset : offset + limit]}


@router.get("/download")
def download_file(path: str = Query(..., description="Relative path under FileBackup")):
    """Download a file from FileBackup."""
    check_external_storage()
    root_dir = settings.FILE_BACKUP_DIR.resolve()
    target_path = (root_dir / path).resolve()

    if root_dir not in target_path.parents or not target_path.is_file():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="File not found")

    return FileResponse(
        path=target_path,
        filename=target_path.name,
        content_disposition_type="inline",
    )


@router.post("/mkdir")
def create_directory(
    parent_path: str = Body("", embed=True),
    name: str = Body(..., embed=True),
):
    """Create a folder on the mounted drive."""
    check_external_storage()
    clean_name = Path(name.strip()).name
    if not clean_name or clean_name in {".", ".."} or clean_name.startswith("."):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid folder name")

    parent_dir = _resolve_volume_path(parent_path)
    if not parent_dir.exists() or not parent_dir.is_dir():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Parent folder not found")

    new_dir = parent_dir / clean_name
    if new_dir.exists():
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Folder already exists")

    new_dir.mkdir(parents=False, exist_ok=False)
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    rel = str(new_dir.relative_to(root_dir))
    append_feed_event(
        direction="phone_to_mac",
        kind="action",
        title="New folder",
        content=f"{root_dir.name}/{rel}",
        file_path=str(new_dir),
    )
    return {"status": "created", "relative_path": rel, "name": clean_name}


@router.post("/rename")
def rename_item(
    path: str = Body(..., embed=True),
    new_name: str = Body(..., embed=True),
):
    """Rename a file or folder."""
    check_external_storage()
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    target = _resolve_volume_path(path)
    if target == root_dir or not target.exists():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Item not found")

    clean_name = Path(new_name.strip()).name
    if not clean_name or clean_name in {".", ".."} or clean_name.startswith("."):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid name")

    dest = target.parent / clean_name
    if dest.exists():
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Name already in use")

    target.rename(dest)
    rel = str(dest.relative_to(root_dir))
    append_feed_event(
        direction="phone_to_mac",
        kind="action",
        title="Rename",
        content=f"{path} → {clean_name}",
        file_path=str(dest),
    )
    return {"status": "renamed", "relative_path": rel, "name": clean_name}


@router.delete("/item")
def delete_item(path: str = Query(..., description="Relative path under EXTERNAL_VOLUME_PATH")):
    """Delete a file or folder and its contents."""
    check_external_storage()
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    target = _resolve_volume_path(path)
    if target == root_dir or not target.exists():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Item not found")

    if target.is_dir():
        shutil.rmtree(target)
    else:
        target.unlink()
    append_feed_event(
        direction="phone_to_mac",
        kind="action",
        title="Item deleted",
        content=f"{root_dir.name}/{path}",
    )
    return {"status": "deleted", "relative_path": path}


_IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".heic", ".heif", ".webp", ".gif"}
_VIDEO_EXTS = {".mov", ".mp4", ".m4v", ".mkv", ".avi"}


def _resolve_volume_path(rel_path: str) -> Path:
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    cleaned = rel_path.strip().lstrip("/")
    target = (root_dir / cleaned).resolve() if cleaned else root_dir
    if target != root_dir and root_dir not in target.parents:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid path")
    return target


@router.get("/browse")
def browse_volume(path: str = Query("", description="Relative path under EXTERNAL_VOLUME_PATH")):
    """Browse a folder on the mounted drive."""
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    if not os.path.ismount(root_dir):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="External storage is not mounted.",
        )

    target_dir = _resolve_volume_path(path)
    if not target_dir.exists() or not target_dir.is_dir():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Directory not found")

    items = []
    try:
        with os.scandir(target_dir) as it:
            entries = list(it)
    except PermissionError:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Allow Python to access removable volumes under Privacy & Security in System Settings.",
        )

    prefix_rel = "" if target_dir == root_dir else str(target_dir.relative_to(root_dir))
    for entry in entries:
        name = entry.name
        if name.startswith("."):
            continue
        try:
            is_dir = entry.is_dir(follow_symlinks=False)
            rel_path = f"{prefix_rel}/{name}" if prefix_rel else name
            if is_dir:
                items.append(
                    {
                        "name": name,
                        "relative_path": rel_path,
                        "is_dir": True,
                        "size": 0,
                        "modified_at": "",
                        "is_image": False,
                        "is_video": False,
                    }
                )
            else:
                stat = entry.stat(follow_symlinks=False)
                ext = os.path.splitext(name)[1].lower()
                items.append(
                    {
                        "name": name,
                        "relative_path": rel_path,
                        "is_dir": False,
                        "size": stat.st_size,
                        "modified_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(),
                        "is_image": ext in _IMAGE_EXTS,
                        "is_video": ext in _VIDEO_EXTS,
                    }
                )
        except OSError:
            continue

    items.sort(key=lambda x: (not x["is_dir"], x["name"].lower()))
    parent_rel = None
    if target_dir != root_dir:
        parent = target_dir.parent
        parent_rel = "" if parent == root_dir else str(parent.relative_to(root_dir))

    return {
        "volume_name": root_dir.name,
        "current_path": prefix_rel,
        "parent_path": parent_rel,
        "items": items,
    }


@router.get("/raw")
def download_volume_file(path: str = Query(..., description="Relative path under EXTERNAL_VOLUME_PATH")):
    """Read or download a file from the mounted drive."""
    check_external_storage()
    root_dir = settings.EXTERNAL_VOLUME_PATH.resolve()
    target_path = _resolve_volume_path(path)

    if target_path == root_dir or not target_path.is_file():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="File not found")

    return FileResponse(
        path=target_path,
        filename=target_path.name,
        content_disposition_type="inline",
    )

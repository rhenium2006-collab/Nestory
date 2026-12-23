import hashlib
import json
import os
import shutil
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import List, Optional

import aiofiles
from fastapi import HTTPException, UploadFile, status

from app.core.config import settings
from app.core.persistence import publish, write_json
from app.core.database import get_connection
from app.core.feed import append_feed_event
from app.core.storage import check_external_storage

CHECK_BATCH_SIZE = 500


def find_missing_identifiers(device_id: str, identifiers: List[str]) -> List[str]:
    """Find missing assets and remove stale index entries."""
    check_external_storage()

    if not identifiers:
        return []

    conn = get_connection()
    try:
        existing = set()
        stale_ids = []

        for start in range(0, len(identifiers), CHECK_BATCH_SIZE):
            batch = identifiers[start : start + CHECK_BATCH_SIZE]
            placeholders = ",".join("?" for _ in batch)
            rows = conn.execute(
                f"SELECT local_identifier, file_path FROM photo_assets WHERE device_id = ? AND local_identifier IN ({placeholders})",
                [device_id, *batch],
            ).fetchall()

            for row in rows:
                if Path(row["file_path"]).exists():
                    existing.add(row["local_identifier"])
                else:
                    stale_ids.append(row["local_identifier"])

        if stale_ids:
            for start in range(0, len(stale_ids), CHECK_BATCH_SIZE):
                stale_batch = stale_ids[start : start + CHECK_BATCH_SIZE]
                stale_placeholders = ",".join("?" for _ in stale_batch)
                conn.execute(
                    f"DELETE FROM photo_assets WHERE device_id = ? AND local_identifier IN ({stale_placeholders})",
                    [device_id, *stale_batch],
                )
            conn.commit()

        return [item for item in identifiers if item not in existing]
    finally:
        conn.close()


def _resolve_date_folder(taken_at: Optional[str]) -> str:
    if taken_at:
        try:
            dt = datetime.fromisoformat(taken_at.replace("Z", "+00:00"))
            return dt.strftime("%Y/%m")
        except ValueError:
            pass
    return datetime.now(timezone.utc).strftime("%Y/%m")


def _finalize_photo_file(
    tmp_path: Path,
    target_dir: Path,
    safe_name: str,
    digest: str,
    file_size: int,
    device_id: str,
    local_identifier: str,
    taken_at: Optional[str],
) -> dict:
    """Deduplicate by SHA-256 and record the asset in SQLite."""
    now_iso = datetime.now(timezone.utc).isoformat()
    conn = get_connection()
    try:
        conn.execute("BEGIN IMMEDIATE")
        dup = conn.execute(
            "SELECT file_name, file_path, file_size FROM photo_assets WHERE sha256 = ? LIMIT 1",
            (digest,),
        ).fetchone()

        if dup and Path(dup["file_path"]).exists():
            tmp_path.unlink(missing_ok=True)
            final_name = dup["file_name"]
            final_path_str = dup["file_path"]
            final_size = dup["file_size"]
            result_status = "deduplicated"
        else:
            final_path = publish(tmp_path, target_dir / safe_name)
            final_name = final_path.name
            final_path_str = str(final_path)
            final_size = file_size
            result_status = "saved"

        conn.execute(
            """
            INSERT OR REPLACE INTO photo_assets
            (device_id, local_identifier, sha256, file_name, file_path, file_size, taken_at, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                device_id,
                local_identifier,
                digest,
                final_name,
                final_path_str,
                final_size,
                taken_at,
                now_iso,
            ),
        )
        conn.commit()
    finally:
        conn.close()

    append_feed_event(
        direction="phone_to_mac",
        kind="photo_backup",
        title="Photo already backed up" if result_status == "deduplicated" else "Photo backup",
        content=final_name,
        file_path=final_path_str,
        file_size=final_size,
    )

    return {
        "status": result_status,
        "file_name": final_name,
        "file_path": final_path_str,
        "file_size": final_size,
        "sha256": digest,
    }


async def save_uploaded_photo(
    file: UploadFile,
    device_id: str,
    local_identifier: str,
    taken_at: Optional[str] = None,
) -> dict:
    check_external_storage()

    safe_name = Path(file.filename or "unnamed.bin").name
    target_dir = settings.PHOTO_BACKUP_DIR / _resolve_date_folder(taken_at)
    target_dir.mkdir(parents=True, exist_ok=True)

    tmp_path = target_dir / f".{safe_name}.{os.getpid()}.{uuid.uuid4().hex[:8]}.uploading"
    sha256_hash = hashlib.sha256()
    file_size = 0

    try:
        async with aiofiles.open(tmp_path, "wb") as out_file:
            while True:
                chunk = await file.read(1024 * 1024)
                if not chunk:
                    break
                await out_file.write(chunk)
                sha256_hash.update(chunk)
                file_size += len(chunk)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise

    return _finalize_photo_file(
        tmp_path=tmp_path,
        target_dir=target_dir,
        safe_name=safe_name,
        digest=sha256_hash.hexdigest(),
        file_size=file_size,
        device_id=device_id,
        local_identifier=local_identifier,
        taken_at=taken_at,
    )


def _get_chunk_session_dir(upload_id: str) -> Path:
    safe_id = Path(upload_id).name
    if safe_id != upload_id or safe_id in ("", ".", ".."):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid upload_id")
    return settings.LOCAL_DATA_DIR / "uploads" / safe_id


def init_chunked_upload(
    device_id: str,
    local_identifier: str,
    file_name: str,
    total_size: int,
    total_chunks: int,
    taken_at: Optional[str] = None,
    upload_id: Optional[str] = None,
) -> dict:
    """Start or resume a multipart session."""
    check_external_storage()
    if total_chunks <= 0 or total_size < 0:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid chunk parameters")

    session_id = upload_id or uuid.uuid4().hex
    session_dir = _get_chunk_session_dir(session_id)
    session_dir.mkdir(parents=True, exist_ok=True)
    meta_path = session_dir / "meta.json"

    meta = {
        "device_id": device_id,
        "local_identifier": local_identifier,
        "file_name": Path(file_name or "unnamed.bin").name,
        "total_size": total_size,
        "total_chunks": total_chunks,
        "taken_at": taken_at,
    }
    if meta_path.exists():
        if json.loads(meta_path.read_text(encoding="utf-8")) != meta:
            raise HTTPException(409, "Upload metadata changed")
    else:
        write_json(meta_path, meta)

    uploaded = []
    for p in sorted(session_dir.glob("chunk_*.part")):
        try:
            idx = int(p.stem.split("_")[1])
            uploaded.append(idx)
        except (IndexError, ValueError):
            continue

    return {"upload_id": session_id, "uploaded_chunks": uploaded}


async def save_chunk_part(upload_id: str, chunk_index: int, file: UploadFile) -> dict:
    """Store or replace one part."""
    session_dir = _get_chunk_session_dir(upload_id)
    meta_path = session_dir / "meta.json"
    if not meta_path.exists():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Upload session not found")

    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    if chunk_index < 0 or chunk_index >= meta["total_chunks"]:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="chunk_index out of range")

    part_path = session_dir / f"chunk_{chunk_index:06d}.part"
    tmp_part = session_dir / f".chunk_{chunk_index:06d}.{uuid.uuid4().hex}.uploading"
    written = 0
    try:
        async with aiofiles.open(tmp_part, "wb") as out_file:
            while True:
                data = await file.read(1024 * 1024)
                if not data:
                    break
                await out_file.write(data)
                written += len(data)
        os.replace(tmp_part, part_path)
    except Exception:
        tmp_part.unlink(missing_ok=True)
        raise

    return {"upload_id": upload_id, "chunk_index": chunk_index, "bytes": written}


def complete_chunked_upload(upload_id: str) -> dict:
    """Merge, hash, deduplicate and archive the upload."""
    check_external_storage()
    session_dir = _get_chunk_session_dir(upload_id)
    meta_path = session_dir / "meta.json"
    if not meta_path.exists():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Upload session not found")

    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    total_chunks = meta["total_chunks"]
    part_paths = [session_dir / f"chunk_{i:06d}.part" for i in range(total_chunks)]
    missing = [i for i, p in enumerate(part_paths) if not p.exists()]
    if missing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Missing chunks: {missing[:10]}",
        )

    safe_name = meta["file_name"]
    target_dir = settings.PHOTO_BACKUP_DIR / _resolve_date_folder(meta.get("taken_at"))
    target_dir.mkdir(parents=True, exist_ok=True)
    tmp_path = target_dir / f".{safe_name}.{os.getpid()}.{uuid.uuid4().hex[:8]}.uploading"

    sha256_hash = hashlib.sha256()
    file_size = 0
    try:
        with open(tmp_path, "wb") as out_file:
            for part_path in part_paths:
                with open(part_path, "rb") as in_file:
                    while True:
                        buf = in_file.read(1024 * 1024)
                        if not buf:
                            break
                        out_file.write(buf)
                        sha256_hash.update(buf)
                        file_size += len(buf)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise

    if file_size != meta["total_size"]:
        tmp_path.unlink(missing_ok=True)
        for part in part_paths:
            part.unlink(missing_ok=True)
        raise HTTPException(409, "Upload size mismatch, retry all chunks")

    result = _finalize_photo_file(
        tmp_path=tmp_path,
        target_dir=target_dir,
        safe_name=safe_name,
        digest=sha256_hash.hexdigest(),
        file_size=file_size,
        device_id=meta["device_id"],
        local_identifier=meta["local_identifier"],
        taken_at=meta.get("taken_at"),
    )
    shutil.rmtree(session_dir, ignore_errors=True)
    return result


def list_backed_up_photos(
    limit: int = 50,
    offset: int = 0,
    device_id: Optional[str] = None,
) -> dict:
    """List photo records by page."""
    conn = get_connection()
    try:
        where_clause = "WHERE device_id = ?" if device_id else ""
        params = [device_id] if device_id else []
        total = conn.execute(f"SELECT COUNT(*) AS cnt FROM photo_assets {where_clause}", params).fetchone()["cnt"]
        rows = conn.execute(
            f"""
            SELECT id, device_id, local_identifier, sha256, file_name, file_size, taken_at, created_at
            FROM photo_assets
            {where_clause}
            ORDER BY COALESCE(taken_at, created_at) DESC
            LIMIT ? OFFSET ?
            """,
            [*params, limit, offset],
        ).fetchall()
        return {"total": total, "items": [dict(r) for r in rows]}
    finally:
        conn.close()


def get_photo_download_path(photo_id: int) -> tuple[Path, str]:
    """Resolve and validate the photo path by ID."""
    check_external_storage()
    conn = get_connection()
    try:
        row = conn.execute(
            "SELECT file_path, file_name FROM photo_assets WHERE id = ?",
            (photo_id,),
        ).fetchone()
    finally:
        conn.close()

    if not row:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Photo record not found")

    file_path = Path(row["file_path"]).resolve()
    root_dir = settings.PHOTO_BACKUP_DIR.resolve()
    if root_dir not in file_path.parents or not file_path.is_file():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Photo file missing on disk")
    return file_path, row["file_name"]

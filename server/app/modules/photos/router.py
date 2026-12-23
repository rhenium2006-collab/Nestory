from typing import Optional
from fastapi import APIRouter, Depends, File, Form, Query, UploadFile
from fastapi.responses import FileResponse

from app.core.auth import verify_token
from app.modules.photos.schemas import (
    ChunkCompleteRequest,
    ChunkInitRequest,
    ChunkInitResponse,
    PhotoCheckRequest,
    PhotoCheckResponse,
)
from app.modules.photos.service import (
    complete_chunked_upload,
    find_missing_identifiers,
    get_photo_download_path,
    init_chunked_upload,
    list_backed_up_photos,
    save_chunk_part,
    save_uploaded_photo,
)

router = APIRouter(
    prefix="/photos",
    tags=["Photos"],
    dependencies=[Depends(verify_token)],
)


@router.post("/check", response_model=PhotoCheckResponse)
def check_photos(payload: PhotoCheckRequest):
    """Return missing photo identifiers."""
    missing = find_missing_identifiers(payload.device_id, payload.local_identifiers)
    return PhotoCheckResponse(
        missing_identifiers=missing,
        existing_count=len(payload.local_identifiers) - len(missing),
    )


@router.post("/upload")
async def upload_photo(
    file: UploadFile = File(...),
    device_id: str = Form(...),
    local_identifier: str = Form(...),
    taken_at: Optional[str] = Form(None),
):
    """Archive an original photo or video with SHA-256 deduplication."""
    return await save_uploaded_photo(
        file=file,
        device_id=device_id,
        local_identifier=local_identifier,
        taken_at=taken_at,
    )


@router.post("/chunk/init", response_model=ChunkInitResponse)
def chunk_init(payload: ChunkInitRequest):
    """Start or resume a multipart upload."""
    return init_chunked_upload(
        device_id=payload.device_id,
        local_identifier=payload.local_identifier,
        file_name=payload.file_name,
        total_size=payload.total_size,
        total_chunks=payload.total_chunks,
        taken_at=payload.taken_at,
        upload_id=payload.upload_id,
    )


@router.post("/chunk/upload")
async def chunk_upload(
    upload_id: str = Form(...),
    chunk_index: int = Form(...),
    file: UploadFile = File(...),
):
    """Upload one part."""
    return await save_chunk_part(upload_id=upload_id, chunk_index=chunk_index, file=file)


@router.post("/chunk/complete")
def chunk_complete(payload: ChunkCompleteRequest):
    """Merge and archive uploaded parts."""
    return complete_chunked_upload(upload_id=payload.upload_id)


@router.get("/list")
def list_photos(
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    device_id: Optional[str] = Query(None),
):
    """List backed-up photos and videos by page."""
    return list_backed_up_photos(limit=limit, offset=offset, device_id=device_id)


@router.get("/download/{photo_id}")
def download_photo(photo_id: int):
    """Download an original photo or video."""
    file_path, file_name = get_photo_download_path(photo_id)
    return FileResponse(path=file_path, filename=file_name)

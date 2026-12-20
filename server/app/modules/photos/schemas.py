from typing import List, Optional
from pydantic import BaseModel


class PhotoCheckRequest(BaseModel):
    device_id: str
    local_identifiers: List[str]


class PhotoCheckResponse(BaseModel):
    missing_identifiers: List[str]
    existing_count: int


class ChunkInitRequest(BaseModel):
    device_id: str
    local_identifier: str
    file_name: str
    total_size: int
    total_chunks: int
    taken_at: Optional[str] = None
    upload_id: Optional[str] = None


class ChunkInitResponse(BaseModel):
    upload_id: str
    uploaded_chunks: List[int]


class ChunkCompleteRequest(BaseModel):
    upload_id: str

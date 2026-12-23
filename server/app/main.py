import errno
from contextlib import asynccontextmanager
from fastapi import FastAPI
from fastapi.responses import JSONResponse

from app.modules.photos.models import init_photo_tables
from app.modules.photos.router import router as photos_router
from app.modules.system.router import router as system_router
from app.modules.files.router import router as files_router
from app.modules.drop.router import router as drop_router

@asynccontextmanager
async def lifespan(app: FastAPI):
    init_photo_tables()
    yield


app = FastAPI(title="Nestory API", version="0.1.0", lifespan=lifespan)

app.include_router(system_router, prefix="/api/v1")
app.include_router(photos_router, prefix="/api/v1")
app.include_router(files_router, prefix="/api/v1")
app.include_router(drop_router, prefix="/api/v1")

@app.exception_handler(PermissionError)
async def storage_denied(request, exc):
    return JSONResponse(status_code=403, content={"detail": "Check drive and folder permissions for the Mac service account."})

@app.exception_handler(OSError)
async def storage_failure(request, exc):
    if exc.errno in (errno.ENOSPC, errno.EDQUOT):
        return JSONResponse(status_code=507, content={"detail": "Not enough space on Mac"})
    if exc.errno == errno.EROFS:
        return JSONResponse(status_code=403, content={"detail": "Drive is read-only"})
    raise exc

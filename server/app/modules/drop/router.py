import json
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

import aiofiles
from fastapi import APIRouter, Body, Depends, File, HTTPException, UploadFile, status

from app.core.auth import verify_token
from app.core.config import settings
from app.core.persistence import publish, records_lock, write_json
from app.core.feed import append_feed_event, clear_feed, load_feed

router = APIRouter(
    prefix="/drop",
    tags=["Drop"],
    dependencies=[Depends(verify_token)],
)

_downloads = Path.home() / "Downloads"
DROP_DIR = _downloads / "NestoryDrop"
try:
    if not DROP_DIR.exists() and (_downloads / "MacMiniDrop").is_dir():
        DROP_DIR = _downloads / "MacMiniDrop"
except PermissionError:
    # Downloads access may be unavailable until the first authorized transfer.
    pass


def _inbox_path() -> Path:
    path = settings.LOCAL_DATA_DIR / "drop_inbox.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def _load_inbox() -> list:
    path = _inbox_path()
    if not path.exists():
        return []
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []


def _save_inbox(items: list) -> None:
    write_json(_inbox_path(), items)


def _notify_mac() -> None:
    """在 Mac 右上角弹出系统通知"""
    try:
        subprocess.run(
            [
                "osascript",
                "-e",
                'display notification "文件已保存至快传文件夹" with title "Nestory 隔空快传"',
            ],
            check=False,
        )
    except Exception:
        pass


@router.post("/send")
async def receive_drop(file: UploadFile = File(...)):
    """接收手机发来的照片或文件，保存到 Mac 的快传文件夹"""
    DROP_DIR.mkdir(parents=True, exist_ok=True)
    safe_name = Path(file.filename or "drop_file.bin").name

    tmp_path = DROP_DIR / f".{uuid.uuid4().hex}.uploading"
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

    final_path = publish(tmp_path, DROP_DIR / safe_name)
    _notify_mac()
    append_feed_event(
        direction="phone_to_mac",
        kind="file",
        title="隔空快传文件",
        content=final_path.name,
        file_path=str(final_path),
        file_size=file_size,
    )
    return {"status": "received", "file_name": final_path.name, "file_size": file_size}


@router.post("/send-text")
def receive_text_from_phone(content: str = Body(..., embed=True)):
    """手机端发送文字或链接到 Mac"""
    text = content.strip()
    if not text:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="内容不能为空")
    entry = append_feed_event(
        direction="phone_to_mac",
        kind="text",
        title="手机发送文本",
        content=text,
    )
    try:
        subprocess.run(
            [
                "osascript",
                "-e",
                'display notification "收到手机发来的文本消息" with title "Nestory 传输助手"',
            ],
            check=False,
        )
    except Exception:
        pass
    return entry


@router.post("/push-text")
def push_text_to_phone(content: str = Body(..., embed=True)):
    """Mac 端发送文字或链接到手机收件箱"""
    text = content.strip()
    if not text:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="内容不能为空")
    entry = {
        "id": uuid.uuid4().hex[:12],
        "content": text,
        "created_at": datetime.now(timezone.utc).isoformat(),
    }
    with records_lock:
        _save_inbox([entry, *_load_inbox()[:29]])
    append_feed_event(
        direction="mac_to_phone",
        kind="text",
        title="Mac 发送文本",
        content=text,
    )
    return entry


@router.get("/feed")
def get_transfer_feed(limit: int = 80):
    """获取传输助手时间线记录"""
    items = load_feed()
    return {"items": items[-limit:]}


@router.delete("/feed")
def clear_transfer_feed():
    """清空传输助手时间线"""
    clear_feed()
    return {"status": "cleared"}


@router.get("/inbox")
def get_inbox():
    """手机端获取 Mac 发来的文字/链接"""
    return {"items": _load_inbox()}


@router.delete("/inbox/{item_id}")
def delete_inbox_item(item_id: str):
    """删除收件箱中的指定条目"""
    with records_lock:
        items = [it for it in _load_inbox() if it.get("id") != item_id]
        _save_inbox(items)
    return {"status": "deleted", "id": item_id}

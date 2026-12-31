from __future__ import annotations

import os
import re
import io
import zipfile
from datetime import datetime
from pathlib import Path
from typing import Any

import httpx
from fastapi import Depends, FastAPI, File, Header, HTTPException, UploadFile, Body
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response

from .exporters import generate_excel_bytes, generate_word_bytes
from .importers import import_uploaded_file

SUPABASE_URL = os.getenv("SUPABASE_URL", "").rstrip("/")
SUPABASE_ANON_KEY = os.getenv("SUPABASE_ANON_KEY", "")
MAX_FILE_BYTES = int(os.getenv("MAX_IMPORT_FILE_BYTES", str(20 * 1024 * 1024)))
MAX_TOTAL_BYTES = int(os.getenv("MAX_IMPORT_TOTAL_BYTES", str(40 * 1024 * 1024)))
MAX_IMPORT_FILES = int(os.getenv("MAX_IMPORT_FILES", "50"))
ALLOWED_EXTENSIONS = {".pdf", ".xml", ".zip", ".xlsx", ".xlsm", ".csv", ".tsv", ".txt"}

origins = [
    item.strip()
    for item in os.getenv(
        "CORS_ORIGINS",
        "https://longak83.github.io,http://localhost:5500,http://127.0.0.1:5500",
    ).split(",")
    if item.strip()
]

app = FastAPI(
    title="Longit Travel Expense API",
    version="1.0.0",
    description="Authenticated invoice parsing and official document generation for Longit.",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=origins,
    allow_credentials=False,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "apikey"],
    expose_headers=["Content-Disposition"],
)


async def require_writer(authorization: str | None = Header(default=None)) -> dict[str, Any]:
    """Validate the Supabase access token and confirm Admin/Editor using the user's JWT.

    This service intentionally uses only the public anon key. It never needs a service-role key:
    authorization for database writes remains enforced by Supabase RLS in the browser client.
    """
    if not SUPABASE_URL or not SUPABASE_ANON_KEY:
        raise HTTPException(status_code=503, detail="API chưa được cấu hình SUPABASE_URL / SUPABASE_ANON_KEY.")
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Cần đăng nhập Longit để sử dụng chức năng này.")

    headers = {
        "apikey": SUPABASE_ANON_KEY,
        "Authorization": authorization,
        "Accept": "application/json",
    }
    timeout = httpx.Timeout(12.0, connect=5.0)
    async with httpx.AsyncClient(timeout=timeout) as client:
        try:
            user_response = await client.get(f"{SUPABASE_URL}/auth/v1/user", headers=headers)
        except httpx.HTTPError as exc:
            raise HTTPException(status_code=503, detail="Không kết nối được Supabase Auth.") from exc

        if user_response.status_code != 200:
            raise HTTPException(status_code=401, detail="Phiên đăng nhập không hợp lệ hoặc đã hết hạn.")

        user = user_response.json()
        user_id = user.get("id")
        if not user_id:
            raise HTTPException(status_code=401, detail="Không xác định được tài khoản đăng nhập.")

        try:
            role_response = await client.get(
                f"{SUPABASE_URL}/rest/v1/user_roles",
                params={"select": "role", "user_id": f"eq.{user_id}"},
                headers=headers,
            )
        except httpx.HTTPError as exc:
            raise HTTPException(status_code=503, detail="Không xác minh được quyền tài khoản.") from exc

        if role_response.status_code != 200:
            raise HTTPException(status_code=403, detail="Không có quyền truy cập phân hệ công tác phí.")

        roles = role_response.json()
        role = roles[0].get("role") if roles else None
        if role not in {"admin", "editor"}:
            raise HTTPException(status_code=403, detail="Phân hệ công tác phí chỉ dành cho Admin và Editor.")

    return {"id": user_id, "role": role}


@app.get("/health")
async def health() -> dict[str, Any]:
    return {
        "ok": True,
        "service": "longit-travel-expense-api",
        "version": "1.0.0",
        "supabase_configured": bool(SUPABASE_URL and SUPABASE_ANON_KEY),
    }


def validate_zip_bundle(raw_bytes: bytes) -> None:
    """Bound nested ZIP parsing and reject unsafe archive paths before the legacy parser reads them."""
    pending = [(raw_bytes, 0)]
    entry_count = 0
    expanded_bytes = 0
    while pending:
        archive_bytes, depth = pending.pop()
        if depth > 4:
            raise HTTPException(status_code=400, detail="ZIP lồng quá 4 cấp, từ chối xử lý.")
        try:
            archive = zipfile.ZipFile(io.BytesIO(archive_bytes))
        except zipfile.BadZipFile as exc:
            raise HTTPException(status_code=400, detail="Tệp ZIP bị lỗi hoặc không hợp lệ.") from exc
        with archive:
            for info in archive.infolist():
                entry_count += 1
                if entry_count > 300:
                    raise HTTPException(status_code=413, detail="ZIP chứa quá nhiều tệp (giới hạn 300).")
                if info.is_dir():
                    continue
                normalized = info.filename.replace("\\", "/")
                parts = [part for part in normalized.split("/") if part not in ("", ".")]
                if normalized.startswith("/") or ".." in parts or any(":" in part for part in parts):
                    raise HTTPException(status_code=400, detail="ZIP chứa đường dẫn tệp không an toàn.")
                if info.flag_bits & 0x1:
                    raise HTTPException(status_code=400, detail="ZIP có tệp mã hóa; vui lòng giải nén và gửi tệp gốc.")
                if info.file_size > 30 * 1024 * 1024:
                    raise HTTPException(status_code=413, detail="Một tệp trong ZIP vượt quá 30 MB.")
                expanded_bytes += info.file_size
                if expanded_bytes > 80 * 1024 * 1024:
                    raise HTTPException(status_code=413, detail="Tổng dung lượng giải nén ZIP vượt quá 80 MB.")
                if info.filename.lower().endswith(".zip"):
                    nested = archive.read(info)
                    pending.append((nested, depth + 1))


@app.post("/api/import/preview")
async def import_preview(
    files: list[UploadFile] = File(...),
    caller: dict[str, Any] = Depends(require_writer),
) -> dict[str, Any]:
    if not files:
        raise HTTPException(status_code=400, detail="Chưa chọn tệp cần đọc.")
    if len(files) > MAX_IMPORT_FILES:
        raise HTTPException(status_code=413, detail=f"Chỉ được import tối đa {MAX_IMPORT_FILES} tệp mỗi lần.")

    total_bytes = 0
    all_items: list[dict[str, Any]] = []
    all_errors: list[str] = []

    for uploaded in files:
        filename = Path(uploaded.filename or "file").name
        extension = Path(filename).suffix.lower()
        if extension not in ALLOWED_EXTENSIONS:
            all_errors.append(f"{filename}: Định dạng chưa hỗ trợ.")
            continue

        raw = await uploaded.read(MAX_FILE_BYTES + 1)
        if len(raw) > MAX_FILE_BYTES:
            all_errors.append(f"{filename}: Tệp vượt quá giới hạn {MAX_FILE_BYTES // (1024 * 1024)} MB.")
            continue
        total_bytes += len(raw)
        if total_bytes > MAX_TOTAL_BYTES:
            raise HTTPException(
                status_code=413,
                detail=f"Tổng dung lượng tệp vượt quá {MAX_TOTAL_BYTES // (1024 * 1024)} MB.",
            )

        if extension in {".zip", ".xlsx", ".xlsm"}:
            validate_zip_bundle(raw)
        items, errors = import_uploaded_file(filename, raw)
        for item in items:
            item["source_filename"] = filename
            item.setdefault("source_info", filename)
        all_items.extend(items)
        all_errors.extend(errors)

    return {
        "ok": True,
        "items": all_items,
        "errors": all_errors,
        "parsed_count": len(all_items),
        "caller_role": caller["role"],
    }


def _safe_filename(name: str) -> str:
    value = re.sub(r"[^A-Za-z0-9._-]+", "_", name).strip("._")
    return value or "Longit_Document"


def _file_response(content: bytes, content_type: str, filename: str) -> Response:
    safe = _safe_filename(filename)
    return Response(
        content=content,
        media_type=content_type,
        headers={
            "Content-Disposition": f'attachment; filename="{safe}"',
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
        },
    )


@app.post("/api/export/excel")
async def export_excel(
    payload: dict[str, Any] = Body(...),
    caller: dict[str, Any] = Depends(require_writer),
) -> Response:
    try:
        excel_bytes = generate_excel_bytes(payload)
    except Exception as exc:
        raise HTTPException(status_code=422, detail=f"Không tạo được bảng kê Excel: {exc}") from exc

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    return _file_response(
        excel_bytes,
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        f"BangKe_ThanhToan_{stamp}.xlsx",
    )


@app.post("/api/export/word")
async def export_word(
    payload: dict[str, Any] = Body(...),
    caller: dict[str, Any] = Depends(require_writer),
) -> Response:
    try:
        word_bytes = generate_word_bytes(payload)
    except Exception as exc:
        raise HTTPException(status_code=422, detail=f"Không tạo được giấy đề nghị thanh toán: {exc}") from exc

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    return _file_response(
        word_bytes,
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        f"GiayDeNghi_ThanhToan_AnUong_{stamp}.docx",
    )

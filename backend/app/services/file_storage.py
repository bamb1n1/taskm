"""
Сервис безопасного хранения вложений на локальном диске (Docker volume).

Обеспечивает:
- Защиту от Path Traversal (использование UUID-имен и resolve-проверок).
- Потоковую запись с подсчетом контрольной суммы SHA-256 и контролем максимального размера.
- Безопасную очистку временного/записанного файла при ошибках или удалении вложения.
"""
from __future__ import annotations

import hashlib
import logging
import re
import uuid
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import quote

import aiofiles
from fastapi import HTTPException, UploadFile, status

from app.core.config import settings

logger = logging.getLogger(__name__)

CHUNK_SIZE = 1024 * 1024  # 1 МБ
_SAFE_EXT_RE = re.compile(r"^\.[a-zA-Z0-9]{1,10}$")
_BLOCKED_UPLOAD_EXTENSIONS = frozenset({
    ".html", ".htm", ".xhtml", ".svg", ".js", ".mjs", ".cjs",
    ".php", ".jsp", ".asp", ".aspx", ".exe", ".dll", ".bat", ".cmd", ".ps1",
})


@dataclass(frozen=True)
class StoredFileInfo:
    """Результат успешного сохранения загруженного файла на диск."""
    original_filename: str
    stored_filename: str
    storage_path: str
    mime_type: str
    file_size_bytes: int
    sha256_hash: str


class FileStorageService:
    """Управление файлами вложений в локальной директории volume."""

    def __init__(self, base_dir: Path | None = None, max_size_bytes: int | None = None) -> None:
        self.base_dir = (base_dir or settings.attachments_dir).resolve()
        self.max_size_bytes = max_size_bytes or settings.max_attachment_size_bytes

    def ensure_base_dir(self) -> None:
        """Создает корневую директорию хранилища, если она отсутствует."""
        self.base_dir.mkdir(parents=True, exist_ok=True)

    @staticmethod
    def sanitize_original_filename(filename: str | None) -> str:
        """Очищает исходное имя файла от путей и управляющих символов."""
        if not filename:
            return "attachment.bin"
        # Берем только базовое имя (защита от Windows/Linux путей в имени)
        clean = Path(filename.replace("\\", "/")).name
        clean = re.sub(r"[\x00-\x1f\x7f]", "", clean).strip()
        return clean[:255] if clean else "attachment.bin"

    def resolve_safe_path(self, relative_path: str) -> Path:
        """
        Преобразует относительный путь из БД в абсолютный и проверяет,
        что он строго находится внутри self.base_dir.
        """
        candidate = (self.base_dir / relative_path).resolve()
        try:
            candidate.relative_to(self.base_dir)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Недопустимый путь к файлу вложения.",
            ) from exc
        return candidate

    async def save_upload(self, task_id: int, upload: UploadFile) -> StoredFileInfo:
        """
        Потоково сохраняет UploadFile в поддиректорию task_{task_id}/,
        проверяет лимит размера и вычисляет SHA-256.
        """
        self.ensure_base_dir()
        original_name = self.sanitize_original_filename(upload.filename)
        suffix = Path(original_name).suffix.lower()
        if suffix in _BLOCKED_UPLOAD_EXTENSIONS:
            await upload.close()
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Загрузка файлов с расширением '{suffix}' запрещена политикой безопасности.",
            )
        safe_suffix = suffix if _SAFE_EXT_RE.match(suffix) else ""
        stored_filename = f"{uuid.uuid4().hex}{safe_suffix}"
        relative_path = f"task_{task_id}/{stored_filename}"
        abs_path = self.resolve_safe_path(relative_path)
        abs_path.parent.mkdir(parents=True, exist_ok=True)

        hasher = hashlib.sha256()
        total_bytes = 0
        try:
            async with aiofiles.open(abs_path, "wb") as out_file:
                while True:
                    chunk = await upload.read(CHUNK_SIZE)
                    if not chunk:
                        break
                    total_bytes += len(chunk)
                    if total_bytes > self.max_size_bytes:
                        raise HTTPException(
                            status_code=413,
                            detail=(
                                f"Файл превышает максимально допустимый размер "
                                f"({self.max_size_bytes // (1024 * 1024)} МБ)."
                            ),
                        )
                    hasher.update(chunk)
                    await out_file.write(chunk)
            if total_bytes == 0:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Нельзя загрузить пустой файл (0 байт).",
                )
        except Exception:
            # Удаляем частично записанный файл при любой ошибке
            if abs_path.exists():
                try:
                    abs_path.unlink()
                except OSError:
                    logger.warning("Не удалось удалить неполный файл: %s", abs_path)
            raise
        finally:
            await upload.close()

        mime_type = (upload.content_type or "application/octet-stream")[:127]
        return StoredFileInfo(
            original_filename=original_name,
            stored_filename=stored_filename,
            storage_path=relative_path,
            mime_type=mime_type,
            file_size_bytes=total_bytes,
            sha256_hash=hasher.hexdigest(),
        )

    def delete_file(self, relative_path: str) -> None:
        """Безопасно удаляет файл с диска (игнорирует отсутствие файла)."""
        try:
            abs_path = self.resolve_safe_path(relative_path)
            if abs_path.exists() and abs_path.is_file():
                abs_path.unlink()
        except Exception:
            logger.exception("Ошибка при удалении файла вложения: %s", relative_path)

    @staticmethod
    def build_content_disposition(original_filename: str) -> str:
        """Формирует заголовок Content-Disposition с поддержкой кириллицы (RFC 5987)."""
        ascii_fallback = re.sub(r"[^\x20-\x7e]", "_", original_filename).replace('"', "'")
        encoded = quote(original_filename, safe="")
        return f'attachment; filename="{ascii_fallback}"; filename*=UTF-8\'\'{encoded}'


file_storage = FileStorageService()

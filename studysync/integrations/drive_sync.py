"""Google Drive senkronizasyonu ve eski çıktıları Archive/Silinecekler altına taşıma modülü."""

from __future__ import annotations

import json
import shutil
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

from studysync.models import DriveSyncResult

DriveApiTransportFn = Callable[[str, str, dict[str, str], bytes | None], dict[str, Any]]


def _sanitize_folder_name(name: str) -> str:
    cleaned = "".join(ch if ch.isalnum() or ch in (" ", "-", "_") else "_" for ch in name)
    return cleaned.strip() or "Ders"


class GoogleDriveSync:
    """Çıktıları Drive ders klasörüne yükler; eski geçici dosyaları `Archive/Silinecekler` klasörüne taşır."""

    def __init__(
        self,
        root_dir: Path | str | None = None,
        api_transport: DriveApiTransportFn | None = None,
        access_token: str | None = None,
    ) -> None:
        self.root_dir = Path(root_dir) if root_dir is not None else None
        self._api_transport = api_transport
        self.access_token = access_token

    def sync_files(
        self,
        course_name: str,
        files: list[Path | str],
    ) -> DriveSyncResult:
        """Verilen dosyaları ders klasörüne kopyalar/yükler ve eskileri arşivler."""
        safe_course = _sanitize_folder_name(course_name)
        if self._api_transport is not None:
            return self._sync_via_drive_api(safe_course, [Path(f) for f in files])
        if self.root_dir is None:
            raise ValueError("GoogleDriveSync için `root_dir` veya `api_transport` gereklidir.")
        return self._sync_local_drive_mirror(safe_course, [Path(f) for f in files])

    def _sync_local_drive_mirror(
        self,
        safe_course: str,
        files: list[Path],
    ) -> DriveSyncResult:
        assert self.root_dir is not None
        course_dir = self.root_dir / "StudySync" / safe_course
        course_dir.mkdir(parents=True, exist_ok=True)
        archive_base = course_dir / "Archive" / "Silinecekler"

        archived: list[str] = []
        existing_files = [
            item
            for item in sorted(course_dir.iterdir())
            if item.is_file() and item.name != "Archive"
        ]
        if existing_files:
            stamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S_%f")
            archive_slot = archive_base / stamp
            archive_slot.mkdir(parents=True, exist_ok=True)
            for old_file in existing_files:
                dest = archive_slot / old_file.name
                shutil.move(str(old_file), str(dest))
                archived.append(str(dest))

        uploaded: list[str] = []
        for src in files:
            if not src.exists():
                continue
            dest = course_dir / src.name
            shutil.copy2(src, dest)
            uploaded.append(str(dest))

        return DriveSyncResult(
            course_folder=str(course_dir),
            uploaded_files=uploaded,
            archived_files=archived,
        )

    def _sync_via_drive_api(
        self,
        safe_course: str,
        files: list[Path],
    ) -> DriveSyncResult:
        assert self._api_transport is not None
        headers = {"Authorization": f"Bearer {self.access_token or ''}"}

        folder_resp = self._api_transport(
            "POST",
            "https://www.googleapis.com/drive/v3/files",
            {**headers, "Content-Type": "application/json"},
            json.dumps(
                {
                    "name": safe_course,
                    "mimeType": "application/vnd.google-apps.folder",
                }
            ).encode("utf-8"),
        )
        folder_id = str(folder_resp.get("id") or safe_course)

        existing_resp = self._api_transport(
            "GET",
            f"https://www.googleapis.com/drive/v3/files?q='{folder_id}'+in+parents+and+trashed=false",
            headers,
            None,
        )
        archived: list[str] = []
        for old_item in existing_resp.get("files", []) or []:
            old_id = str(old_item.get("id") or "")
            if not old_id:
                continue
            self._api_transport(
                "PATCH",
                f"https://www.googleapis.com/drive/v3/files/{old_id}?addParents=Archive_Silinecekler&removeParents={folder_id}",
                headers,
                b"{}",
            )
            archived.append(str(old_item.get("name") or old_id))

        uploaded: list[str] = []
        for src in files:
            if not src.exists():
                continue
            up_resp = self._api_transport(
                "POST",
                f"https://www.googleapis.com/upload/drive/v3/files?uploadType=media&name={src.name}&parents={folder_id}",
                {**headers, "Content-Type": "application/octet-stream"},
                src.read_bytes(),
            )
            uploaded.append(str(up_resp.get("id") or src.name))

        return DriveSyncResult(
            course_folder=f"gdrive://{folder_id}/{safe_course}",
            uploaded_files=uploaded,
            archived_files=archived,
        )

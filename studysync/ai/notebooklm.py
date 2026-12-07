"""Resmi Google Gemini Notebook (eski adıyla NotebookLM) REST API istemcisi."""

from __future__ import annotations

import json
import mimetypes
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Callable

from studysync.ai.base import (
    build_synthesis_prompt,
    format_diff_context_markdown,
    parse_bundle_from_text,
)
from studysync.models import (
    DiffResult,
    LmsSnapshot,
    NotebookSyncResult,
    ParsedNotebook,
    StudyBundle,
)

# (method, url, headers, body_bytes_or_none) -> (status_code, response_body_dict)
NotebookTransportFn = Callable[
    [str, str, dict[str, str], bytes | None],
    tuple[int, dict[str, Any]],
]

_API_ROOT = "https://notebook.googleapis.com/v1"
_UPLOAD_ROOT = "https://notebook.googleapis.com/upload/v1"


class NotebookApiError(RuntimeError):
    """Gemini Notebook API hatalarını kullanıcı dostu Türkçe mesajlarla sarar."""

    def __init__(self, message: str, status_code: int = 0) -> None:
        super().__init__(message)
        self.status_code = status_code


def _default_notebook_transport(
    method: str,
    url: str,
    headers: dict[str, str],
    body: bytes | None,
) -> tuple[int, dict[str, Any]]:
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30.0) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            return int(resp.status), json.loads(raw) if raw.strip() else {}
    except urllib.error.HTTPError as err:
        raw = err.read().decode("utf-8", errors="replace") if err.fp else ""
        try:
            parsed = json.loads(raw) if raw.strip() else {}
        except json.JSONDecodeError:
            parsed = {"error": {"message": raw}}
        return int(err.code), parsed


def _translate_api_error(status: int, payload: dict[str, Any]) -> NotebookApiError:
    err_obj = payload.get("error") if isinstance(payload.get("error"), dict) else {}
    msg = str(err_obj.get("message") or payload.get("message") or str(payload))
    details = json.dumps(payload, ensure_ascii=False)

    if status == 403 and "WORKSPACE_ACCOUNT_NOT_SUPPORTED" in details:
        return NotebookApiError(
            "Gemini Notebook API Public Preview şu an Google Workspace (@okul.edu.tr) "
            "hesaplarını desteklemiyor. Lütfen kişisel bir Google hesabıyla (@gmail.com) "
            "oturum açın.",
            status_code=status,
        )
    if status == 404 and "Account not found" in details:
        return NotebookApiError(
            "Bu Google hesabı daha önce Gemini Notebook'a giriş yapmamış. "
            "Lütfen önce tarayıcıda https://notebook.google/ adresini bir kez açıp "
            "oturum açtıktan sonra tekrar deneyin.",
            status_code=status,
        )
    if status in (401, 403):
        return NotebookApiError(
            f"OAuth2 yetkilendirme hatası (HTTP {status}). Token süresi dolmuş veya "
            "`https://www.googleapis.com/auth/notebook` scope'u eksik olabilir. "
            f"Detay: {msg}",
            status_code=status,
        )
    if status == 429:
        return NotebookApiError(
            "Gemini Notebook API hız/kota sınırı aşıldı (CreateSource/UploadSource "
            "kullanıcı başına dakikada 20 istekle sınırlıdır). Biraz bekleyip tekrar deneyin.",
            status_code=status,
        )
    return NotebookApiError(
        f"Gemini Notebook API hatası (HTTP {status}): {msg}",
        status_code=status,
    )


class GeminiNotebookClient:
    """Resmi `notebook.googleapis.com/v1` API istemcisi (OAuth 2.0 Bearer).

    Not: Google'ın mevcut Public Preview API'si notebook oluşturma ve kaynak ekleme
    (`CreateSource` / `UploadSource`) işlemlerini destekler; doğrudan soru-cevap
    henüz Google yol haritasındadır. Bu yüzden StudySync kaynakları otomatik yükler,
    hazır promptu döndürür ve `ingest_notebook_export()` ile çıktıyı ayrıştırır.
    """

    def __init__(
        self,
        access_token: str,
        project_id: str | None = None,
        transport: NotebookTransportFn | None = None,
        sleep_fn: Callable[[float], None] | None = None,
    ) -> None:
        self.access_token = access_token
        self.project_id = project_id
        self._transport = transport or _default_notebook_transport
        self._sleep = sleep_fn or time.sleep

    def _headers(self, content_type: str | None = "application/json") -> dict[str, str]:
        headers = {"Authorization": f"Bearer {self.access_token}"}
        if content_type:
            headers["Content-Type"] = content_type
        if self.project_id:
            headers["x-goog-user-project"] = self.project_id
        return headers

    def _request_json(
        self,
        method: str,
        url: str,
        body_dict: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        body_bytes = (
            json.dumps(body_dict, ensure_ascii=False).encode("utf-8")
            if body_dict is not None
            else None
        )
        status, payload = self._transport(
            method, url, self._headers("application/json" if body_bytes else None), body_bytes
        )
        if status >= 400:
            raise _translate_api_error(status, payload)
        return payload

    def list_notebooks(self, page_size: int = 20) -> list[dict[str, Any]]:
        url = f"{_API_ROOT}/notebooks?pageSize={page_size}"
        data = self._request_json("GET", url)
        return list(data.get("notebooks") or [])

    def find_or_create_notebook(self, display_name: str) -> dict[str, Any]:
        target_lower = display_name.strip().lower()
        for nb in self.list_notebooks(page_size=50):
            name_val = str(nb.get("displayName") or nb.get("display_name") or "").strip()
            if name_val.lower() == target_lower:
                return nb
        return self._request_json(
            "POST",
            f"{_API_ROOT}/notebooks",
            {"display_name": display_name.strip()},
        )

    def add_text_source(
        self,
        notebook_name: str,
        title: str,
        markdown_text: str,
    ) -> dict[str, Any]:
        """CreateSource ile Markdown/düz metin kaynağı ekler."""
        url = f"{_API_ROOT}/{notebook_name.lstrip('/')}/sources"
        payload = {
            "display_name": title,
            "text_content": {
                "content": markdown_text,
            },
        }
        return self._request_json("POST", url, payload)

    def upload_file_source(
        self,
        notebook_name: str,
        file_path: Path,
        display_name: str | None = None,
    ) -> dict[str, Any]:
        """UploadSource (uploadType=media) ile dosya yükler ve `{'source': {...}}` zarfını çözer."""
        path = Path(file_path)
        raw_bytes = path.read_bytes()
        mime_type, _ = mimetypes.guess_type(str(path))
        content_type = mime_type or (
            "text/markdown" if path.suffix.lower() == ".md" else "application/octet-stream"
        )
        source_title = display_name or path.name
        query = urllib.parse.urlencode(
            {
                "uploadType": "media",
                "source.displayName": source_title,
            }
        )
        url = f"{_UPLOAD_ROOT}/{notebook_name.lstrip('/')}/sources:upload?{query}"
        status, payload = self._transport(
            "POST", url, self._headers(content_type), raw_bytes
        )
        if status >= 400:
            raise _translate_api_error(status, payload)
        # UploadSource yanıtı {"source": {...}} içine sarılı gelir
        if isinstance(payload.get("source"), dict):
            return dict(payload["source"])
        return payload

    def wait_until_active(
        self,
        source_name: str,
        timeout_s: float = 60.0,
        poll_interval_s: float = 2.0,
    ) -> dict[str, Any]:
        """Kaynağın PROCESSING -> ACTIVE olmasını bekler."""
        deadline = time.monotonic() + timeout_s
        url = f"{_API_ROOT}/{source_name.lstrip('/')}"
        while True:
            source = self._request_json("GET", url)
            state = str(source.get("state") or "").upper()
            if state == "ACTIVE":
                return source
            if state == "FAILED":
                reason = source.get("error") or source.get("failureReason") or "Bilinmeyen hata"
                raise NotebookApiError(
                    f"Gemini Notebook kaynak işleme başarısız oldu: {reason}",
                    status_code=500,
                )
            if time.monotonic() >= deadline:
                raise TimeoutError(
                    f"Kaynak '{source_name}' {timeout_s}s içinde ACTIVE durumuna geçmedi."
                )
            self._sleep(poll_interval_s)

    def push_course_bundle(
        self,
        notebook: ParsedNotebook,
        diff: DiffResult,
        lms: LmsSnapshot | None = None,
        wait_active: bool = True,
    ) -> NotebookSyncResult:
        """Seçili ders notlarını ve LMS özetini dersin Gemini Notebook'una yükler."""
        course_name = notebook.course_name or notebook.title
        nb_resource = self.find_or_create_notebook(course_name)
        notebook_name = str(nb_resource.get("name") or "")
        notebook_id = notebook_name.rsplit("/", 1)[-1] if "/" in notebook_name else notebook_name
        notebook_url = f"https://notebook.google/notebook/{notebook_id}"

        markdown_doc = format_diff_context_markdown(diff, notebook, lms=lms)
        source_title = f"{course_name} — StudySync Senkronizasyonu"
        created_source = self.add_text_source(notebook_name, source_title, markdown_doc)
        source_name = str(created_source.get("name") or "")
        final_state = str(created_source.get("state") or "PROCESSING")

        if wait_active and source_name and final_state != "ACTIVE":
            polled = self.wait_until_active(source_name)
            final_state = str(polled.get("state") or "ACTIVE")

        recommended_prompt = build_synthesis_prompt(
            diff=diff, notebook=notebook, lms=lms, socratic_mode=True
        )

        return NotebookSyncResult(
            notebook_name=notebook_name,
            notebook_id=notebook_id,
            notebook_url=notebook_url,
            uploaded_sources=[
                {
                    "name": source_name,
                    "title": source_title,
                    "state": final_state,
                }
            ],
            recommended_prompt=recommended_prompt,
        )

    @staticmethod
    def ingest_notebook_export(
        exported_text: str,
        course_name: str,
        notebook_url: str | None = None,
    ) -> StudyBundle:
        """Kullanıcının Gemini Notebook'tan kopyaladığı Study Guide / Chat çıktısını StudyBundle'a dönüştürür."""
        bundle = parse_bundle_from_text(
            exported_text, course_name=course_name, verify_math=True
        )
        if notebook_url:
            bundle.notebooklm_url = notebook_url
        return bundle

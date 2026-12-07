"""Evrensel LMS adaptör tabanı, oturum düşmesi kurtarma ve topluluk config yükleyici."""

from __future__ import annotations

import json
import re
import urllib.error
import urllib.request
from abc import ABC, abstractmethod
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Sequence, TypeVar

from studysync.models import (
    LmsAnnouncement,
    LmsConfig,
    LmsDeadline,
    LmsResource,
    LmsSnapshot,
)

HttpGetFn = Callable[[str, dict[str, str]], tuple[int, dict[str, str], str]]
TItem = TypeVar("TItem", LmsAnnouncement, LmsResource)

_LOGIN_MARKERS = ("/portal/login", "/cas/login", "shibboleth", "account/logon", "login/index.php")
_TURKISH_DEADLINE_RE = re.compile(
    r"(?P<label>son\s*teslim|teslim\s*tarihi|ödev|odev|quiz|vize|ara\s*sınav|final|sınav)?"
    r"[^0-9\n]{0,30}"
    r"(?P<day>\d{1,2})[./-](?P<month>\d{1,2})[./-](?P<year>20\d{2})"
    r"(?:\s*(?:saat\s*)?(?P<hour>\d{1,2})[:.](?P<minute>\d{2}))?",
    re.IGNORECASE,
)
_ISO_DEADLINE_RE = re.compile(
    r"(?P<label>son\s*teslim|teslim|ödev|odev|quiz|vize|final|sınav)?[^0-9\n]{0,25}"
    r"(?P<year>20\d{2})-(?P<month>\d{2})-(?P<day>\d{2})"
    r"(?:[T\s](?P<hour>\d{2}):(?P<minute>\d{2}))?",
    re.IGNORECASE,
)


class LmsAuthExpiredError(RuntimeError):
    """LMS oturum çerezi/token'ı geçersiz veya login ekranına yönlendirildi."""

    def __init__(
        self,
        message: str,
        login_url: str,
        university_id: str = "",
    ) -> None:
        super().__init__(message)
        self.login_url = login_url
        self.university_id = university_id


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # type: ignore[override]
        return None


def urllib_http_get(
    url: str,
    headers: dict[str, str],
    timeout_s: float = 15.0,
) -> tuple[int, dict[str, str], str]:
    """Standart kütüphane ile yönlendirmeleri yakalayan HTTP GET istemcisi."""
    opener = urllib.request.build_opener(_NoRedirectHandler())
    req = urllib.request.Request(url, headers=headers, method="GET")
    try:
        with opener.open(req, timeout=timeout_s) as resp:
            resp_headers = {k: v for k, v in resp.headers.items()}
            body = resp.read().decode("utf-8", errors="replace")
            return int(resp.status), resp_headers, body
    except urllib.error.HTTPError as err:
        resp_headers = {k: v for k, v in (err.headers.items() if err.headers else [])}
        body = err.read().decode("utf-8", errors="replace") if err.fp else ""
        return int(err.code), resp_headers, body


def _is_login_response(status: int, headers: dict[str, str], body: str) -> bool:
    if status in (401, 403):
        return True
    lower_headers = {k.lower(): v for k, v in headers.items()}
    location = lower_headers.get("location", "").lower()
    if status in (301, 302, 303, 307, 308) and any(m in location for m in _LOGIN_MARKERS):
        return True
    if "login" in location and status in (301, 302, 303, 307, 308):
        return True
    body_lower = body.lower()
    if "<html" in body_lower and (
        'type="password"' in body_lower
        or "type='password'" in body_lower
        or "cas login" in body_lower
        or "/portal/login" in body_lower
    ):
        return True
    return False


def _infer_deadline_kind(text: str) -> str:
    lower = text.lower()
    if "vize" in lower or "ara sınav" in lower or "midterm" in lower:
        return "midterm"
    if "final" in lower:
        return "final"
    if "quiz" in lower:
        return "quiz"
    if "ödev" in lower or "odev" in lower or "teslim" in lower or "homework" in lower:
        return "homework"
    return "other"


def extract_deadlines_from_text(
    text: str,
    title: str = "",
    course: str = "",
    url: str | None = None,
) -> list[LmsDeadline]:
    """Türkçe duyuru/içerik metinlerinden ödev ve sınav tarihlerini ayıklar."""
    deadlines: list[LmsDeadline] = []
    combined = f"{title}\n{text}".strip()
    seen_keys: set[tuple[str, str]] = set()

    for match in _TURKISH_DEADLINE_RE.finditer(combined):
        day = int(match.group("day"))
        month = int(match.group("month"))
        year = int(match.group("year"))
        hour = int(match.group("hour") or 23)
        minute = int(match.group("minute") or 59)
        try:
            due_at = datetime(year, month, day, hour, minute, tzinfo=timezone.utc)
        except ValueError:
            continue
        label = (match.group("label") or "").strip()
        context = f"{label} {title}".strip() or title or "Teslim Tarihi"
        kind = _infer_deadline_kind(f"{label} {title} {text}")
        key = (context, due_at.isoformat())
        if key not in seen_keys:
            seen_keys.add(key)
            deadlines.append(
                LmsDeadline(
                    title=title or context,
                    course=course,
                    due_at=due_at,
                    kind=kind,  # type: ignore[arg-type]
                    url=url,
                )
            )

    for match in _ISO_DEADLINE_RE.finditer(combined):
        year = int(match.group("year"))
        month = int(match.group("month"))
        day = int(match.group("day"))
        hour = int(match.group("hour") or 23)
        minute = int(match.group("minute") or 59)
        try:
            due_at = datetime(year, month, day, hour, minute, tzinfo=timezone.utc)
        except ValueError:
            continue
        label = (match.group("label") or "").strip()
        context = f"{label} {title}".strip() or title or "Teslim Tarihi"
        kind = _infer_deadline_kind(f"{label} {title} {text}")
        key = (context, due_at.isoformat())
        if key not in seen_keys:
            seen_keys.add(key)
            deadlines.append(
                LmsDeadline(
                    title=title or context,
                    course=course,
                    due_at=due_at,
                    kind=kind,  # type: ignore[arg-type]
                    url=url,
                )
            )

    return deadlines


class BaseLmsAdapter(ABC):
    """Tüm üniversite LMS adaptörlerinin soyut temel sınıfı."""

    def __init__(
        self,
        config: LmsConfig,
        http_get: HttpGetFn | None = None,
    ) -> None:
        self.config = config
        self._http_get: HttpGetFn = http_get or urllib_http_get

    @property
    def login_url(self) -> str:
        login_path = self.config.endpoints.get("login", "/login")
        if login_path.startswith(("http://", "https://")):
            return login_path
        return f"{self.config.base_url.rstrip('/')}/{login_path.lstrip('/')}"

    def build_url(self, endpoint_or_path: str) -> str:
        if endpoint_or_path.startswith(("http://", "https://")):
            return endpoint_or_path
        return f"{self.config.base_url.rstrip('/')}/{endpoint_or_path.lstrip('/')}"

    @staticmethod
    def build_auth_headers(
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
    ) -> dict[str, str]:
        headers: dict[str, str] = {"Accept": "application/json, text/html;q=0.9"}
        if isinstance(cookies, dict) and cookies:
            headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in cookies.items())
        elif isinstance(cookies, str) and cookies.strip():
            headers["Cookie"] = cookies.strip()
        if token:
            headers["Authorization"] = f"Bearer {token}"
        return headers

    def request_text(
        self,
        url: str,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
    ) -> str:
        headers = self.build_auth_headers(cookies=cookies, token=token)
        status, resp_headers, body = self._http_get(url, headers)
        if _is_login_response(status, resp_headers, body):
            raise LmsAuthExpiredError(
                f"{self.config.university_name} oturumu sona ermiş (HTTP {status}). "
                f"Lütfen WebView üzerinden yeniden giriş yapın: {self.login_url}",
                login_url=self.login_url,
                university_id=self.config.university_id,
            )
        if status >= 400:
            raise RuntimeError(f"LMS isteği başarısız (HTTP {status}): {url}")
        return body

    def request_json(
        self,
        url: str,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
    ) -> Any:
        body = self.request_text(url, cookies=cookies, token=token)
        try:
            return json.loads(body)
        except json.JSONDecodeError as exc:
            raise LmsAuthExpiredError(
                f"{self.config.university_name} JSON yerine HTML/beklenmeyen yanıt döndü; "
                f"oturum yenileme gerekebilir.",
                login_url=self.login_url,
                university_id=self.config.university_id,
            ) from exc

    def filter_recent(
        self,
        items: Sequence[TItem],
        lookback_hours: int | None = None,
        now: datetime | None = None,
    ) -> list[TItem]:
        """Son N saat içinde eklenen/güncellenen duyuru ve kaynakları filtreler."""
        hours = lookback_hours if lookback_hours is not None else self.config.lookback_hours
        ref_now = now or datetime.now(timezone.utc)
        if ref_now.tzinfo is None:
            ref_now = ref_now.replace(tzinfo=timezone.utc)
        cutoff = ref_now - timedelta(hours=hours)

        recent: list[TItem] = []
        for item in items:
            if isinstance(item, LmsAnnouncement):
                ts = (
                    item.published_at
                    if item.published_at.tzinfo
                    else item.published_at.replace(tzinfo=timezone.utc)
                )
                if ts >= cutoff:
                    recent.append(item)
            elif isinstance(item, LmsResource):
                if item.updated_at is None:
                    recent.append(item)
                else:
                    ts = (
                        item.updated_at
                        if item.updated_at.tzinfo
                        else item.updated_at.replace(tzinfo=timezone.utc)
                    )
                    if ts >= cutoff:
                        recent.append(item)
        return recent

    @staticmethod
    def match_resources_by_topic(
        resources: list[LmsResource],
        keywords: list[str],
    ) -> list[LmsResource]:
        """Ders notunda işlenen konu anahtar kelimeleriyle eşleşen LMS kaynaklarını/çıkmış soruları öne çıkarır."""
        cleaned = [kw.strip().lower() for kw in keywords if kw.strip()]
        if not cleaned:
            return resources
        matched = [
            res
            for res in resources
            if any(
                kw in res.title.lower() or kw in res.course.lower() or kw in res.url.lower()
                for kw in cleaned
            )
        ]
        return matched

    @abstractmethod
    def fetch_snapshot(
        self,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
        now: datetime | None = None,
    ) -> LmsSnapshot:
        """Üniversite LMS'inden güncel duyuru, kaynak ve teslim tarihlerini çeker."""


def load_university_config(path: Path | str) -> LmsConfig:
    """Tek bir üniversite JSON şemasını LmsConfig olarak yükler."""
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    return LmsConfig.model_validate(raw)


def _find_university_configs_dir(configs_dir: Path | None = None) -> Path:
    if configs_dir is not None:
        return Path(configs_dir)
    repo_root_candidate = Path(__file__).resolve().parents[2] / "university_configs"
    if repo_root_candidate.exists():
        return repo_root_candidate
    cwd_candidate = Path.cwd() / "university_configs"
    return cwd_candidate


def list_bundled_universities(configs_dir: Path | None = None) -> list[LmsConfig]:
    """Repodaki tüm hazır üniversite LMS yapılandırmalarını yükler."""
    root = _find_university_configs_dir(configs_dir)
    if not root.exists():
        return []
    configs: list[LmsConfig] = []
    for json_path in sorted(root.rglob("*.json")):
        configs.append(load_university_config(json_path))
    return configs

"""Moodle ve Canvas LMS adaptörleri (REST API + WebView çerez desteği)."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any
from urllib.parse import urlencode

from studysync.lms_adapters.base import BaseLmsAdapter, extract_deadlines_from_text
from studysync.models import (
    LmsAnnouncement,
    LmsDeadline,
    LmsResource,
    LmsSnapshot,
)


def _parse_iso_or_epoch(raw: Any) -> datetime | None:
    if raw is None:
        return None
    if isinstance(raw, (int, float)):
        ts = float(raw)
        if ts > 1e12:
            ts /= 1000.0
        return datetime.fromtimestamp(ts, tz=timezone.utc)
    if isinstance(raw, str) and raw.strip():
        text = raw.strip()
        if text.endswith("Z"):
            text = text[:-1] + "+00:00"
        try:
            dt = datetime.fromisoformat(text)
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


class MoodleAdapter(BaseLmsAdapter):
    """Moodle Web Services REST API ve oturum çerezli adaptör."""

    def _ws_url(self, wsfunction: str, token: str | None, extra: dict[str, Any] | None = None) -> str:
        endpoint = self.config.endpoints.get("rest", "/webservice/rest/server.php")
        params: dict[str, Any] = {
            "wsfunction": wsfunction,
            "moodlewsrestformat": "json",
        }
        if token:
            params["wstoken"] = token
        if extra:
            params.update(extra)
        return f"{self.build_url(endpoint)}?{urlencode(params)}"

    def fetch_snapshot(
        self,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
        now: datetime | None = None,
    ) -> LmsSnapshot:
        ref_now = now or datetime.now(timezone.utc)
        site_info = self.request_json(
            self._ws_url("core_webservice_get_site_info", token),
            cookies=cookies,
            token=None,
        )
        user_id = site_info.get("userid")
        courses = []
        if user_id:
            courses = self.request_json(
                self._ws_url("core_enrol_get_users_courses", token, {"userid": user_id}),
                cookies=cookies,
                token=None,
            )

        announcements: list[LmsAnnouncement] = []
        resources: list[LmsResource] = []
        deadlines: list[LmsDeadline] = []

        for course in courses if isinstance(courses, list) else []:
            course_id = course.get("id")
            course_name = str(course.get("fullname") or course.get("shortname") or course_id)
            if not course_id:
                continue
            contents = self.request_json(
                self._ws_url("core_course_get_contents", token, {"courseid": course_id}),
                cookies=cookies,
                token=None,
            )
            if isinstance(contents, list):
                for section in contents:
                    for mod in section.get("modules", []):
                        for file_info in mod.get("contents", []):
                            file_url = file_info.get("fileurl")
                            if not file_url:
                                continue
                            resources.append(
                                LmsResource(
                                    resource_id=str(mod.get("id") or file_url),
                                    title=str(file_info.get("filename") or mod.get("name") or "Materyal"),
                                    course=course_name,
                                    url=str(file_url),
                                    mime_type=str(file_info.get("mimetype") or "application/octet-stream"),
                                    updated_at=_parse_iso_or_epoch(file_info.get("timemodified")),
                                )
                            )

        recent_announcements = self.filter_recent(announcements, now=ref_now)
        recent_resources = self.filter_recent(resources, now=ref_now)
        return LmsSnapshot(
            university_id=self.config.university_id,
            fetched_at=ref_now,
            announcements=recent_announcements,
            resources=recent_resources,
            deadlines=deadlines,
        )


class CanvasAdapter(BaseLmsAdapter):
    """Canvas LMS `/api/v1` REST API adaptörü."""

    def fetch_snapshot(
        self,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
        now: datetime | None = None,
    ) -> LmsSnapshot:
        ref_now = now or datetime.now(timezone.utc)
        courses_url = self.build_url(self.config.endpoints.get("courses", "/api/v1/courses"))
        courses_raw = self.request_json(courses_url, cookies=cookies, token=token)
        courses = courses_raw if isinstance(courses_raw, list) else []

        course_map = {
            f"course_{c['id']}": str(c.get("name") or c.get("course_code") or c["id"])
            for c in courses
            if isinstance(c, dict) and c.get("id") is not None
        }

        announcements: list[LmsAnnouncement] = []
        if course_map:
            context_params = "&".join(f"context_codes[]={code}" for code in course_map)
            ann_base = self.build_url(
                self.config.endpoints.get("announcements", "/api/v1/announcements")
            )
            sep = "&" if "?" in ann_base else "?"
            ann_raw = self.request_json(
                f"{ann_base}{sep}{context_params}", cookies=cookies, token=token
            )
            if isinstance(ann_raw, list):
                for entry in ann_raw:
                    published = (
                        _parse_iso_or_epoch(entry.get("posted_at") or entry.get("created_at"))
                        or ref_now
                    )
                    course_code = str(entry.get("context_code") or "")
                    announcements.append(
                        LmsAnnouncement(
                            announcement_id=str(entry.get("id") or ""),
                            title=str(entry.get("title") or "Duyuru"),
                            body=str(entry.get("message") or ""),
                            course=course_map.get(course_code, course_code),
                            published_at=published,
                            url=entry.get("html_url"),
                        )
                    )

        recent_announcements = self.filter_recent(announcements, now=ref_now)
        deadlines: list[LmsDeadline] = []
        for ann in recent_announcements:
            deadlines.extend(
                extract_deadlines_from_text(
                    ann.body, title=ann.title, course=ann.course, url=ann.url
                )
            )

        return LmsSnapshot(
            university_id=self.config.university_id,
            fetched_at=ref_now,
            announcements=recent_announcements,
            resources=[],
            deadlines=deadlines,
        )

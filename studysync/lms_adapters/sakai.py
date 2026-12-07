"""Sakai LMS adaptörü (İKÜ CATS ve benzeri Sakai /direct API'leri)."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

from studysync.lms_adapters.base import BaseLmsAdapter, extract_deadlines_from_text
from studysync.models import (
    LmsAnnouncement,
    LmsDeadline,
    LmsResource,
    LmsSnapshot,
)


def _parse_sakai_timestamp(raw: Any) -> datetime | None:
    if raw is None:
        return None
    if isinstance(raw, (int, float)):
        ts = float(raw)
        if ts > 1e12:
            ts /= 1000.0
        return datetime.fromtimestamp(ts, tz=timezone.utc)
    if isinstance(raw, dict) and "time" in raw:
        return _parse_sakai_timestamp(raw["time"])
    if isinstance(raw, str):
        text = raw.strip()
        if text.endswith("Z"):
            text = text[:-1] + "+00:00"
        try:
            dt = datetime.fromisoformat(text)
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


class SakaiAdapter(BaseLmsAdapter):
    """Sakai tabanlı LMS'ler (ör. https://cats.iku.edu.tr) için adaptör."""

    @staticmethod
    def parse_sites_payload(payload: dict[str, Any]) -> list[dict[str, str]]:
        sites: list[dict[str, str]] = []
        for entry in payload.get("site_collection", []):
            site_id = str(entry.get("id") or entry.get("entityId") or "").strip()
            title = str(
                entry.get("title") or entry.get("entityTitle") or site_id
            ).strip()
            if site_id:
                sites.append({"id": site_id, "title": title})
        return sites

    @staticmethod
    def parse_announcements_payload(
        payload: dict[str, Any],
        site_titles: dict[str, str] | None = None,
    ) -> list[LmsAnnouncement]:
        announcements: list[LmsAnnouncement] = []
        titles = site_titles or {}
        for entry in payload.get("announcement_collection", []):
            ann_id = str(
                entry.get("id") or entry.get("announcementId") or entry.get("entityId") or ""
            ).strip()
            title = str(entry.get("title") or entry.get("entityTitle") or "Duyuru").strip()
            body = str(entry.get("body") or "").strip()
            site_id = str(entry.get("siteId") or "").strip()
            if not site_id and isinstance(entry.get("channel"), str):
                parts = entry["channel"].split("/")
                if "site" in parts:
                    idx = parts.index("site")
                    if idx + 1 < len(parts):
                        site_id = parts[idx + 1]
            course = str(entry.get("siteTitle") or titles.get(site_id, site_id))
            published = (
                _parse_sakai_timestamp(entry.get("createdOn"))
                or _parse_sakai_timestamp(entry.get("createdDate"))
                or datetime.now(timezone.utc)
            )
            url = entry.get("entityURL") or entry.get("url")
            announcements.append(
                LmsAnnouncement(
                    announcement_id=ann_id or title,
                    title=title,
                    body=body,
                    course=course,
                    published_at=published,
                    url=str(url) if url else None,
                )
            )
        return announcements

    @staticmethod
    def parse_resources_payload(
        payload: dict[str, Any],
        course: str = "",
    ) -> list[LmsResource]:
        resources: list[LmsResource] = []
        for entry in payload.get("content_collection", []):
            res_type = str(entry.get("type") or "").lower()
            if res_type == "collection":
                continue
            url = str(entry.get("url") or entry.get("entityURL") or "").strip()
            if not url:
                continue
            title = str(entry.get("title") or entry.get("name") or url.rsplit("/", 1)[-1]).strip()
            res_id = str(entry.get("id") or entry.get("entityId") or url)
            mime_type = str(entry.get("mimeType") or entry.get("type") or "application/octet-stream")
            updated_at = _parse_sakai_timestamp(
                entry.get("modifiedDate") or entry.get("createdDate")
            )
            resources.append(
                LmsResource(
                    resource_id=res_id,
                    title=title,
                    course=course or str(entry.get("container") or ""),
                    url=url,
                    mime_type=mime_type,
                    updated_at=updated_at,
                )
            )
        return resources

    def fetch_snapshot(
        self,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
        now: datetime | None = None,
    ) -> LmsSnapshot:
        ref_now = now or datetime.now(timezone.utc)

        sites_endpoint = self.config.endpoints.get("sites", "/direct/site.json")
        sites_payload = self.request_json(
            self.build_url(sites_endpoint), cookies=cookies, token=token
        )
        sites = self.parse_sites_payload(sites_payload)
        site_titles = {s["id"]: s["title"] for s in sites}

        ann_endpoint = self.config.endpoints.get(
            "announcements", "/direct/announcement/user.json"
        )
        ann_payload = self.request_json(
            self.build_url(ann_endpoint), cookies=cookies, token=token
        )
        all_announcements = self.parse_announcements_payload(ann_payload, site_titles)
        recent_announcements = self.filter_recent(all_announcements, now=ref_now)

        content_tpl = self.config.endpoints.get(
            "content", "/direct/content/site/{site_id}.json"
        )
        all_resources: list[LmsResource] = []
        for site in sites:
            site_url = self.build_url(content_tpl.format(site_id=site["id"]))
            content_payload = self.request_json(site_url, cookies=cookies, token=token)
            all_resources.extend(
                self.parse_resources_payload(content_payload, course=site["title"])
            )
        recent_resources = self.filter_recent(all_resources, now=ref_now)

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
            resources=recent_resources,
            deadlines=deadlines,
        )

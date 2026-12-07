"""Genel HTML/portal LMS adaptörü (stdlib html.parser ile sıfır ek bağımlılık)."""

from __future__ import annotations

from datetime import datetime, timezone
from html.parser import HTMLParser
from urllib.parse import urljoin

from studysync.lms_adapters.base import BaseLmsAdapter, extract_deadlines_from_text
from studysync.models import (
    LmsAnnouncement,
    LmsDeadline,
    LmsResource,
    LmsSnapshot,
)


class _PortalHTMLParser(HTMLParser):
    """Seçici sınıflara göre duyuru bloklarını ve PDF/slayt bağlantılarını çıkarır."""

    def __init__(
        self,
        announcement_class: str,
        title_tag: str,
        base_url: str,
        extensions: tuple[str, ...],
        link_prefix: str = "",
    ) -> None:
        super().__init__(convert_charrefs=True)
        self.announcement_class = announcement_class.lower()
        self.title_tag = title_tag.lower()
        self.base_url = base_url
        self.extensions = extensions
        self.link_prefix = link_prefix

        self._in_ann_depth = 0
        self._current_ann_title: list[str] = []
        self._current_ann_body: list[str] = []
        self._current_ann_date: str | None = None
        self._current_ann_url: str | None = None
        self._in_title = False
        self._in_link = False
        self._current_link_href = ""
        self._current_link_text: list[str] = []

        self.announcements: list[dict[str, str | None]] = []
        self.links: list[dict[str, str]] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attr_map = {k.lower(): (v or "") for k, v in attrs}
        classes = attr_map.get("class", "").lower().split()

        if self._in_ann_depth > 0:
            self._in_ann_depth += 1
        elif self.announcement_class and self.announcement_class in classes:
            self._in_ann_depth = 1
            self._current_ann_title = []
            self._current_ann_body = []
            self._current_ann_date = attr_map.get("data-date") or None
            self._current_ann_url = None

        if self._in_ann_depth > 0 and tag.lower() == self.title_tag:
            self._in_title = True

        if tag.lower() == "a" and attr_map.get("href"):
            self._in_link = True
            self._current_link_href = urljoin(self.base_url, attr_map["href"])
            self._current_link_text = []
            if self._in_ann_depth > 0 and self._current_ann_url is None:
                self._current_ann_url = self._current_link_href

    def handle_data(self, data: str) -> None:
        text = data.strip()
        if not text:
            return
        if self._in_ann_depth > 0:
            if self._in_title:
                self._current_ann_title.append(text)
            else:
                self._current_ann_body.append(text)
        if self._in_link:
            self._current_link_text.append(text)

    def handle_endtag(self, tag: str) -> None:
        lower_tag = tag.lower()
        if self._in_title and lower_tag == self.title_tag:
            self._in_title = False

        if self._in_link and lower_tag == "a":
            self._in_link = False
            href = self._current_link_href
            label = " ".join(self._current_link_text).strip() or href.rsplit("/", 1)[-1]
            matches_ext = any(href.lower().split("?")[0].endswith(ext) for ext in self.extensions)
            matches_prefix = bool(self.link_prefix and self.link_prefix in href)
            if matches_ext or matches_prefix:
                self.links.append({"title": label, "url": href})

        if self._in_ann_depth > 0:
            self._in_ann_depth -= 1
            if self._in_ann_depth == 0:
                self.announcements.append(
                    {
                        "title": " ".join(self._current_ann_title).strip() or "Duyuru",
                        "body": " ".join(self._current_ann_body).strip(),
                        "date": self._current_ann_date,
                        "url": self._current_ann_url,
                    }
                )


class GenericWebAdapter(BaseLmsAdapter):
    """Özel üniversite portalları (ör. İÜ AKSİS) için seçici tabanlı HTML adaptörü."""

    def parse_html(
        self,
        html: str,
        now: datetime | None = None,
    ) -> tuple[list[LmsAnnouncement], list[LmsResource]]:
        ref_now = now or datetime.now(timezone.utc)
        ann_class = self.config.selectors.get("announcement_class", "announcement-item")
        title_tag = self.config.selectors.get("announcement_title_tag", "h3")
        raw_exts = self.config.selectors.get(
            "resource_extensions", ".pdf,.pptx,.docx,.zip"
        )
        extensions = tuple(
            e.strip().lower() for e in raw_exts.split(",") if e.strip()
        )
        link_prefix = self.config.selectors.get("link_prefix", "")

        parser = _PortalHTMLParser(
            announcement_class=ann_class,
            title_tag=title_tag,
            base_url=self.config.base_url,
            extensions=extensions,
            link_prefix=link_prefix,
        )
        parser.feed(html)
        parser.close()

        announcements: list[LmsAnnouncement] = []
        for idx, item in enumerate(parser.announcements):
            published = ref_now
            if item["date"]:
                try:
                    dt_str = item["date"].replace("Z", "+00:00")
                    dt = datetime.fromisoformat(dt_str)
                    published = dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
                except ValueError:
                    published = ref_now
            announcements.append(
                LmsAnnouncement(
                    announcement_id=f"gen-ann-{idx + 1}",
                    title=str(item["title"] or "Duyuru"),
                    body=str(item["body"] or ""),
                    course=self.config.university_name,
                    published_at=published,
                    url=item["url"],
                )
            )

        resources: list[LmsResource] = []
        seen_urls: set[str] = set()
        for idx, link in enumerate(parser.links):
            url = link["url"]
            if url in seen_urls:
                continue
            seen_urls.add(url)
            mime = (
                "application/pdf"
                if url.lower().endswith(".pdf")
                else "application/octet-stream"
            )
            resources.append(
                LmsResource(
                    resource_id=f"gen-res-{idx + 1}",
                    title=link["title"],
                    course=self.config.university_name,
                    url=url,
                    mime_type=mime,
                    updated_at=ref_now,
                )
            )
        return announcements, resources

    def fetch_snapshot(
        self,
        cookies: str | dict[str, str] | None = None,
        token: str | None = None,
        now: datetime | None = None,
    ) -> LmsSnapshot:
        ref_now = now or datetime.now(timezone.utc)
        ann_path = self.config.endpoints.get("announcements", "/")
        res_path = self.config.endpoints.get("resources", ann_path)

        ann_html = self.request_text(self.build_url(ann_path), cookies=cookies, token=token)
        announcements, resources = self.parse_html(ann_html, now=ref_now)

        if res_path != ann_path:
            res_html = self.request_text(self.build_url(res_path), cookies=cookies, token=token)
            _, extra_resources = self.parse_html(res_html, now=ref_now)
            seen = {r.url for r in resources}
            for res in extra_resources:
                if res.url not in seen:
                    resources.append(res)
                    seen.add(res.url)

        recent_announcements = self.filter_recent(announcements, now=ref_now)
        recent_resources = self.filter_recent(resources, now=ref_now)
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

"""LMS adaptörleri (Sakai/CATS, Generic HTML, oturum düşmesi ve tr/*.json config) testleri."""

from __future__ import annotations

import json
import unittest
from datetime import datetime, timedelta, timezone

from studysync.lms_adapters import (
    GenericWebAdapter,
    LmsAuthExpiredError,
    SakaiAdapter,
    create_lms_adapter,
    list_bundled_universities,
)
from studysync.models import LmsConfig


class TestLmsAdapters(unittest.TestCase):
    def test_bundled_tr_configs_validate_cleanly(self) -> None:
        configs = list_bundled_universities()
        ids = {c.university_id for c in configs}
        self.assertGreaterEqual(len(configs), 7)
        for expected_id in (
            "iku_cats",
            "iu_aksis",
            "moodle_template",
            "itu_ninova",
            "odtu_odtuclass",
            "boun_moodle",
            "yildiz_online",
        ):
            self.assertIn(expected_id, ids)
        for cfg in configs:
            adapter = create_lms_adapter(cfg)
            self.assertEqual(adapter.config.university_id, cfg.university_id)

    def test_sakai_adapter_fetches_recent_and_deadlines(self) -> None:
        now = datetime(2026, 12, 7, 12, 0, tzinfo=timezone.utc)
        recent_ms = int((now - timedelta(hours=5)).timestamp() * 1000)
        old_ms = int((now - timedelta(hours=96)).timestamp() * 1000)

        responses = {
            "https://cats.iku.edu.tr/direct/site.json": (
                200,
                {},
                json.dumps(
                    {
                        "site_collection": [
                            {"id": "MAT201", "title": "Diferansiyel Denklemler"}
                        ]
                    }
                ),
            ),
            "https://cats.iku.edu.tr/direct/announcement/user.json": (
                200,
                {},
                json.dumps(
                    {
                        "announcement_collection": [
                            {
                                "id": "a1",
                                "title": "Ödev 3 Duyurusu",
                                "body": "Son teslim: 15.12.2026 saat 23:59",
                                "siteId": "MAT201",
                                "createdOn": recent_ms,
                            },
                            {
                                "id": "a2",
                                "title": "Eski Duyuru",
                                "body": "Bu 4 gün önceydi.",
                                "siteId": "MAT201",
                                "createdOn": old_ms,
                            },
                        ]
                    }
                ),
            ),
            "https://cats.iku.edu.tr/direct/content/site/MAT201.json": (
                200,
                {},
                json.dumps(
                    {
                        "content_collection": [
                            {
                                "id": "r1",
                                "title": "Hafta 10 Slaytlar.pdf",
                                "url": "https://cats.iku.edu.tr/access/content/MAT201/h10.pdf",
                                "mimeType": "application/pdf",
                                "modifiedDate": recent_ms,
                            }
                        ]
                    }
                ),
            ),
        }

        def fake_get(url: str, headers: dict[str, str]):
            self.assertIn("JSESSIONID=abc", headers.get("Cookie", ""))
            return responses[url]

        cfg = next(c for c in list_bundled_universities() if c.university_id == "iku_cats")
        adapter = SakaiAdapter(cfg, http_get=fake_get)
        snap = adapter.fetch_snapshot(cookies={"JSESSIONID": "abc"}, now=now)

        self.assertEqual(len(snap.announcements), 1)
        self.assertEqual(snap.announcements[0].title, "Ödev 3 Duyurusu")
        self.assertEqual(len(snap.resources), 1)
        self.assertEqual(len(snap.deadlines), 1)
        self.assertEqual(snap.deadlines[0].due_at.day, 15)
        self.assertEqual(snap.deadlines[0].kind, "homework")

    def test_sakai_adapter_raises_auth_expired_on_401_and_html_login(self) -> None:
        cfg = next(c for c in list_bundled_universities() if c.university_id == "iku_cats")

        adapter_401 = SakaiAdapter(
            cfg, http_get=lambda url, h: (401, {}, "Unauthorized")
        )
        with self.assertRaises(LmsAuthExpiredError) as ctx401:
            adapter_401.fetch_snapshot(cookies="JSESSIONID=expired")
        self.assertIn("/portal/login", ctx401.exception.login_url)

        login_html = '<html><body><form action="/portal/login"><input type="password"></form></body></html>'
        adapter_html = SakaiAdapter(cfg, http_get=lambda url, h: (200, {}, login_html))
        with self.assertRaises(LmsAuthExpiredError):
            adapter_html.fetch_snapshot(cookies="JSESSIONID=expired")

    def test_generic_web_adapter_parses_html_portal(self) -> None:
        now = datetime(2026, 12, 7, 12, 0, tzinfo=timezone.utc)
        sample_html = """
        <html><body>
          <div class="announcement-item" data-date="2026-12-07T09:00:00Z">
            <h3>Vize Sınavı Tarih Duyurusu</h3>
            <p>Vize: 20/12/2026 tarihinde yapılacaktır.</p>
            <a href="/files/cikmis_vize_2025.pdf">2025 Çıkmış Vize PDF</a>
          </div>
        </body></html>
        """
        cfg = LmsConfig(
            university_id="iu_aksis",
            university_name="İstanbul Üniversitesi",
            adapter="generic",
            base_url="https://aksis.istanbul.edu.tr",
            selectors={
                "announcement_class": "announcement-item",
                "announcement_title_tag": "h3",
                "resource_extensions": ".pdf,.pptx",
            },
            endpoints={"announcements": "/announcements", "resources": "/announcements"},
        )
        adapter = GenericWebAdapter(cfg, http_get=lambda url, h: (200, {}, sample_html))
        snap = adapter.fetch_snapshot(now=now)
        self.assertEqual(len(snap.announcements), 1)
        self.assertEqual(snap.announcements[0].title, "Vize Sınavı Tarih Duyurusu")
        self.assertEqual(len(snap.resources), 1)
        self.assertTrue(snap.resources[0].url.endswith("cikmis_vize_2025.pdf"))
        self.assertEqual(len(snap.deadlines), 1)
        self.assertEqual(snap.deadlines[0].kind, "midterm")


if __name__ == "__main__":
    unittest.main()

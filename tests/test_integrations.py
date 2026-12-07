"""Faz 2 entegrasyon testleri: ders programı, Telegram, Drive arşivi ve Takvim."""

from __future__ import annotations

import json
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from studysync.integrations import (
    CourseSchedule,
    GoogleDriveSync,
    TelegramNotifier,
    evaluate_day,
    load_schedule_json,
    parse_schedule_ics,
    sync_deadlines,
)
from studysync.models import (
    ActiveRecallCard,
    LmsDeadline,
    ScheduleSlot,
    SocraticHomework,
    StudyBundle,
    VerificationResult,
)


class TestIntegrations(unittest.TestCase):
    def test_course_schedule_evaluate_and_ics_parse(self) -> None:
        schedule = CourseSchedule(
            slots=[
                ScheduleSlot(
                    day_of_week=0,  # Pazartesi
                    course_name="Diferansiyel Denklemler",
                    start_time="09:00",
                    end_time="11:00",
                ),
                ScheduleSlot(
                    day_of_week=2,  # Çarşamba
                    course_name="Lineer Cebir",
                    start_time="13:00",
                    end_time="15:00",
                ),
            ]
        )
        monday = datetime(2026, 12, 7, 17, 30, tzinfo=timezone.utc)  # 7 Aralık 2026 Pazartesi
        saturday = datetime(2026, 12, 12, 17, 30, tzinfo=timezone.utc)

        mon_dec = evaluate_day(schedule, monday)
        self.assertTrue(mon_dec.should_run)
        self.assertEqual(mon_dec.courses_today, ["Diferansiyel Denklemler"])

        sat_dec = evaluate_day(schedule, saturday)
        self.assertFalse(sat_dec.should_run)
        self.assertEqual(sat_dec.courses_today, [])

        with tempfile.TemporaryDirectory() as tmpdir:
            json_path = Path(tmpdir) / "schedule.json"
            json_path.write_text(schedule.model_dump_json(), encoding="utf-8")
            loaded = load_schedule_json(json_path)
            self.assertEqual(len(loaded.slots), 2)

        ics_sample = """BEGIN:VCALENDAR
BEGIN:VEVENT
SUMMARY:Veri Yapıları
DTSTART:20261207T100000Z
DTEND:20261207T120000Z
RRULE:FREQ=WEEKLY;BYDAY=MO,TH
END:VEVENT
END:VCALENDAR
"""
        parsed_ics = parse_schedule_ics(ics_sample)
        self.assertEqual([s.day_of_week for s in parsed_ics.slots], [0, 3])
        self.assertEqual(parsed_ics.slots[0].course_name, "Veri Yapıları")

    def test_telegram_notifier_message_and_attachments(self) -> None:
        calls: list[tuple[str, bytes, dict[str, str]]] = []

        def fake_transport(url: str, body: bytes, headers: dict[str, str]):
            calls.append((url, body, headers))
            return {"ok": True, "result": {"message_id": 42}}

        bundle = StudyBundle(
            course_name="Diferansiyel Denklemler",
            feynman_summary=["Özet 1", "Özet 2", "Özet 3"],
            socratic_homeworks=[
                SocraticHomework(
                    source_page=1,
                    problem_summary="y' = 2x",
                    hint_1_method="Doğrudan integral",
                    hint_2_first_step="İki tarafın integralini al",
                    full_solution_latex="y = x^2 + C",
                    verification=VerificationResult(
                        expression="x**2",
                        expected="x**2",
                        verified=True,
                        method="ast_numeric",
                        detail="OK",
                    ),
                )
            ],
            active_recall_cards=[ActiveRecallCard(front="S1", back="C1")],
            notebooklm_url="https://notebook.google/notebook/xyz",
        )

        with tempfile.TemporaryDirectory() as tmpdir:
            md_path = Path(tmpdir) / "ozet.md"
            md_path.write_text("# Özet", encoding="utf-8")
            notifier = TelegramNotifier("bot-token", "12345", transport=fake_transport)
            res = notifier.send_study_bundle(bundle, attachments=[md_path])
            self.assertTrue(res.ok)
            self.assertEqual(res.messages_sent, 1)
            self.assertEqual(res.attachments_sent, 1)
            self.assertTrue(calls[0][0].endswith("/sendMessage"))
            self.assertTrue(calls[1][0].endswith("/sendDocument"))
            sent_msg = json.loads(calls[0][1].decode("utf-8"))["text"]
            self.assertIn("Doğrulanan: 1/1", sent_msg)
            self.assertIn("https://notebook.google/notebook/xyz", sent_msg)

    def test_google_drive_sync_archives_previous_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            drive_root = tmp / "drive_mirror"
            src_dir = tmp / "work"
            src_dir.mkdir()

            f1 = src_dir / "study_bundle.md"
            f1.write_text("v1", encoding="utf-8")

            syncer = GoogleDriveSync(root_dir=drive_root)
            res1 = syncer.sync_files("Lineer Cebir", [f1])
            self.assertEqual(len(res1.uploaded_files), 1)
            self.assertEqual(len(res1.archived_files), 0)

            f1.write_text("v2", encoding="utf-8")
            f2 = src_dir / "anki_cards.tsv"
            f2.write_text("#separator:tab\nS\tC\t", encoding="utf-8")
            res2 = syncer.sync_files("Lineer Cebir", [f1, f2])

            self.assertEqual(len(res2.uploaded_files), 2)
            self.assertEqual(len(res2.archived_files), 1)
            self.assertIn("Archive/Silinecekler", res2.archived_files[0])
            self.assertEqual(
                (Path(res2.course_folder) / "study_bundle.md").read_text(encoding="utf-8"),
                "v2",
            )

    def test_calendar_sync_with_ics_and_mock_gcalendar(self) -> None:
        cmds: list[list[str]] = []
        deadlines = [
            LmsDeadline(
                title="Ödev 2",
                course="MAT201",
                due_at=datetime(2026, 12, 18, 23, 59, tzinfo=timezone.utc),
                kind="homework",
            )
        ]
        with tempfile.TemporaryDirectory() as tmpdir:
            ics_out = Path(tmpdir) / "deadlines.ics"
            summary = sync_deadlines(
                deadlines,
                ics_out,
                gcalendar_runner=lambda cmd: (cmds.append(cmd) or (0, "created")),
            )
            self.assertTrue(ics_out.exists())
            self.assertEqual(summary["ics_count"], 1)
            self.assertEqual(summary["gcalendar_synced"], 1)
            self.assertEqual(cmds[0][0], "gcalendar")


if __name__ == "__main__":
    unittest.main()

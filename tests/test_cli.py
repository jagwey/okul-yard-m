"""Click CLI uçtan uca komut testleri."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from click.testing import CliRunner

from studysync.cli import cli
from tests.fixtures import create_synthetic_nsa


class TestCli(unittest.TestCase):
    def setUp(self) -> None:
        self.runner = CliRunner()

    def test_universities_command(self) -> None:
        res = self.runner.invoke(cli, ["universities"])
        self.assertEqual(res.exit_code, 0, msg=res.output)
        self.assertIn("iku_cats", res.output)
        self.assertIn("iu_aksis", res.output)

    def test_parse_diff_pack_and_ingest_commands(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            nsa = create_synthetic_nsa(tmp / "mat.nsa")
            db = tmp / "state.db"
            out_dir = tmp / "out"

            parse_res = self.runner.invoke(cli, ["parse", str(nsa)])
            self.assertEqual(parse_res.exit_code, 0, msg=parse_res.output)
            self.assertIn("Yeşil(Ödev)=1", parse_res.output)

            diff_res = self.runner.invoke(
                cli, ["diff", str(nsa), "--db", str(db), "--commit"]
            )
            self.assertEqual(diff_res.exit_code, 0, msg=diff_res.output)
            self.assertIn("Değişen: 1", diff_res.output)

            diff_res_2 = self.runner.invoke(cli, ["diff", str(nsa), "--db", str(db)])
            self.assertEqual(diff_res_2.exit_code, 0, msg=diff_res_2.output)
            self.assertIn("Tasarruf: %100.0", diff_res_2.output)

            pack_db = tmp / "pack_state.db"
            pack_res = self.runner.invoke(
                cli,
                [
                    "pack",
                    str(nsa),
                    "--course",
                    "Diferansiyel Denklemler",
                    "--out",
                    str(out_dir),
                    "--db",
                    str(pack_db),
                ],
            )
            self.assertEqual(pack_res.exit_code, 0, msg=pack_res.output)
            self.assertTrue((out_dir / "source_bundle.md").exists())
            self.assertTrue((out_dir / "gemini_prompt.txt").exists())

            resp_file = tmp / "gemini_cevap.json"
            resp_file.write_text(
                json.dumps(
                    {
                        "feynman_summary": ["Özet 1", "Özet 2", "Özet 3"],
                        "socratic_homeworks": [
                            {
                                "source_page": 1,
                                "problem_summary": "x^2 - 1 çarpanlarına ayır",
                                "hint_1_method": "İki kare farkı",
                                "hint_2_first_step": "(x-a)(x+a) formunu yaz",
                                "full_solution_latex": "$$(x-1)(x+1)$$",
                                "verification_check": {
                                    "lhs": "(x-1)*(x+1)",
                                    "rhs": "x**2 - 1",
                                },
                            }
                        ],
                        "formulas_and_theorems": ["$y' + P(x)y = Q(x)$"],
                        "active_recall_cards": [
                            {
                                "front": "İntegral çarpanı?",
                                "back": "exp(integral(P(x)dx))",
                            }
                        ],
                    },
                    ensure_ascii=False,
                ),
                encoding="utf-8",
            )
            ingest_out = tmp / "ingest_out"
            ingest_res = self.runner.invoke(
                cli,
                [
                    "ingest",
                    str(resp_file),
                    "--course",
                    "Diferansiyel Denklemler",
                    "--out",
                    str(ingest_out),
                    "--notebook-url",
                    "https://notebook.google/notebook/test-123",
                ],
            )
            self.assertEqual(ingest_res.exit_code, 0, msg=ingest_res.output)
            self.assertTrue((ingest_out / "study_bundle.md").exists())
            self.assertTrue((ingest_out / "cheat_sheet.typ").exists())
            self.assertTrue((ingest_out / "anki_cards.tsv").exists())

            # Faz 2 & 3 CLI komutları
            exam_file = tmp / "mock_exam.json"
            exam_gen_res = self.runner.invoke(
                cli,
                [
                    "exam-gen",
                    str(ingest_out / "study_bundle.json"),
                    "--type",
                    "midterm",
                    "--out",
                    str(exam_file),
                ],
            )
            self.assertEqual(exam_gen_res.exit_code, 0, msg=exam_gen_res.output)
            self.assertTrue(exam_file.exists())

            answers_file = tmp / "answers.json"
            answers_file.write_text("[]", encoding="utf-8")
            grade_res = self.runner.invoke(
                cli, ["exam-grade", str(exam_file), str(answers_file)]
            )
            self.assertEqual(grade_res.exit_code, 0, msg=grade_res.output)
            self.assertIn("Sınav Sonucu", grade_res.output)

            srt_file = tmp / "lecture.srt"
            srt_file.write_text(
                "1\n00:00:30,000 --> 00:00:45,000\nBu kısım vizede kesin çıkar.\n",
                encoding="utf-8",
            )
            align_res = self.runner.invoke(
                cli,
                [
                    "align-audio",
                    str(nsa),
                    str(srt_file),
                    "--start",
                    "2026-12-01T10:00:00Z",
                ],
            )
            self.assertEqual(align_res.exit_code, 0, msg=align_res.output)
            self.assertIn("1 sınav ipucu", align_res.output)

            syl_file = tmp / "syllabus.json"
            syl_file.write_text(
                json.dumps(
                    [
                        {"week": 1, "title": "Diferansiyel Denklemler", "keywords": ["lineer"]},
                        {"week": 2, "title": "Laplace Dönüşümü", "keywords": ["laplace"]},
                    ]
                ),
                encoding="utf-8",
            )
            syl_res = self.runner.invoke(cli, ["syllabus-check", str(nsa), str(syl_file)])
            self.assertEqual(syl_res.exit_code, 0, msg=syl_res.output)
            self.assertIn("Eksik: [2]", syl_res.output)

            pod_res = self.runner.invoke(
                cli,
                ["podcast", str(ingest_out / "study_bundle.json"), "--out", str(tmp / "pod")],
            )
            self.assertEqual(pod_res.exit_code, 0, msg=pod_res.output)
            self.assertTrue((tmp / "pod" / "podcast_script.txt").exists())

            sched_file = tmp / "schedule.json"
            sched_file.write_text(
                json.dumps(
                    {
                        "slots": [
                            {"day_of_week": 0, "course_name": "Diferansiyel Denklemler"}
                        ]
                    }
                ),
                encoding="utf-8",
            )
            sched_res = self.runner.invoke(
                cli, ["schedule-check", str(sched_file), "--date", "2026-12-07"]
            )
            self.assertEqual(sched_res.exit_code, 0, msg=sched_res.output)
            self.assertIn("should_run=True", sched_res.output)


if __name__ == "__main__":
    unittest.main()

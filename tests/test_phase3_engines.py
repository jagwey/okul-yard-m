"""Faz 3 motor testleri: ders sesi eşleştirme, izlence takibi, sınav motoru ve podcast özeti."""

from __future__ import annotations

import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

from studysync.engine.audio_align import AudioStrokeAligner, parse_srt
from studysync.engine.exam_engine import ExamEngine
from studysync.engine.syllabus import SlideNoteMatcher, SyllabusTracker
from studysync.models import (
    LmsAnnouncement,
    LmsResource,
    LmsSnapshot,
    ParsedNotebook,
    ParsedPage,
    SocraticHomework,
    StudentAnswer,
    StudyBundle,
    SyllabusTopic,
    VerificationResult,
)
from studysync.outputs.audio_briefing import (
    AudioBriefingGenerator,
    build_podcast_script,
    latex_to_turkish_speech,
)


class TestPhase3Engines(unittest.TestCase):
    def test_audio_stroke_aligner_pins_exam_cue_to_page(self) -> None:
        lecture_start = datetime(2026, 12, 7, 9, 0, 0, tzinfo=timezone.utc)
        nb = ParsedNotebook(
            notebook_id="nb-audio",
            title="Fizik II",
            source_path="/tmp/fizik.nsa",
            source_format="noteshelf",
            pages=[
                ParsedPage(
                    page_id="p1",
                    page_index=1,
                    last_updated=lecture_start + timedelta(minutes=2),
                    text_content="Gauss Yasası giriş",
                ),
                ParsedPage(
                    page_id="p2",
                    page_index=2,
                    last_updated=lecture_start + timedelta(minutes=10),
                    text_content="Elektrik potansiyel hesabı",
                ),
            ],
        )

        srt = """1
00:01:00,000 --> 00:01:30,000
Bugün Gauss Yasası ile başlıyoruz.

2
00:11:00,000 --> 00:11:20,000
Arkadaşlar buradaki potansiyel türetimi vizede kesin çıkar dikkat edin.
"""
        segments = parse_srt(srt)
        self.assertEqual(len(segments), 2)

        res = AudioStrokeAligner.align(nb, segments, lecture_start=lecture_start)
        self.assertEqual(len(res.aligned_pages), 2)
        self.assertEqual(len(res.aligned_pages[0].segments), 1)
        self.assertEqual(len(res.aligned_pages[1].segments), 1)
        self.assertEqual(len(res.all_exam_cues), 1)
        self.assertEqual(res.all_exam_cues[0].page_index, 2)
        self.assertIn("vizede kesin", res.all_exam_cues[0].matched_phrase)

    def test_syllabus_tracker_and_slide_matcher_detect_week3_gap(self) -> None:
        topics = [
            SyllabusTopic(week=1, title="Limit ve Süreklilik", keywords=["limit", "süreklilik"]),
            SyllabusTopic(week=2, title="Türev Kuralları", keywords=["türev", "zincir"]),
            SyllabusTopic(week=3, title="Laplace Dönüşümü", keywords=["laplace"]),
            SyllabusTopic(week=4, title="İntegral Uygulamaları", keywords=["integral", "alan"]),
        ]
        nb = ParsedNotebook(
            notebook_id="nb-syl",
            title="Matematik II",
            source_path="/tmp/mat2.nsa",
            source_format="noteshelf",
            pages=[
                ParsedPage(page_id="p1", page_index=1, text_content="Limit ve süreklilik örnekleri"),
                ParsedPage(page_id="p2", page_index=2, text_content="Türev zincir kuralı"),
                ParsedPage(page_id="p3", page_index=3, text_content="İntegral ile alan hesabı"),
            ],
        )
        lms = LmsSnapshot(
            university_id="iku_cats",
            announcements=[
                LmsAnnouncement(
                    announcement_id="a1",
                    title="Hafta 3 Slaytları",
                    body="Laplace dönüşümü notları eklendi.",
                    published_at=datetime(2026, 12, 5, 10, 0, tzinfo=timezone.utc),
                )
            ],
            resources=[
                LmsResource(
                    resource_id="r1",
                    title="Hafta 3 - Laplace Dönüşümü Slaytları.pdf",
                    url="https://cats.iku.edu.tr/laplace.pdf",
                ),
                LmsResource(
                    resource_id="r2",
                    title="Hafta 2 - Türev Zincir Kuralı.pdf",
                    url="https://cats.iku.edu.tr/turev.pdf",
                ),
            ],
        )

        report = SyllabusTracker.analyze_gaps("Matematik II", topics, nb, lms=lms)
        self.assertEqual(report.covered_weeks, [1, 2, 4])
        self.assertEqual(report.missing_weeks, [3])
        self.assertEqual(len(report.gaps), 1)
        self.assertTrue(report.gaps[0].has_lms_material)
        self.assertFalse(report.gaps[0].has_student_notes)
        self.assertIn("telafi", report.gaps[0].recommendation.lower())

        matched = SlideNoteMatcher.match(nb, lms.resources)
        self.assertIn("Hafta 2 - Türev Zincir Kuralı.pdf", matched[2])

    def test_exam_engine_generation_and_grading(self) -> None:
        bundle = StudyBundle(
            course_name="Cebir",
            feynman_summary=["İki kare farkı özdeşliği sadeleştirmede kullanılır."],
            confused_explanations=["çarpanlara ayırma temel adım"],
            exam_traps=["(x+1)^2 açılımında 2x terimini unutmayın"],
            socratic_homeworks=[
                SocraticHomework(
                    source_page=1,
                    problem_summary="(x-1)*(x+1) ifadesini açınız.",
                    hint_1_method="İki kare farkı",
                    hint_2_first_step="Terimleri çarp",
                    full_solution_latex="x**2 - 1",
                    verification=VerificationResult(
                        expression="(x-1)*(x+1)",
                        expected="x**2 - 1",
                        verified=True,
                        method="ast_numeric",
                        detail="OK",
                    ),
                )
            ],
            matched_past_questions=["2025 Vize: (x+1)^2 açılımını yazınız."],
        )

        exam = ExamEngine.generate_mock_exam(bundle, exam_type="midterm")
        self.assertEqual(exam.total_points, 100)
        self.assertGreaterEqual(len(exam.questions), 3)

        # Soruların türlerine göre farklı error_category test cevapları ver
        answers: list[StudentAnswer] = []
        for q in exam.questions:
            if q.verification_rhs:
                # Doğru matematik cevabı
                answers.append(
                    StudentAnswer(
                        question_id=q.question_id,
                        answer_text="x**2 - 1",
                        math_expression="(x-1)*(x+1)",
                    )
                )
            elif q.source_tag == "confused_red":
                # Yanlış/boş kavram cevabı
                answers.append(StudentAnswer(question_id=q.question_id, answer_text=""))
            else:
                # Kısmi cevap
                answers.append(
                    StudentAnswer(
                        question_id=q.question_id,
                        answer_text=" ".join(q.rubric_steps[:2]),
                    )
                )

        report = ExamEngine.grade_submission(exam, answers)
        categories = {item.error_category for item in report.items}
        self.assertIn("dogru", categories)
        self.assertIn("kavram_hatasi", categories)
        self.assertGreater(report.total_earned, 0)

        # Hatalı matematik ifadesi -> islem_hatasi testi
        math_q = next(q for q in exam.questions if q.verification_rhs)
        bad_report = ExamEngine.grade_submission(
            exam,
            [
                StudentAnswer(
                    question_id=math_q.question_id,
                    answer_text="x**2 + 1",
                    math_expression="x**2 + 1",
                )
            ],
        )
        graded_math = next(
            i for i in bad_report.items if i.question_id == math_q.question_id
        )
        self.assertEqual(graded_math.error_category, "islem_hatasi")

    def test_audio_briefing_latex_and_script_generation(self) -> None:
        spoken = latex_to_turkish_speech(r"$$\frac{x^2}{\sqrt{y}} + \int \lambda$$")
        self.assertIn("bölü", spoken)
        self.assertIn("karekök", spoken)
        self.assertIn("integral", spoken)
        self.assertIn("lambda", spoken)
        self.assertNotIn("$", spoken)

        bundle = StudyBundle(
            course_name="Lineer Cebir",
            feynman_summary=["Matrisler doğrusal dönüşümleri temsil eder."],
            formulas_and_theorems=[r"$\det(A - \lambda I) = 0$"],
            exam_traps=["Sıfır vektörü özvektör değildir."],
        )
        script = build_podcast_script(bundle)
        self.assertIn("Lineer Cebir", script)
        self.assertIn("lambda", script)

        with tempfile.TemporaryDirectory() as tmpdir:
            info = AudioBriefingGenerator.generate(bundle, tmpdir)
            self.assertTrue(Path(info["script_path"]).exists())
            self.assertGreater(int(info["word_count"]), 20)


if __name__ == "__main__":
    unittest.main()

"""Kişiselleştirilmiş Vize/Final karma deneme sınavı ve rubrikli notlandırma motoru."""

from __future__ import annotations

import re
from typing import Literal

from studysync.engine.verifier import MathVerifier
from studysync.models import (
    ExamQuestion,
    GradedQuestion,
    GradingReport,
    MockExam,
    ParsedNotebook,
    SemanticRole,
    StudentAnswer,
    StudyBundle,
)


def _extract_keywords(text: str) -> list[str]:
    tokens = re.findall(r"[a-zA-ZçğıöşüÇĞİÖŞÜ0-9_=+\-^/*()]{3,}", text.lower())
    seen: set[str] = set()
    ordered: list[str] = []
    for tok in tokens:
        if tok not in seen:
            seen.add(tok)
            ordered.append(tok)
    return ordered[:6]


class ExamEngine:
    """Anlaşılmayan yerler, sarı vurgular, formüller ve çıkmış sorulardan deneme sınavı üretir ve notlar."""

    @staticmethod
    def generate_mock_exam(
        bundle: StudyBundle,
        notebook: ParsedNotebook | None = None,
        exam_type: Literal["midterm", "final", "quiz"] = "midterm",
    ) -> MockExam:
        questions: list[ExamQuestion] = []

        # 1. Kırmızı anlaşılmayan yerlerden kavramsal/çözüm sorusu
        for item in bundle.confused_explanations[:2]:
            questions.append(
                ExamQuestion(
                    question_id=f"Q{len(questions) + 1}",
                    topic="Takılma Noktası (Kırmızı)",
                    source_tag="confused_red",
                    points=25,
                    prompt=f"Aşağıdaki kavramı adım adım açıklayıp örneklendiriniz: {item}",
                    expected_answer=item,
                    rubric_steps=_extract_keywords(item),
                )
            )

        # 2. Defterdeki kırmızı/sarı anotasyon ipuçları (varsa ve henüz eklenmemişse)
        if notebook is not None and len(questions) < 2:
            for page in notebook.pages:
                for ann in page.annotations:
                    if ann.role == SemanticRole.EXAM_IMPORTANT and ann.text_hint:
                        questions.append(
                            ExamQuestion(
                                question_id=f"Q{len(questions) + 1}",
                                topic=f"Sınav Vurgusu (Sayfa {page.page_index})",
                                source_tag="exam_yellow",
                                points=25,
                                prompt=f"Hocanın sınavda çıkabileceğini belirttiği konu: {ann.text_hint}",
                                expected_answer=ann.text_hint,
                                rubric_steps=_extract_keywords(ann.text_hint),
                            )
                        )
                        if len(questions) >= 3:
                            break

        # 3. Sınav tuzakları (Sarı)
        for trap in bundle.exam_traps[:1]:
            questions.append(
                ExamQuestion(
                    question_id=f"Q{len(questions) + 1}",
                    topic="Sınav Tuzağı (Sarı)",
                    source_tag="exam_yellow",
                    points=25,
                    prompt=f"Bu sık yapılan sınav tuzağında doğru yaklaşımı açıklayınız: {trap}",
                    expected_answer=trap,
                    rubric_steps=_extract_keywords(trap),
                )
            )

        # 4. Mavi formüller & doğrulanabilir yeşil ödevler
        for hw in bundle.socratic_homeworks[:2]:
            lhs = hw.verification.expression if hw.verification else None
            rhs = hw.verification.expected if hw.verification else None
            questions.append(
                ExamQuestion(
                    question_id=f"Q{len(questions) + 1}",
                    topic=f"Uygulama (Sayfa {hw.source_page})",
                    source_tag="formula_blue",
                    points=25,
                    prompt=hw.problem_summary,
                    expected_answer=hw.full_solution_latex,
                    verification_lhs=lhs,
                    verification_rhs=rhs,
                    rubric_steps=_extract_keywords(
                        f"{hw.hint_1_method} {hw.full_solution_latex}"
                    ),
                )
            )

        # 5. Çıkmış sorular
        for past in bundle.matched_past_questions[:1]:
            questions.append(
                ExamQuestion(
                    question_id=f"Q{len(questions) + 1}",
                    topic="Çıkmış Sınav Sorusu",
                    source_tag="past_exam",
                    points=25,
                    prompt=past,
                    expected_answer=past,
                    rubric_steps=_extract_keywords(past),
                )
            )

        if not questions:
            summary_seed = (
                bundle.feynman_summary[0]
                if bundle.feynman_summary
                else bundle.course_name
            )
            questions.append(
                ExamQuestion(
                    question_id="Q1",
                    topic=bundle.course_name,
                    source_tag="formula_blue",
                    points=100,
                    prompt=f"{bundle.course_name} dersinin temel teoremini yazıp özetleyiniz.",
                    expected_answer=summary_seed,
                    rubric_steps=_extract_keywords(summary_seed),
                )
            )

        # Puanları 100'e ölçekle
        n = len(questions)
        base_pts = 100 // n
        rem = 100 - base_pts * n
        for idx, q in enumerate(questions):
            q.points = base_pts + (1 if idx < rem else 0)

        duration = 20 if exam_type == "quiz" else (60 if exam_type == "midterm" else 90)
        return MockExam(
            course_name=bundle.course_name,
            exam_type=exam_type,
            total_points=sum(q.points for q in questions),
            duration_minutes=duration,
            questions=questions,
        )

    @staticmethod
    def grade_submission(
        exam: MockExam,
        answers: list[StudentAnswer],
    ) -> GradingReport:
        answer_map = {a.question_id: a for a in answers}
        graded: list[GradedQuestion] = []
        recommendations: list[str] = []

        for q in exam.questions:
            ans = answer_map.get(q.question_id)
            if ans is None or (
                not ans.answer_text.strip()
                and not (ans.math_expression and ans.math_expression.strip())
            ):
                graded.append(
                    GradedQuestion(
                        question_id=q.question_id,
                        earned_points=0,
                        max_points=q.points,
                        error_category="kavram_hatasi",
                        feedback="Yanıt boş bırakılmış. İlgili konu özetini tekrar edin.",
                    )
                )
                recommendations.append(f"{q.topic}: Temel kavramları tekrar gözden geçirin.")
                continue

            ver_result = None
            if ans.math_expression and q.verification_rhs:
                ver_result = MathVerifier.verify_equivalence(
                    ans.math_expression, q.verification_rhs
                )
                if ver_result.verified:
                    graded.append(
                        GradedQuestion(
                            question_id=q.question_id,
                            earned_points=q.points,
                            max_points=q.points,
                            error_category="dogru",
                            feedback="Matematiksel çözüm sembolik/sayısal olarak doğrulandı.",
                            math_verification=ver_result,
                        )
                    )
                    continue
                # Matematik ifadesi girilmiş ama yanlış -> işlem hatası
                partial = max(0, int(round(q.points * 0.35)))
                graded.append(
                    GradedQuestion(
                        question_id=q.question_id,
                        earned_points=partial,
                        max_points=q.points,
                        error_category="islem_hatasi",
                        feedback=(
                            f"İşlem hatası tespit edildi ({ver_result.detail}). "
                            f"Beklenen form: {q.verification_rhs}"
                        ),
                        math_verification=ver_result,
                    )
                )
                recommendations.append(
                    f"{q.topic}: İşlem adımlarında işaret/katsayı kontrolü yapın."
                )
                continue

            # Metin / rubrik anahtar adım karşılaştırması
            ans_lower = ans.answer_text.lower()
            rubric = q.rubric_steps or _extract_keywords(q.expected_answer)
            if not rubric:
                matched_count = 1 if ans_lower.strip() else 0
                total_steps = 1
            else:
                matched_count = sum(1 for step in rubric if step in ans_lower)
                total_steps = len(rubric)

            ratio = matched_count / float(max(1, total_steps))
            if ratio >= 0.7 or q.expected_answer.strip().lower() in ans_lower:
                graded.append(
                    GradedQuestion(
                        question_id=q.question_id,
                        earned_points=q.points,
                        max_points=q.points,
                        error_category="dogru",
                        feedback="Rubrik adımlarının tamamına yakını doğru karşılandı.",
                    )
                )
            elif ratio >= 0.3:
                earned = max(1, int(round(q.points * ratio)))
                graded.append(
                    GradedQuestion(
                        question_id=q.question_id,
                        earned_points=earned,
                        max_points=q.points,
                        error_category="eksik_adim",
                        feedback="Doğru yaklaşım var ancak ara adımlar/kilit kavramlar eksik.",
                    )
                )
                recommendations.append(f"{q.topic}: Ara türetme adımlarını pekiştirin.")
            else:
                graded.append(
                    GradedQuestion(
                        question_id=q.question_id,
                        earned_points=0,
                        max_points=q.points,
                        error_category="kavram_hatasi",
                        feedback=(
                            "Yanıt beklenen kavramla uyuşmuyor. "
                            f"Beklenen ana noktalar: {', '.join(rubric[:3])}"
                        ),
                    )
                )
                recommendations.append(
                    f"{q.topic}: Feynman özetinden temel mantığı yeniden çalışın."
                )

        total_earned = sum(g.earned_points for g in graded)
        total_possible = sum(g.max_points for g in graded)
        pct = round((total_earned / float(max(1, total_possible))) * 100.0, 1)

        return GradingReport(
            course_name=exam.course_name,
            total_earned=total_earned,
            total_possible=total_possible,
            percentage=pct,
            items=graded,
            study_recommendations=recommendations,
        )

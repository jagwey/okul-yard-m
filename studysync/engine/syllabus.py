"""İzlence (Syllabus) boşluk takibi, kaçırılan ders tespiti ve slayt-not eşleştirici."""

from __future__ import annotations

import re

from studysync.models import (
    LmsResource,
    LmsSnapshot,
    ParsedNotebook,
    SyllabusGap,
    SyllabusGapReport,
    SyllabusTopic,
)

_STOPWORDS = {"ve", "veya", "ile", "bir", "the", "and", "of", "in", "for", "ders", "hafta"}


def _tokenize(text: str) -> set[str]:
    tokens = {
        tok
        for tok in re.findall(r"[a-zA-ZçğıöşüÇĞİÖŞÜ0-9]{3,}", text.lower())
        if tok not in _STOPWORDS
    }
    return tokens


def _topic_matches_text(topic: SyllabusTopic, haystack: str) -> bool:
    hay_lower = haystack.lower()
    if topic.title.lower() in hay_lower:
        return True
    for kw in topic.keywords:
        if kw.strip() and kw.strip().lower() in hay_lower:
            return True
    title_tokens = _tokenize(topic.title)
    if title_tokens and len(title_tokens & _tokenize(haystack)) >= min(2, len(title_tokens)):
        return True
    return False


class SlideNoteMatcher:
    """Her defter sayfasını en alakalı LMS slayt/kaynaklarıyla eşleştirir."""

    @staticmethod
    def match(
        notebook: ParsedNotebook,
        lms_resources: list[LmsResource],
    ) -> dict[int, list[str]]:
        matches: dict[int, list[str]] = {}
        for page in notebook.pages:
            hints = " ".join(
                ann.text_hint for ann in page.annotations if ann.text_hint
            )
            page_tokens = _tokenize(f"{page.text_content} {hints}")
            matched_titles: list[str] = []
            for res in lms_resources:
                res_tokens = _tokenize(f"{res.title} {res.course}")
                if page_tokens and res_tokens and (page_tokens & res_tokens):
                    matched_titles.append(res.title)
            matches[page.page_index] = matched_titles
        return matches


class SyllabusTracker:
    """Dönem izlencesini defter notları ve LMS materyalleriyle karşılaştırıp eksikleri bulur."""

    @staticmethod
    def analyze_gaps(
        course_name: str,
        topics: list[SyllabusTopic],
        notebook: ParsedNotebook,
        lms: LmsSnapshot | None = None,
    ) -> SyllabusGapReport:
        page_texts = [
            f"{p.text_content}\n"
            + "\n".join(ann.text_hint for ann in p.annotations if ann.text_hint)
            for p in notebook.pages
        ]
        combined_notes = "\n".join(page_texts)

        resources = lms.resources if lms is not None else []
        announcements = lms.announcements if lms is not None else []

        covered_weeks: list[int] = []
        missing_weeks: list[int] = []
        gaps: list[SyllabusGap] = []

        for topic in sorted(topics, key=lambda t: t.week):
            has_notes = _topic_matches_text(topic, combined_notes)

            matched_res = [
                res.title
                for res in resources
                if _topic_matches_text(topic, f"{res.title} {res.course}")
            ]
            ann_hit = any(
                _topic_matches_text(topic, f"{a.title} {a.body}")
                for a in announcements
            )
            has_lms = bool(matched_res or ann_hit)

            if has_notes:
                covered_weeks.append(topic.week)
            else:
                missing_weeks.append(topic.week)
                if has_lms:
                    rec = (
                        f"{topic.week}. Hafta ({topic.title}) için LMS'te materyal yüklü "
                        "ancak defterinde not bulunamadı — derse giremediysen "
                        "slaytlardan otomatik telafi özeti çıkarılması önerilir."
                    )
                else:
                    rec = (
                        f"{topic.week}. Hafta ({topic.title}) için hem defter notu "
                        "hem LMS kaynağı henüz bulunamadı."
                    )
                gaps.append(
                    SyllabusGap(
                        week=topic.week,
                        topic=topic.title,
                        has_lms_material=has_lms,
                        has_student_notes=False,
                        matched_resources=matched_res,
                        recommendation=rec,
                    )
                )

        return SyllabusGapReport(
            course_name=course_name,
            covered_weeks=covered_weeks,
            missing_weeks=missing_weeks,
            gaps=gaps,
        )

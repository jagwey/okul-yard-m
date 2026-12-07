"""API anahtarı olmadan Ücretsiz Öğrenci Gemini Pro / NotebookLM arayüzüyle çalışma köprüsü."""

from __future__ import annotations

from pathlib import Path

from studysync.ai.base import (
    build_synthesis_prompt,
    format_diff_context_markdown,
    parse_bundle_from_text,
)
from studysync.models import (
    DiffResult,
    LmsSnapshot,
    ParsedNotebook,
    StudyBundle,
    TokenUsageStats,
)


class StudentGeminiPackProvider:
    """API anahtarı gerektirmeden öğrenci Gemini Pro veya NotebookLM web/mobil köprüsü kurar."""

    @staticmethod
    def export_pack(
        output_dir: Path | str,
        notebook: ParsedNotebook,
        diff: DiffResult,
        lms: LmsSnapshot | None = None,
        socratic_mode: bool = True,
    ) -> dict[str, Path]:
        """Değişen + Kayan İkili sayfalar için `source_bundle.md` ve `gemini_prompt.txt` üretir."""
        out = Path(output_dir)
        out.mkdir(parents=True, exist_ok=True)

        source_md = format_diff_context_markdown(diff, notebook, lms=lms)
        prompt_txt = build_synthesis_prompt(
            diff=diff, notebook=notebook, lms=lms, socratic_mode=socratic_mode
        )

        source_path = out / "source_bundle.md"
        prompt_path = out / "gemini_prompt.txt"
        source_path.write_text(source_md, encoding="utf-8")
        prompt_path.write_text(prompt_txt, encoding="utf-8")
        return {
            "source_bundle": source_path,
            "gemini_prompt": prompt_path,
        }

    @staticmethod
    def ingest_response(
        response_text: str,
        course_name: str,
        diff_savings_percent: float = 0.0,
    ) -> StudyBundle:
        """Öğrencinin Gemini / NotebookLM'den kopyaladığı JSON veya Markdown yanıtını StudyBundle'a dönüştürür."""
        bundle = parse_bundle_from_text(
            response_text, course_name=course_name, verify_math=True
        )
        bundle.token_usage = TokenUsageStats(
            provider="student_pack",
            model_fast="student-gemini-web",
            model_strong="student-gemini-pro-web",
            input_tokens=0,
            output_tokens=0,
            estimated_cost_usd=0.0,
            diff_savings_percent=diff_savings_percent,
        )
        return bundle

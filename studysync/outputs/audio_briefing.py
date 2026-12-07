"""3 dakikalık Türkçe Podcast / Sesli Özet senaryo ve TTS üreticisi."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Callable

from studysync.models import StudyBundle

TtsBackendFn = Callable[[str, Path], Path]


def latex_to_turkish_speech(text: str) -> str:
    """LaTeX matematik sembollerini akıcı Türkçe konuşma metnine çevirir."""
    out = text.replace("$$", "").replace("$", "")
    out = re.sub(r"\\frac\{([^}]+)\}\{([^}]+)\}", r"\1 bölü \2", out)
    out = re.sub(r"\\sqrt\{([^}]+)\}", r"karekök \1", out)
    replacements = (
        (r"\int", "integral "),
        (r"\sum", "toplam "),
        (r"\lim", "limit "),
        (r"\infty", "sonsuz "),
        (r"\lambda", "lambda "),
        (r"\alpha", "alfa "),
        (r"\beta", "beta "),
        (r"\theta", "teta "),
        (r"\Delta", "delta "),
        (r"\pi", "pi "),
        (r"\cdot", " çarpı "),
        (r"\times", " çarpı "),
        (r"\le", " küçük eşittir "),
        (r"\ge", " büyük eşittir "),
        (r"\neq", " eşit değildir "),
        ("^2", " kare"),
        ("^3", " küp"),
    )
    for src, dst in replacements:
        out = out.replace(src, dst)
    out = re.sub(r"\^\{([^}]+)\}", r" üssü \1", out)
    out = re.sub(r"\\[a-zA-Z]+", "", out)
    out = re.sub(r"\s+", " ", out).strip()
    return out


def build_podcast_script(bundle: StudyBundle) -> str:
    """Yolda dinlemelik ~3 dakikalık Türkçe sesli ders özeti senaryosu oluşturur."""
    sections: list[str] = [
        f"Merhaba! StudySync günlük sesli özetine hoş geldin. Bugünkü dersimiz: {bundle.course_name}.",
    ]

    if bundle.feynman_summary:
        sections.append("Önce üç cümlede dersin özünü hatırlayalım:")
        for idx, sentence in enumerate(bundle.feynman_summary[:3], start=1):
            sections.append(f"{idx}. {latex_to_turkish_speech(sentence)}")

    if bundle.board_error_flags:
        sections.append("Küçük bir tahta notu kontrolü:")
        for flag in bundle.board_error_flags[:2]:
            sections.append(
                f"Sayfa {flag.page_index}'de {latex_to_turkish_speech(flag.student_wrote)} "
                f"yazmışsın, ancak doğrusu {latex_to_turkish_speech(flag.likely_intended)} görünüyor. "
                f"{flag.explanation}"
            )

    if bundle.formulas_and_theorems:
        sections.append("Günün kritik formülleri:")
        for formula in bundle.formulas_and_theorems[:3]:
            sections.append(latex_to_turkish_speech(formula) + ".")

    if bundle.socratic_homeworks:
        sections.append(
            f"Bugün yeşil ile işaretlediğin {len(bundle.socratic_homeworks)} ödev sorusu var. "
            f"İlk soru için ipucu: {latex_to_turkish_speech(bundle.socratic_homeworks[0].hint_1_method)}"
        )

    if bundle.exam_traps:
        sections.append(
            "Son olarak sınav tuzağı uyarısı: "
            + latex_to_turkish_speech(bundle.exam_traps[0])
        )

    if bundle.deadlines:
        dl = bundle.deadlines[0]
        sections.append(
            f"Takvim hatırlatması: {dl.title} için son tarih {dl.due_at.strftime('%d %m %Y')}."
        )

    sections.append("İyi çalışmalar, bir sonraki derste görüşmek üzere!")
    return "\n\n".join(sections)


class AudioBriefingGenerator:
    """Türkçe podcast senaryosunu diske yazar ve varsa TTS motoruyla ses üretir."""

    @staticmethod
    def generate(
        bundle: StudyBundle,
        output_dir: Path | str,
        tts_backend: TtsBackendFn | None = None,
    ) -> dict[str, str]:
        out = Path(output_dir)
        out.mkdir(parents=True, exist_ok=True)
        script = build_podcast_script(bundle)
        script_path = out / "podcast_script.txt"
        script_path.write_text(script, encoding="utf-8")

        word_count = len(script.split())
        est_minutes = max(0.5, round(word_count / 130.0, 1))
        result: dict[str, str] = {
            "script_path": str(script_path),
            "word_count": str(word_count),
            "estimated_minutes": str(est_minutes),
        }
        if tts_backend is not None:
            audio_target = out / "podcast_briefing.mp3"
            produced = tts_backend(script, audio_target)
            result["audio_path"] = str(produced)
        return result

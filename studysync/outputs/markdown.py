"""Obsidian uyumlu çalışma Markdown'ı, Sokratik ödev blokları ve Formül Kağıdı (MD/Typst) üreticisi."""

from __future__ import annotations

from typing import Literal

from studysync.models import SocraticHomework, StudyBundle


def _verification_badge(hw: SocraticHomework) -> str:
    if hw.verification is None:
        return ""
    if hw.verification.verified:
        return (
            f" ✅ **Matematik Doğrulandı** (`{hw.verification.method}`: "
            f"`{hw.verification.expression}` = `{hw.verification.expected}`)"
        )
    return (
        f" ⚠️ **Doğrulama Uyarısı** (`{hw.verification.method}`: "
        f"{hw.verification.detail})"
    )


def render_study_markdown(
    bundle: StudyBundle,
    obsidian_frontmatter: bool = True,
    socratic: bool = True,
) -> str:
    """StudyBundle nesnesini 6+1 katmanlı Sokratik ve Obsidian uyumlu Markdown'a dönüştürür."""
    lines: list[str] = []
    slug_tag = bundle.course_name.lower().replace(" ", "-")

    if obsidian_frontmatter:
        lines.extend(
            [
                "---",
                f'course: "{bundle.course_name}"',
                f'generated_at: "{bundle.generated_at.isoformat()}"',
                "tags:",
                "  - studysync",
                f"  - {slug_tag}",
            ]
        )
        if bundle.notebooklm_url:
            lines.append(f'notebooklm_url: "{bundle.notebooklm_url}"')
        lines.extend(["---", ""])

    lines.append(f"# {bundle.course_name} — StudySync Çalışma Paketi")
    if bundle.notebooklm_url:
        lines.append(f"> 📓 Gemini Notebook bağlantısı: {bundle.notebooklm_url}")
    lines.append(f"> İlgili formül kağıdı: [[{bundle.course_name} - Formül Kağıdı]]")
    lines.append("")

    # 1. Feynman Özeti
    lines.append("## 🎯 1. 3 Cümlede Feynman Özeti")
    if bundle.feynman_summary:
        for idx, sentence in enumerate(bundle.feynman_summary, start=1):
            lines.append(f"{idx}. {sentence}")
    else:
        lines.append("- Özet henüz üretilmedi.")
    lines.append("")

    # 2. Kilit Örnekler & Tahta Hatası Dedektörü
    lines.append("## 📝 2. Hocanın Çözdüğü Kilit Örnekler & Tam İspatlar")
    if bundle.key_examples_and_proofs:
        for ex in bundle.key_examples_and_proofs:
            lines.append(f"- {ex}")
    else:
        lines.append("- Bu oturum için ek örnek/ispat kaydedilmedi.")
    if bundle.board_error_flags:
        lines.append("")
        lines.append("### ⚠️ Tahta Hatası Dedektörü")
        for flag in bundle.board_error_flags:
            lines.append(
                f"- **Sayfa {flag.page_index}:** Yazılan `{flag.student_wrote}` → "
                f"Muhtemel doğrusu `{flag.likely_intended}` ({flag.explanation})"
            )
    lines.append("")

    # 3. Yeşil Ödev Çözümleri (Sokratik veya Direkt)
    lines.append("## 🟢 3. Renk Kodlu (Yeşil) Ödevlerin Adım Adım Çözümü")
    if bundle.socratic_homeworks:
        for idx, hw in enumerate(bundle.socratic_homeworks, start=1):
            badge = _verification_badge(hw)
            lines.append(f"### Ödev {idx} (Sayfa {hw.source_page}): {hw.problem_summary}")
            if badge:
                lines.append(badge.strip())
            if socratic:
                lines.extend(
                    [
                        "<details>",
                        "<summary>İpucu 1 (Hangi yöntem/teorem?)</summary>",
                        "",
                        hw.hint_1_method or "İlgili ders formülünü belirleyin.",
                        "",
                        "</details>",
                        "<details>",
                        "<summary>İpucu 2 (İlk adım)</summary>",
                        "",
                        hw.hint_2_first_step or "Verilen değerleri denklemde yerine koyun.",
                        "",
                        "</details>",
                        "<details>",
                        "<summary>Tam Çözüm (Spoiler)</summary>",
                        "",
                        hw.full_solution_latex,
                        "",
                        "</details>",
                    ]
                )
            else:
                lines.append(f"- **Çözüm:** {hw.full_solution_latex}")
            lines.append("")
    else:
        lines.append("- Yeşil işaretli ödev görevi bulunmadı.")
        lines.append("")

    # 4. Kırmızı Anlaşılmayan Yerler
    lines.append("## 🔴 4. Anlaşılmayan Bölümler (Sıfırdan Anlatım)")
    if bundle.confused_explanations:
        for item in bundle.confused_explanations:
            lines.append(f"- {item}")
    else:
        lines.append("- Kırmızı işaretli takılma noktası bulunmadı.")
    lines.append("")

    # 5. Mavi Formüller + Çıkmış Sınav Soruları
    lines.append("## 🔵 5. Formüller, Teoremler & Çıkmış Sınav Soruları")
    if bundle.formulas_and_theorems:
        lines.append("### Formüller & Teoremler")
        for f in bundle.formulas_and_theorems:
            lines.append(f"- {f}")
    if bundle.matched_past_questions:
        lines.append("### 🏛️ Konuyla Eşleşen Çıkmış Sınav Soruları")
        for q in bundle.matched_past_questions:
            lines.append(f"- {q}")
    if not bundle.formulas_and_theorems and not bundle.matched_past_questions:
        lines.append("- Mavi formül veya eşleşen çıkmış soru eklenmedi.")
    lines.append("")

    # 6. Active Recall Kartları & Sınav Tuzakları
    lines.append("## 🧠 6. Active Recall Kartları & ⚠️ Sınav Tuzakları")
    if bundle.active_recall_cards:
        for idx, card in enumerate(bundle.active_recall_cards, start=1):
            trap = (
                f" _(Sınav Tuzağı: {card.exam_trap_warning})_"
                if card.exam_trap_warning
                else ""
            )
            lines.append(f"- **Kart {idx}:** {card.front} → {card.back}{trap}")
    if bundle.exam_traps:
        lines.append("### ⚠️ Kritik Sınav Tuzakları")
        for trap in bundle.exam_traps:
            lines.append(f"- {trap}")
    if not bundle.active_recall_cards and not bundle.exam_traps:
        lines.append("- Active Recall kartı üretilmedi.")
    lines.append("")

    # 7. Günün LMS Özeti & Teslim Tarihleri
    lines.append("## 📢 7. Günün LMS Özeti (Bilmen Gerekenler)")
    if bundle.lms_briefing:
        for b in bundle.lms_briefing:
            lines.append(f"- {b}")
    if bundle.deadlines:
        lines.append("### 🗓️ Yaklaşan Teslim & Sınav Tarihleri")
        for dl in bundle.deadlines:
            lines.append(
                f"- **[{dl.kind.upper()}]** {dl.title} — `{dl.due_at.strftime('%Y-%m-%d %H:%M')}`"
            )
    if not bundle.lms_briefing and not bundle.deadlines:
        lines.append("- Yeni LMS duyurusu veya teslim tarihi yok.")

    if bundle.token_usage:
        tu = bundle.token_usage
        lines.extend(
            [
                "",
                "---",
                f"_Sağlayıcı: `{tu.provider}` | Modeller: `{tu.model_fast}` / `{tu.model_strong}` | "
                f"Token: {tu.input_tokens} giriş / {tu.output_tokens} çıkış | "
                f"Tahmini Maliyet: ${tu.estimated_cost_usd:.4f} | "
                f"Diff Tasarrufu: %{tu.diff_savings_percent}_",
            ]
        )

    return "\n".join(lines).strip() + "\n"


def render_cheat_sheet(
    bundle: StudyBundle,
    format: Literal["markdown", "typst"] = "markdown",
) -> str:
    """Mavi formül/teoremler ve sınav tuzaklarından tek sayfalık Cheat Sheet üretir."""
    if format == "typst":
        lines = [
            '#set page(paper: "a4", margin: 1.2cm, columns: 2)',
            '#set text(font: "New Computer Modern", size: 9.5pt)',
            f"= {bundle.course_name} — Sınav Formül Kağıdı",
            "",
            "== Formüller ve Teoremler",
        ]
        if bundle.formulas_and_theorems:
            for item in bundle.formulas_and_theorems:
                escaped = item.replace("#", r"\#")
                lines.append(f"- {escaped}")
        else:
            lines.append("- Henüz formül eklenmedi.")
        lines.extend(["", "== Sınav Tuzakları"])
        if bundle.exam_traps:
            for trap in bundle.exam_traps:
                lines.append(f"- {trap.replace('#', chr(92) + '#')}")
        else:
            lines.append("- Özel sınav tuzağı belirtilmedi.")
        return "\n".join(lines).strip() + "\n"

    lines = [
        f"# {bundle.course_name} — Tek Sayfalık Formül Kağıdı (Cheat Sheet)",
        "",
        "## 🔵 Formüller ve Teoremler",
    ]
    if bundle.formulas_and_theorems:
        for item in bundle.formulas_and_theorems:
            lines.append(f"- {item}")
    else:
        lines.append("- Henüz mavi işaretli formül eklenmedi.")

    lines.extend(["", "## ⚠️ Sınav Tuzakları & Kısa Hatırlatmalar"])
    if bundle.exam_traps:
        for trap in bundle.exam_traps:
            lines.append(f"- {trap}")
    else:
        lines.append("- Özel sınav tuzağı belirtilmedi.")

    return "\n".join(lines).strip() + "\n"

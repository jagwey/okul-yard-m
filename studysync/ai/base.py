"""AI sağlayıcı tabanı, ModelRouter, JSON/Markdown prompt ve yanıt ayrıştırıcıları."""

from __future__ import annotations

import json
import re
from abc import ABC, abstractmethod
from datetime import datetime, timezone
from typing import Any

from studysync.engine.verifier import MathVerifier
from studysync.models import (
    ActiveRecallCard,
    BoardErrorFlag,
    DiffResult,
    LmsSnapshot,
    ParsedNotebook,
    SemanticRole,
    SocraticHomework,
    StudyBundle,
)

_CODE_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)

_ROLE_LABELS: dict[SemanticRole, str] = {
    SemanticRole.HOMEWORK_TASK: "🟢 Yeşil (Ödev / Evde Çözülecek)",
    SemanticRole.CONFUSED_EXPLAIN: "🔴 Kırmızı (Anlaşılmayan Yer)",
    SemanticRole.EXAM_IMPORTANT: "🟡 Sarı (Hoca 'Sınavda Çıkar' Dedi)",
    SemanticRole.FORMULA_THEOREM: "🔵 Mavi (Formül / Teorem)",
    SemanticRole.NORMAL: "Normal",
}


class ModelRouter:
    """Görev karmaşıklığına göre ucuz/hızlı veya güçlü model yönlendirmesi yapar."""

    _FAST_TASKS = {"classify", "tag", "filter_lms", "topic_extract", "summary_light"}
    _STRONG_TASKS = {"synthesize", "proof", "homework", "board_error", "exam_prep"}

    def __init__(
        self,
        fast_model: str = "gemini-2.5-flash",
        strong_model: str = "gemini-2.5-pro",
    ) -> None:
        self.fast_model = fast_model
        self.strong_model = strong_model

    def select_model(self, task_kind: str) -> str:
        normalized = task_kind.strip().lower()
        if normalized in self._FAST_TASKS:
            return self.fast_model
        if normalized in self._STRONG_TASKS:
            return self.strong_model
        return self.strong_model


def format_diff_context_markdown(
    diff: DiffResult,
    notebook: ParsedNotebook,
    lms: LmsSnapshot | None = None,
) -> str:
    """Seçili sayfaları (Kayan İkili) ve LMS özetini temiz bir kaynak metne dönüştürür."""
    course = notebook.course_name or notebook.title
    lines: list[str] = [
        f"# StudySync Ders Bağlamı: {course}",
        f"- Defter: {notebook.title} (`{notebook.source_format}`)",
        f"- Toplam sayfa: {diff.total_pages} | İşlenen sayfa: {len(diff.selected_pages)} "
        f"(Token tasarrufu: %{diff.savings_percent})",
        "",
    ]

    if not diff.selected_pages:
        lines.append("Değişen sayfa bulunamadı.")
    else:
        for sel in diff.selected_pages:
            page = sel.page
            reason_tr = (
                "YENİ / DEĞİŞEN DERS SAYFASI"
                if sel.reason == "changed"
                else "ÖNCEKİ DERS BAĞLAMI (Kayan İkili)"
            )
            date_info = f" | Tarih: {page.session_date}" if page.session_date else ""
            lines.append(f"## Sayfa {page.page_index} [{reason_tr}{date_info}]")
            if page.text_content.strip():
                lines.append(page.text_content.strip())
            if page.annotations:
                lines.append("### Anlamsal Renk İşaretleri:")
                for ann in page.annotations:
                    label = _ROLE_LABELS.get(ann.role, ann.role.value)
                    hint = f" — İpucu: {ann.text_hint}" if ann.text_hint else ""
                    lines.append(
                        f"- **{label}** (vuruş={ann.stroke_count}, "
                        f"kutu=[{ann.bbox.min_x:.0f},{ann.bbox.min_y:.0f},"
                        f"{ann.bbox.max_x:.0f},{ann.bbox.max_y:.0f}]){hint}"
                    )
            lines.append("")

    if lms is not None:
        lines.append(f"## Üniversite LMS Özeti ({lms.university_id})")
        if lms.announcements:
            lines.append("### Son Duyurular")
            for ann in lms.announcements:
                lines.append(
                    f"- **{ann.title}** ({ann.course} | {ann.published_at.date().isoformat()}): "
                    f"{ann.body.strip()}"
                )
        if lms.resources:
            lines.append("### Ders Materyalleri / Slaytlar")
            for res in lms.resources:
                lines.append(f"- [{res.title}]({res.url}) ({res.course})")
        if lms.deadlines:
            lines.append("### Yaklaşan Teslim & Sınav Tarihleri")
            for dl in lms.deadlines:
                lines.append(
                    f"- [{dl.kind.upper()}] {dl.title} — {dl.due_at.strftime('%Y-%m-%d %H:%M')}"
                )
        lines.append("")

    return "\n".join(lines).strip()


def build_synthesis_prompt(
    diff: DiffResult,
    notebook: ParsedNotebook,
    lms: LmsSnapshot | None = None,
    socratic_mode: bool = True,
) -> str:
    """6+1 katmanlı yapılandırılmış JSON çıktısı isteyen StudySync sistem/kullanıcı istemi."""
    context_md = format_diff_context_markdown(diff, notebook, lms=lms)
    socratic_note = (
        "Yeşil renkli ödevler için doğrudan çözümden önce `hint_1_method` ve "
        "`hint_2_first_step` kademeli Sokratik ipuçlarını mutlaka doldur."
        if socratic_mode
        else "Yeşil renkli ödevler için adım adım tam çözüm üret."
    )

    schema_desc = """{
  "feynman_summary": ["Cümle 1", "Cümle 2", "Cümle 3"],
  "key_examples_and_proofs": ["LaTeX destekli örnek veya ispat..."],
  "board_error_flags": [
    {
      "page_index": 1,
      "student_wrote": "Öğrencinin yazdığı ifade",
      "likely_intended": "Olması gereken ifade",
      "explanation": "Tahtadan kopyalarken olası işaret/sınır hatası açıklaması"
    }
  ],
  "socratic_homeworks": [
    {
      "source_page": 1,
      "problem_summary": "Yeşil işaretli ödev sorusu",
      "hint_1_method": "Hangi teorem/yöntem kullanılmalı?",
      "hint_2_first_step": "İlk adım nedir?",
      "full_solution_latex": "Adım adım LaTeX çözümü",
      "verification_check": {
        "lhs": "(x - 1) * (x + 1)",
        "rhs": "x**2 - 1",
        "variable": "x"
      }
    }
  ],
  "confused_explanations": ["Kırmızı işaretli kısımlar için sıfırdan Feynman anlatımı"],
  "formulas_and_theorems": ["Mavi işaretli formül/teoremler (LaTeX)"],
  "matched_past_questions": ["Konuyla eşleşen çıkmış sınav sorusu ve kısa çözümü"],
  "active_recall_cards": [
    {
      "front": "Soru / Kavram",
      "back": "Net cevap",
      "tags": ["konu-etiketi"],
      "exam_trap_warning": "Varsa sınav tuzağı uyarısı"
    }
  ],
  "exam_traps": ["Sarı işaretli veya sık yapılan sınav tuzakları"],
  "lms_briefing": ["Günün LMS özeti maddeleri"]
}"""

    return (
        "Sen uzman bir üniversite akademik asistanısın. Aşağıdaki ders notu sayfalarını "
        "(Kayan İkili bağlamı dahil) ve varsa LMS verilerini analiz et.\n"
        f"{socratic_note}\n"
        "Ayrıca el yazısında tahtadan kopyalarken yapılmış olası işaret/sınır hatalarını "
        "`board_error_flags` içinde belirt ve her ödev için Python/SymPy ile doğrulanabilecek "
        "Python sözdizimli `verification_check` (`lhs`, `rhs`, `variable`) alanını doldur.\n\n"
        "Yalnızca geçerli JSON döndür (ek açıklama ekleme). Şema:\n"
        f"{schema_desc}\n\n"
        "--- DERS VERİSİ ---\n"
        f"{context_md}"
    )


def _extract_json_payload(raw_text: str) -> dict[str, Any]:
    text = raw_text.strip()
    fence_match = _CODE_FENCE_RE.search(text)
    if fence_match:
        candidate = fence_match.group(1).strip()
        try:
            loaded = json.loads(candidate)
            if isinstance(loaded, dict):
                return loaded
        except json.JSONDecodeError:
            pass

    start = text.find("{")
    end = text.rfind("}")
    if start != -1 and end > start:
        loaded = json.loads(text[start : end + 1])
        if isinstance(loaded, dict):
            return loaded

    raise ValueError("Yanıt içinde geçerli JSON nesnesi bulunamadı.")


def parse_bundle_json(
    raw_text: str,
    course_name: str,
    verify_math: bool = True,
) -> StudyBundle:
    """Ham JSON AI yanıtını StudyBundle nesnesine çevirir ve ödevleri doğrular."""
    data = _extract_json_payload(raw_text)

    socratic_items: list[SocraticHomework] = []
    for raw_hw in data.get("socratic_homeworks", []) or []:
        if not isinstance(raw_hw, dict):
            continue
        ver_result = None
        v_check = raw_hw.get("verification_check")
        if verify_math and isinstance(v_check, dict):
            lhs = str(v_check.get("lhs") or "").strip()
            rhs = str(v_check.get("rhs") or "").strip()
            var = str(v_check.get("variable") or "x").strip() or "x"
            if lhs and rhs:
                ver_result = MathVerifier.verify_equivalence(lhs, rhs, variable=var)
        socratic_items.append(
            SocraticHomework(
                source_page=int(raw_hw.get("source_page") or 1),
                problem_summary=str(raw_hw.get("problem_summary") or ""),
                hint_1_method=str(raw_hw.get("hint_1_method") or ""),
                hint_2_first_step=str(raw_hw.get("hint_2_first_step") or ""),
                full_solution_latex=str(raw_hw.get("full_solution_latex") or ""),
                verification=ver_result,
            )
        )

    board_flags = [
        BoardErrorFlag.model_validate(item)
        for item in (data.get("board_error_flags") or [])
        if isinstance(item, dict)
    ]

    cards: list[ActiveRecallCard] = []
    for raw_card in data.get("active_recall_cards", []) or []:
        if isinstance(raw_card, dict):
            cards.append(ActiveRecallCard.model_validate(raw_card))

    def _str_list(key: str) -> list[str]:
        val = data.get(key) or []
        return [str(x).strip() for x in val if str(x).strip()]

    return StudyBundle(
        course_name=str(data.get("course_name") or course_name),
        generated_at=datetime.now(timezone.utc),
        feynman_summary=_str_list("feynman_summary"),
        key_examples_and_proofs=_str_list("key_examples_and_proofs"),
        board_error_flags=board_flags,
        socratic_homeworks=socratic_items,
        confused_explanations=_str_list("confused_explanations"),
        formulas_and_theorems=_str_list("formulas_and_theorems"),
        matched_past_questions=_str_list("matched_past_questions"),
        active_recall_cards=cards,
        exam_traps=_str_list("exam_traps"),
        lms_briefing=_str_list("lms_briefing"),
        notebooklm_url=data.get("notebooklm_url"),
    )


def parse_bundle_from_text(
    raw_text: str,
    course_name: str,
    verify_math: bool = True,
) -> StudyBundle:
    """Önce JSON ayrıştırmayı dener; düz Markdown (NotebookLM / Gemini Web) ise bölümlere ayırır."""
    try:
        return parse_bundle_json(raw_text, course_name=course_name, verify_math=verify_math)
    except (ValueError, json.JSONDecodeError):
        pass

    sections: dict[str, list[str]] = {
        "feynman": [],
        "examples": [],
        "homework": [],
        "confused": [],
        "formulas": [],
        "past": [],
        "cards": [],
        "traps": [],
        "lms": [],
    }
    current = "feynman"
    for line in raw_text.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        lower = stripped.lower()
        if stripped.startswith("#"):
            if "feynman" in lower or "özet" in lower or "ozet" in lower:
                current = "feynman"
            elif "örnek" in lower or "ornek" in lower or "ispat" in lower:
                current = "examples"
            elif "ödev" in lower or "odev" in lower or "yeşil" in lower:
                current = "homework"
            elif "anlaşıl" in lower or "kırmızı" in lower:
                current = "confused"
            elif "formül" in lower or "formul" in lower or "teorem" in lower or "mavi" in lower:
                current = "formulas"
            elif "çıkmış" in lower or "cikmis" in lower:
                current = "past"
            elif "recall" in lower or "anki" in lower or "kart" in lower:
                current = "cards"
            elif "tuzak" in lower:
                current = "traps"
            elif "lms" in lower or "duyuru" in lower:
                current = "lms"
            continue
        clean_item = stripped.lstrip("-*• ").strip()
        if clean_item:
            sections[current].append(clean_item)

    cards: list[ActiveRecallCard] = []
    for item in sections["cards"]:
        if "::" in item:
            front, back = item.split("::", 1)
            cards.append(ActiveRecallCard(front=front.strip(), back=back.strip()))
        elif "->" in item:
            front, back = item.split("->", 1)
            cards.append(ActiveRecallCard(front=front.strip(), back=back.strip()))
        else:
            cards.append(ActiveRecallCard(front=item, back="Notlardan gözden geçir."))

    homeworks: list[SocraticHomework] = []
    for idx, hw_text in enumerate(sections["homework"], start=1):
        homeworks.append(
            SocraticHomework(
                source_page=idx,
                problem_summary=hw_text,
                hint_1_method="Ders notundaki ilgili formülü/yöntemi belirle.",
                hint_2_first_step="Bilinen değerleri yerine yazarak denklemi kur.",
                full_solution_latex=hw_text,
            )
        )

    return StudyBundle(
        course_name=course_name,
        generated_at=datetime.now(timezone.utc),
        feynman_summary=sections["feynman"][:3]
        or ["Dışa aktarılan metin özetlendi."],
        key_examples_and_proofs=sections["examples"],
        socratic_homeworks=homeworks,
        confused_explanations=sections["confused"],
        formulas_and_theorems=sections["formulas"],
        matched_past_questions=sections["past"],
        active_recall_cards=cards,
        exam_traps=sections["traps"],
        lms_briefing=sections["lms"],
    )


class BaseAIProvider(ABC):
    """Tüm AI sentez sağlayıcıları için soyut arayüz."""

    @abstractmethod
    def synthesize_study_bundle(
        self,
        diff: DiffResult,
        notebook: ParsedNotebook,
        lms: LmsSnapshot | None = None,
        socratic_mode: bool = True,
    ) -> StudyBundle:
        """Seçili sayfalar ve LMS bağlamından StudyBundle üretir."""

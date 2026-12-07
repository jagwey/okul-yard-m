"""Pydantic v2 veri modelleri: not sayfaları, anlamsal renkler, diff, LMS ve StudyBundle."""

from __future__ import annotations

from datetime import datetime, timezone
from enum import Enum
from typing import Literal

from pydantic import BaseModel, Field


class SemanticRole(str, Enum):
    """El yazısı renk kodlarına karşılık gelen anlamsal roller."""

    HOMEWORK_TASK = "HOMEWORK_TASK"
    CONFUSED_EXPLAIN = "CONFUSED_EXPLAIN"
    EXAM_IMPORTANT = "EXAM_IMPORTANT"
    FORMULA_THEOREM = "FORMULA_THEOREM"
    NORMAL = "NORMAL"


class BoundingBox(BaseModel):
    """Sayfa koordinatlarında dikdörtgen kapsama alanı."""

    min_x: float
    min_y: float
    max_x: float
    max_y: float

    def overlaps_or_near(self, other: "BoundingBox", margin: float = 24.0) -> bool:
        """İki kutu kesişiyor veya margin mesafesi içinde komşuysa True döner."""
        return not (
            self.max_x + margin < other.min_x
            or other.max_x + margin < self.min_x
            or self.max_y + margin < other.min_y
            or other.max_y + margin < self.min_y
        )

    def union(self, other: "BoundingBox") -> "BoundingBox":
        """İki kutuyu kapsayan en küçük birleşik kutuyu döndürür."""
        return BoundingBox(
            min_x=min(self.min_x, other.min_x),
            min_y=min(self.min_y, other.min_y),
            max_x=max(self.max_x, other.max_x),
            max_y=max(self.max_y, other.max_y),
        )


class SemanticAnnotation(BaseModel):
    """Renk kodlu vuruş veya kümelenmiş anlamsal bölge."""

    role: SemanticRole
    color_argb: int
    hue_deg: float
    saturation: float
    value: float
    bbox: BoundingBox
    stroke_count: int = 1
    text_hint: str | None = None
    timestamp: datetime | None = None


class ParsedPage(BaseModel):
    """Tek bir ders notu sayfasının ayrıştırılmış temsili."""

    page_id: str
    page_index: int
    last_updated: datetime | None = None
    session_date: str | None = None
    text_content: str = ""
    template_hash: str = ""
    annotations: list[SemanticAnnotation] = Field(default_factory=list)
    image_bytes_b64: str | None = None
    content_hash: str = ""


class ParsedNotebook(BaseModel):
    """Tam bir defter/belgenin ayrıştırılmış temsili."""

    notebook_id: str
    title: str
    source_path: str
    source_format: str
    course_name: str | None = None
    pages: list[ParsedPage] = Field(default_factory=list)
    parse_warnings: list[str] = Field(default_factory=list)


class DiffPageSelection(BaseModel):
    """Diff motorunun neden seçtiği bilgisini taşıyan sayfa sarmalayıcısı."""

    page: ParsedPage
    reason: Literal["changed", "previous_lecture_context"]


class DiffResult(BaseModel):
    """Delta / Kayan İkili Diff motoru çıktısı."""

    notebook_id: str
    total_pages: int
    changed_pages: list[ParsedPage] = Field(default_factory=list)
    context_pages: list[ParsedPage] = Field(default_factory=list)
    selected_pages: list[DiffPageSelection] = Field(default_factory=list)
    unchanged_count: int = 0
    savings_percent: float = 0.0


class LmsConfig(BaseModel):
    """Üniversite LMS yapılandırma şeması (topluluk JSON dosyaları ile uyumlu)."""

    university_id: str
    university_name: str
    adapter: Literal["sakai", "moodle", "canvas", "generic"]
    base_url: str
    auth_mode: Literal["webview_cookie", "token", "none"] = "webview_cookie"
    lookback_hours: int = 48
    selectors: dict[str, str] = Field(default_factory=dict)
    endpoints: dict[str, str] = Field(default_factory=dict)


class LmsAnnouncement(BaseModel):
    """LMS duyuru kaydı."""

    announcement_id: str
    title: str
    body: str = ""
    course: str = ""
    published_at: datetime
    url: str | None = None


class LmsResource(BaseModel):
    """LMS ders materyali / slayt / geçmiş sınav dosyası."""

    resource_id: str
    title: str
    course: str = ""
    url: str
    mime_type: str = "application/octet-stream"
    updated_at: datetime | None = None


class LmsDeadline(BaseModel):
    """LMS'ten çıkarılan ödev, quiz veya sınav teslim tarihi."""

    title: str
    course: str = ""
    due_at: datetime
    kind: Literal["homework", "quiz", "midterm", "final", "other"] = "other"
    url: str | None = None


class LmsSnapshot(BaseModel):
    """Tek bir senkronizasyonda LMS'ten alınan filtrelenmiş özet."""

    university_id: str
    fetched_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    announcements: list[LmsAnnouncement] = Field(default_factory=list)
    resources: list[LmsResource] = Field(default_factory=list)
    deadlines: list[LmsDeadline] = Field(default_factory=list)


class VerificationResult(BaseModel):
    """Matematiksel ifade/çözüm doğrulama sonucu."""

    expression: str
    expected: str | None = None
    verified: bool
    method: Literal["sympy", "ast_numeric", "unverified"]
    detail: str


class SocraticHomework(BaseModel):
    """Yeşil ödevler için spoiler'sız kademeli Sokratik çözüm yapısı."""

    source_page: int
    problem_summary: str
    hint_1_method: str
    hint_2_first_step: str
    full_solution_latex: str
    verification: VerificationResult | None = None


class ActiveRecallCard(BaseModel):
    """Anki uyumlu Active Recall çalışma kartı."""

    front: str
    back: str
    tags: list[str] = Field(default_factory=list)
    exam_trap_warning: str | None = None


class BoardErrorFlag(BaseModel):
    """Tahtadan deftere kopyalarken yapılmış olası işaret/sınır hatası uyarısı."""

    page_index: int
    student_wrote: str
    likely_intended: str
    explanation: str


class TokenUsageStats(BaseModel):
    """AI token tüketimi, maliyet ve Diff motoru tasarruf istatistikleri."""

    provider: str
    model_fast: str
    model_strong: str
    input_tokens: int = 0
    output_tokens: int = 0
    estimated_cost_usd: float = 0.0
    diff_savings_percent: float = 0.0


class StudyBundle(BaseModel):
    """StudySync'in yapılandırılmış 6+1 katmanlı nihai ders paketi."""

    course_name: str
    generated_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    feynman_summary: list[str] = Field(default_factory=list)
    key_examples_and_proofs: list[str] = Field(default_factory=list)
    board_error_flags: list[BoardErrorFlag] = Field(default_factory=list)
    socratic_homeworks: list[SocraticHomework] = Field(default_factory=list)
    confused_explanations: list[str] = Field(default_factory=list)
    formulas_and_theorems: list[str] = Field(default_factory=list)
    matched_past_questions: list[str] = Field(default_factory=list)
    active_recall_cards: list[ActiveRecallCard] = Field(default_factory=list)
    exam_traps: list[str] = Field(default_factory=list)
    lms_briefing: list[str] = Field(default_factory=list)
    deadlines: list[LmsDeadline] = Field(default_factory=list)
    token_usage: TokenUsageStats | None = None
    notebooklm_url: str | None = None


class NotebookSyncResult(BaseModel):
    """Resmi Gemini Notebook API yükleme sonucu."""

    notebook_name: str
    notebook_id: str
    notebook_url: str
    uploaded_sources: list[dict[str, str]] = Field(default_factory=list)
    recommended_prompt: str


class ScheduleSlot(BaseModel):
    """Haftalık ders programındaki tek bir ders oturumu."""

    day_of_week: int = Field(ge=0, le=6, description="0=Pazartesi .. 6=Pazar")
    course_name: str
    start_time: str = "09:00"
    end_time: str = "11:00"
    notebook_hint: str | None = None


class ScheduleDecision(BaseModel):
    """Günlük otomatik çalışma tetikleme kararı."""

    target_date: str
    should_run: bool
    courses_today: list[str] = Field(default_factory=list)
    recommended_run_time: str = "17:30"
    reason: str


class TelegramDeliveryResult(BaseModel):
    """Telegram bildirim gönderim sonucu."""

    ok: bool
    chat_id: str
    messages_sent: int = 0
    attachments_sent: int = 0
    detail: str = ""


class DriveSyncResult(BaseModel):
    """Google Drive senkronizasyon ve eski dosya arşivleme sonucu."""

    course_folder: str
    uploaded_files: list[str] = Field(default_factory=list)
    archived_files: list[str] = Field(default_factory=list)


class TranscriptSegment(BaseModel):
    """Ders ses/altyazı kaydındaki tek bir zaman damgalı konuşma parçası."""

    start_sec: float
    end_sec: float
    text: str


class ExamCue(BaseModel):
    """Ders ses kaydında yakalanan 'vizede/sınavda çıkar' ipucu."""

    page_index: int
    timestamp_sec: float
    matched_phrase: str
    excerpt: str


class AlignedPageAudio(BaseModel):
    """Tek bir defter sayfasına zaman damgasıyla eşlenmiş ses segmentleri."""

    page_index: int
    page_id: str
    segments: list[TranscriptSegment] = Field(default_factory=list)
    exam_cues: list[ExamCue] = Field(default_factory=list)


class AudioAlignmentResult(BaseModel):
    """Ders sesi ile el yazısı vuruş zaman damgalarının eşleşme sonucu."""

    notebook_id: str
    aligned_pages: list[AlignedPageAudio] = Field(default_factory=list)
    all_exam_cues: list[ExamCue] = Field(default_factory=list)
    unmatched_segments: list[TranscriptSegment] = Field(default_factory=list)


class SyllabusTopic(BaseModel):
    """Ders izlencesindeki haftalık konu tanımı."""

    week: int
    title: str
    keywords: list[str] = Field(default_factory=list)


class SyllabusGap(BaseModel):
    """İzlencede öğrencinin not tutmadığı veya telafi gereken hafta."""

    week: int
    topic: str
    has_lms_material: bool
    has_student_notes: bool
    matched_resources: list[str] = Field(default_factory=list)
    recommendation: str


class SyllabusGapReport(BaseModel):
    """Dönem içi izlence ve kaçırılan ders telafi raporu."""

    course_name: str
    covered_weeks: list[int] = Field(default_factory=list)
    missing_weeks: list[int] = Field(default_factory=list)
    gaps: list[SyllabusGap] = Field(default_factory=list)


class ExamQuestion(BaseModel):
    """Kişiselleştirilmiş deneme sınavı sorusu."""

    question_id: str
    topic: str
    source_tag: Literal["confused_red", "exam_yellow", "past_exam", "formula_blue"]
    points: int
    prompt: str
    expected_answer: str
    verification_lhs: str | None = None
    verification_rhs: str | None = None
    rubric_steps: list[str] = Field(default_factory=list)


class MockExam(BaseModel):
    """Vize/Final karma deneme sınavı."""

    course_name: str
    exam_type: Literal["midterm", "final", "quiz"] = "midterm"
    total_points: int
    duration_minutes: int
    questions: list[ExamQuestion] = Field(default_factory=list)


class StudentAnswer(BaseModel):
    """Öğrencinin deneme sınavı sorusuna verdiği yanıt (metin, matematik veya kağıt görseli)."""

    question_id: str
    answer_text: str = ""
    math_expression: str | None = None
    image_b64: str | None = None


class GradedQuestion(BaseModel):
    """Tek bir sorunun rubrikli ve matematik doğrulamalı değerlendirmesi."""

    question_id: str
    earned_points: int
    max_points: int
    error_category: Literal["dogru", "kavram_hatasi", "islem_hatasi", "eksik_adim"]
    feedback: str
    math_verification: VerificationResult | None = None


class GradingReport(BaseModel):
    """Sınav değerlendirme raporu ve kişiselleştirilmiş tekrar önerileri."""

    course_name: str
    total_earned: int
    total_possible: int
    percentage: float
    items: list[GradedQuestion] = Field(default_factory=list)
    study_recommendations: list[str] = Field(default_factory=list)



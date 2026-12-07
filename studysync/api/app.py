"""Stateless FastAPI sunucusu — sıfır şifre, sıfır LMS çerezi ve sıfır API anahtarı saklama."""

from __future__ import annotations

import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, File, HTTPException, UploadFile
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from studysync import __version__
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.api.dashboard import DASHBOARD_HTML
from studysync.engine.audio_align import AudioStrokeAligner, parse_srt
from studysync.engine.exam_engine import ExamEngine
from studysync.engine.syllabus import SyllabusTracker
from studysync.engine.verifier import MathVerifier
from studysync.lms_adapters import list_bundled_universities
from studysync.models import (
    AudioAlignmentResult,
    GradingReport,
    LmsConfig,
    LmsSnapshot,
    MockExam,
    ParsedNotebook,
    StudentAnswer,
    StudyBundle,
    SyllabusGapReport,
    SyllabusTopic,
    TranscriptSegment,
    VerificationResult,
)
from studysync.outputs.anki import format_anki_tsv
from studysync.outputs.audio_briefing import build_podcast_script
from studysync.outputs.markdown import render_cheat_sheet, render_study_markdown
from studysync.parsers.noteshelf import NoteshelfParser


class MathVerifyRequest(BaseModel):
    lhs: str
    rhs: str
    variable: str = "x"


class IngestRequest(BaseModel):
    response_text: str
    course_name: str
    socratic: bool = True
    notebooklm_url: str | None = None


class IngestResponse(BaseModel):
    bundle: StudyBundle
    markdown: str
    cheat_sheet_markdown: str
    cheat_sheet_typst: str
    anki_tsv: str


class ExamGenerateRequest(BaseModel):
    bundle: StudyBundle
    notebook: ParsedNotebook | None = None
    exam_type: Literal["midterm", "final", "quiz"] = "midterm"


class ExamGradeRequest(BaseModel):
    exam: MockExam
    answers: list[StudentAnswer] = Field(default_factory=list)


class AudioAlignRequest(BaseModel):
    notebook: ParsedNotebook
    srt_text: str | None = None
    segments: list[TranscriptSegment] = Field(default_factory=list)
    lecture_start: datetime = Field(
        default_factory=lambda: datetime.now(timezone.utc)
    )


class SyllabusGapsRequest(BaseModel):
    course_name: str
    topics: list[SyllabusTopic]
    notebook: ParsedNotebook
    lms: LmsSnapshot | None = None


class PodcastScriptRequest(BaseModel):
    bundle: StudyBundle


class PodcastScriptResponse(BaseModel):
    course_name: str
    script: str
    estimated_minutes: float


def create_app() -> FastAPI:
    application = FastAPI(
        title="StudySync Stateless Core API",
        version=__version__,
        description=(
            "Zero-Trust akademik asistan çekirdeği: şifre, çerez veya API anahtarı saklamaz."
        ),
    )

    @application.get("/", response_class=HTMLResponse)
    async def dashboard() -> HTMLResponse:
        return HTMLResponse(content=DASHBOARD_HTML)

    @application.get("/health")
    async def health() -> dict[str, object]:
        return {"status": "ok", "version": __version__, "zero_trust": True}

    @application.get("/v1/universities", response_model=list[LmsConfig])
    async def get_universities() -> list[LmsConfig]:
        return list_bundled_universities()

    @application.post("/v1/verify-math", response_model=VerificationResult)
    async def verify_math(req: MathVerifyRequest) -> VerificationResult:
        return MathVerifier.verify_equivalence(
            req.lhs, req.rhs, variable=req.variable
        )

    @application.post("/v1/parse/noteshelf", response_model=ParsedNotebook)
    async def parse_noteshelf_upload(file: UploadFile = File(...)) -> ParsedNotebook:
        raw_bytes = await file.read()
        if not raw_bytes:
            raise HTTPException(status_code=400, detail="Boş dosya yüklendi.")
        filename = Path(file.filename or "upload.nsa").name
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp_path = Path(tmpdir) / filename
            tmp_path.write_bytes(raw_bytes)
            try:
                return NoteshelfParser().parse(tmp_path)
            except Exception as exc:
                raise HTTPException(
                    status_code=400, detail=f"Noteshelf dosyası ayrıştırılamadı: {exc}"
                ) from exc

    @application.post("/v1/ingest", response_model=IngestResponse)
    async def ingest_ai_response(req: IngestRequest) -> IngestResponse:
        bundle = StudentGeminiPackProvider.ingest_response(
            response_text=req.response_text,
            course_name=req.course_name,
        )
        if req.notebooklm_url:
            bundle.notebooklm_url = req.notebooklm_url
        return IngestResponse(
            bundle=bundle,
            markdown=render_study_markdown(bundle, socratic=req.socratic),
            cheat_sheet_markdown=render_cheat_sheet(bundle, format="markdown"),
            cheat_sheet_typst=render_cheat_sheet(bundle, format="typst"),
            anki_tsv=format_anki_tsv(bundle.active_recall_cards),
        )

    @application.post("/v1/exam/generate", response_model=MockExam)
    async def generate_exam(req: ExamGenerateRequest) -> MockExam:
        return ExamEngine.generate_mock_exam(
            bundle=req.bundle,
            notebook=req.notebook,
            exam_type=req.exam_type,
        )

    @application.post("/v1/exam/grade", response_model=GradingReport)
    async def grade_exam(req: ExamGradeRequest) -> GradingReport:
        return ExamEngine.grade_submission(exam=req.exam, answers=req.answers)

    @application.post("/v1/audio/align", response_model=AudioAlignmentResult)
    async def align_audio(req: AudioAlignRequest) -> AudioAlignmentResult:
        segments = (
            parse_srt(req.srt_text)
            if req.srt_text is not None
            else list(req.segments)
        )
        return AudioStrokeAligner.align(
            notebook=req.notebook,
            segments=segments,
            lecture_start=req.lecture_start,
        )

    @application.post("/v1/syllabus/gaps", response_model=SyllabusGapReport)
    async def syllabus_gaps(req: SyllabusGapsRequest) -> SyllabusGapReport:
        return SyllabusTracker.analyze_gaps(
            course_name=req.course_name,
            topics=req.topics,
            notebook=req.notebook,
            lms=req.lms,
        )

    @application.post("/v1/podcast/script", response_model=PodcastScriptResponse)
    async def podcast_script(req: PodcastScriptRequest) -> PodcastScriptResponse:
        script = build_podcast_script(req.bundle)
        est = max(0.5, round(len(script.split()) / 130.0, 1))
        return PodcastScriptResponse(
            course_name=req.bundle.course_name,
            script=script,
            estimated_minutes=est,
        )

    return application


app = create_app()

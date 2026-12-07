"""Stateless FastAPI sunucusu — sıfır şifre, sıfır LMS çerezi ve sıfır API anahtarı saklama."""

from __future__ import annotations

import tempfile
from pathlib import Path

from fastapi import FastAPI, File, HTTPException, UploadFile
from pydantic import BaseModel

from studysync import __version__
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.engine.verifier import MathVerifier
from studysync.lms_adapters import list_bundled_universities
from studysync.models import LmsConfig, ParsedNotebook, StudyBundle, VerificationResult
from studysync.outputs.anki import format_anki_tsv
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


def create_app() -> FastAPI:
    application = FastAPI(
        title="StudySync Stateless Core API",
        version=__version__,
        description=(
            "Zero-Trust akademik asistan çekirdeği: şifre, çerez veya API anahtarı saklamaz."
        ),
    )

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

    return application


app = create_app()

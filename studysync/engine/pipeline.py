"""Uçtan uca StudySync iş akışı orkestratörü (Parse -> Diff -> AI/NotebookLM -> Çıktılar -> Commit)."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field

from studysync.ai.base import BaseAIProvider, ModelRouter
from studysync.ai.gemini import GeminiProvider
from studysync.ai.notebooklm import GeminiNotebookClient
from studysync.ai.ollama import OllamaProvider
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.config import StudySyncConfig
from studysync.engine.diff import DiffEngine
from studysync.models import (
    DiffResult,
    LmsSnapshot,
    NotebookSyncResult,
    ParsedNotebook,
    StudyBundle,
)
from studysync.outputs.anki import export_anki_tsv
from studysync.outputs.calendar_ics import export_deadlines_ics
from studysync.outputs.markdown import render_cheat_sheet, render_study_markdown
from studysync.parsers import parse_note_file


class PipelineResult(BaseModel):
    """Uçtan uca çalıştırma çıktılarının özeti."""

    notebook: ParsedNotebook
    diff: DiffResult
    bundle: StudyBundle | None = None
    notebook_sync: NotebookSyncResult | None = None
    generated_files: dict[str, str] = Field(default_factory=dict)


class StudySyncPipeline:
    """Parse, Diff, AI/NotebookLM ve çıktı üretim aşamalarını tek arayüzde birleştirir."""

    def __init__(self, config: StudySyncConfig | None = None) -> None:
        self.config = config or StudySyncConfig()

    @staticmethod
    def write_bundle_outputs(
        bundle: StudyBundle,
        output_dir: Path | str,
        socratic: bool = True,
    ) -> dict[str, str]:
        """StudyBundle nesnesinden Markdown, Cheat Sheet (MD+Typst), Anki TSV ve ICS üretir."""
        out = Path(output_dir)
        out.mkdir(parents=True, exist_ok=True)
        generated: dict[str, str] = {}

        study_md_path = out / "study_bundle.md"
        study_md_path.write_text(
            render_study_markdown(bundle, obsidian_frontmatter=True, socratic=socratic),
            encoding="utf-8",
        )
        generated["study_markdown"] = str(study_md_path)

        cs_md_path = out / "cheat_sheet.md"
        cs_md_path.write_text(
            render_cheat_sheet(bundle, format="markdown"), encoding="utf-8"
        )
        generated["cheat_sheet_markdown"] = str(cs_md_path)

        cs_typ_path = out / "cheat_sheet.typ"
        cs_typ_path.write_text(
            render_cheat_sheet(bundle, format="typst"), encoding="utf-8"
        )
        generated["cheat_sheet_typst"] = str(cs_typ_path)

        anki_path = out / "anki_cards.tsv"
        export_anki_tsv(bundle.active_recall_cards, anki_path)
        generated["anki_tsv"] = str(anki_path)

        if bundle.deadlines:
            ics_path = out / "deadlines.ics"
            export_deadlines_ics(bundle.deadlines, ics_path)
            generated["calendar_ics"] = str(ics_path)

        json_path = out / "study_bundle.json"
        json_path.write_text(bundle.model_dump_json(indent=2), encoding="utf-8")
        generated["bundle_json"] = str(json_path)
        return generated

    def run(
        self,
        file_path: Path | str,
        output_dir: Path | str,
        course_name: str | None = None,
        mode: Literal["gemini_api", "notebooklm", "student_pack", "ollama"] = "student_pack",
        lms_snapshot: LmsSnapshot | None = None,
        socratic_mode: bool = True,
        ai_provider: BaseAIProvider | None = None,
        notebook_client: GeminiNotebookClient | None = None,
        commit_on_success: bool | None = None,
    ) -> PipelineResult:
        notebook = parse_note_file(
            file_path,
            color_rules=self.config.color_rules,
            course_name=course_name,
        )
        diff_engine = DiffEngine(self.config.state_db_path)
        diff = diff_engine.preview_diff(notebook)

        out = Path(output_dir)
        out.mkdir(parents=True, exist_ok=True)
        generated: dict[str, str] = {}
        bundle: StudyBundle | None = None
        nb_sync: NotebookSyncResult | None = None

        if mode == "student_pack":
            pack_paths = StudentGeminiPackProvider.export_pack(
                output_dir=out,
                notebook=notebook,
                diff=diff,
                lms=lms_snapshot,
                socratic_mode=socratic_mode,
            )
            generated.update({k: str(v) for k, v in pack_paths.items()})
            should_commit = bool(commit_on_success) if commit_on_success is not None else False
        elif mode == "notebooklm":
            client = notebook_client
            if client is None:
                if not self.config.gemini_notebook_token:
                    raise ValueError(
                        "GEMINI_NOTEBOOK_TOKEN ayarlı değil. OAuth 2.0 Bearer token sağlayın."
                    )
                client = GeminiNotebookClient(
                    access_token=self.config.gemini_notebook_token,
                    project_id=self.config.google_cloud_project,
                )
            nb_sync = client.push_course_bundle(
                notebook=notebook, diff=diff, lms=lms_snapshot, wait_active=True
            )
            prompt_path = out / "notebooklm_prompt.txt"
            prompt_path.write_text(nb_sync.recommended_prompt, encoding="utf-8")
            sync_meta_path = out / "notebooklm_sync.json"
            sync_meta_path.write_text(
                json.dumps(nb_sync.model_dump(), ensure_ascii=False, indent=2),
                encoding="utf-8",
            )
            generated["notebooklm_prompt"] = str(prompt_path)
            generated["notebooklm_sync"] = str(sync_meta_path)
            should_commit = True if commit_on_success is None else commit_on_success
        else:
            provider = ai_provider
            if provider is None:
                if mode == "gemini_api":
                    provider = GeminiProvider(
                        api_key=self.config.gemini_api_key,
                        router=ModelRouter(
                            fast_model=self.config.fast_model,
                            strong_model=self.config.strong_model,
                        ),
                    )
                else:
                    provider = OllamaProvider(
                        base_url=self.config.ollama_base_url,
                        model=self.config.ollama_model,
                    )
            bundle = provider.synthesize_study_bundle(
                diff=diff,
                notebook=notebook,
                lms=lms_snapshot,
                socratic_mode=socratic_mode,
            )
            generated.update(
                self.write_bundle_outputs(bundle, out, socratic=socratic_mode)
            )
            should_commit = True if commit_on_success is None else commit_on_success

        if should_commit:
            diff_engine.commit(notebook)

        return PipelineResult(
            notebook=notebook,
            diff=diff,
            bundle=bundle,
            notebook_sync=nb_sync,
            generated_files=generated,
        )

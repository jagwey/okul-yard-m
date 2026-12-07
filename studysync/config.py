"""StudySync yapılandırması, HSV anlamsal renk kuralları ve model yönlendirme ayarları."""

from __future__ import annotations

import os
from pathlib import Path

from pydantic import BaseModel, Field

from studysync.models import SemanticRole


class ColorHueRule(BaseModel):
    """HSV renk uzayında bir anlamsal rolü tanımlayan eşik kuralı."""

    role: SemanticRole
    hue_ranges: list[tuple[float, float]]
    min_saturation: float = 0.25
    min_value: float = 0.20


DEFAULT_COLOR_RULES: list[ColorHueRule] = [
    ColorHueRule(
        role=SemanticRole.HOMEWORK_TASK,
        hue_ranges=[(80.0, 165.0)],
        min_saturation=0.22,
        min_value=0.18,
    ),
    ColorHueRule(
        role=SemanticRole.CONFUSED_EXPLAIN,
        hue_ranges=[(0.0, 28.0), (340.0, 360.0)],
        min_saturation=0.30,
        min_value=0.20,
    ),
    ColorHueRule(
        role=SemanticRole.EXAM_IMPORTANT,
        hue_ranges=[(35.0, 75.0)],
        min_saturation=0.25,
        min_value=0.45,
    ),
    ColorHueRule(
        role=SemanticRole.FORMULA_THEOREM,
        hue_ranges=[(195.0, 255.0)],
        min_saturation=0.25,
        min_value=0.20,
    ),
]


class StudySyncConfig(BaseModel):
    """Uygulama geneli ayarlar (BYOK anahtarlar, OAuth token, yerel modeller, diff DB)."""

    gemini_api_key: str | None = Field(
        default_factory=lambda: os.environ.get("GEMINI_API_KEY") or None
    )
    gemini_notebook_token: str | None = Field(
        default_factory=lambda: os.environ.get("GEMINI_NOTEBOOK_TOKEN") or None
    )
    google_cloud_project: str | None = Field(
        default_factory=lambda: os.environ.get("GOOGLE_CLOUD_PROJECT") or None
    )
    ollama_base_url: str = Field(
        default_factory=lambda: os.environ.get("OLLAMA_BASE_URL", "http://localhost:11434")
    )
    ollama_model: str = Field(
        default_factory=lambda: os.environ.get("OLLAMA_MODEL", "qwen2.5vl:7b")
    )
    state_db_path: Path = Field(
        default_factory=lambda: Path(
            os.environ.get("STUDYSYNC_STATE_DB", ".studysync/state.db")
        )
    )
    fast_model: str = "gemini-2.5-flash"
    strong_model: str = "gemini-2.5-pro"
    color_rules: list[ColorHueRule] = Field(
        default_factory=lambda: list(DEFAULT_COLOR_RULES)
    )

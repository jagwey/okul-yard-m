"""$0 maliyetli tamamen yerel Ollama AI sağlayıcısı (ör. qwen2.5vl:7b)."""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from typing import Any, Callable

from studysync.ai.base import (
    BaseAIProvider,
    build_synthesis_prompt,
    parse_bundle_from_text,
)
from studysync.models import (
    DiffResult,
    LmsSnapshot,
    ParsedNotebook,
    StudyBundle,
    TokenUsageStats,
)

OllamaTransportFn = Callable[[str, dict[str, Any]], dict[str, Any]]


def _default_ollama_transport(url: str, payload: dict[str, Any]) -> dict[str, Any]:
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=120.0) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.URLError as err:
        raise RuntimeError(
            f"Ollama sunucusuna bağlanılamadı ({url}): {err}. `ollama serve` çalıştırın."
        ) from err


class OllamaProvider(BaseAIProvider):
    """Yerel Ollama HTTP API (`/api/generate`) üzerinden $0 maliyetle çalışan sağlayıcı."""

    def __init__(
        self,
        base_url: str = "http://localhost:11434",
        model: str = "qwen2.5vl:7b",
        transport: OllamaTransportFn | None = None,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.model = model
        self._transport = transport or _default_ollama_transport

    def synthesize_study_bundle(
        self,
        diff: DiffResult,
        notebook: ParsedNotebook,
        lms: LmsSnapshot | None = None,
        socratic_mode: bool = True,
    ) -> StudyBundle:
        prompt = build_synthesis_prompt(
            diff=diff, notebook=notebook, lms=lms, socratic_mode=socratic_mode
        )
        images = [
            sel.page.image_bytes_b64
            for sel in diff.selected_pages
            if sel.page.image_bytes_b64
        ]
        payload: dict[str, Any] = {
            "model": self.model,
            "prompt": prompt,
            "stream": False,
            "format": "json",
        }
        if images:
            payload["images"] = images

        data = self._transport(f"{self.base_url}/api/generate", payload)
        raw_response = str(data.get("response") or "")
        course_name = notebook.course_name or notebook.title
        bundle = parse_bundle_from_text(
            raw_response, course_name=course_name, verify_math=True
        )
        if lms and lms.deadlines:
            bundle.deadlines = list(lms.deadlines)
        bundle.token_usage = TokenUsageStats(
            provider="ollama",
            model_fast=self.model,
            model_strong=self.model,
            input_tokens=int(data.get("prompt_eval_count") or 0),
            output_tokens=int(data.get("eval_count") or 0),
            estimated_cost_usd=0.0,
            diff_savings_percent=diff.savings_percent,
        )
        return bundle

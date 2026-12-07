"""Google Gemini API sağlayıcısı (Ücretsiz AI Studio Free Tier / BYOK + ModelRouter)."""

from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from typing import Any, Callable

from studysync.ai.base import (
    BaseAIProvider,
    ModelRouter,
    build_synthesis_prompt,
    parse_bundle_json,
)
from studysync.models import (
    DiffResult,
    LmsSnapshot,
    ParsedNotebook,
    SemanticRole,
    StudyBundle,
    TokenUsageStats,
)

GeminiTransportFn = Callable[[str, dict[str, Any], dict[str, str]], dict[str, Any]]

# Tahmini maliyet katsayıları (1M token başına USD - bilgi amaçlı raporlama)
_EST_COST_PER_M: dict[str, tuple[float, float]] = {
    "gemini-2.5-flash": (0.15, 0.60),
    "gemini-2.5-flash-lite": (0.075, 0.30),
    "gemini-2.5-pro": (1.25, 5.00),
}


def _default_gemini_rest_transport(
    url: str,
    payload: dict[str, Any],
    headers: dict[str, str],
) -> dict[str, Any]:
    body_bytes = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=body_bytes, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=60.0) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        err_body = err.read().decode("utf-8", errors="replace") if err.fp else ""
        raise RuntimeError(
            f"Gemini API hatası (HTTP {err.code}): {err_body}"
        ) from err


class GeminiProvider(BaseAIProvider):
    """Google AI Studio Free Tier / BYOK için Gemini multimodal ve akıllı yönlendirme sağlayıcısı."""

    def __init__(
        self,
        api_key: str | None = None,
        router: ModelRouter | None = None,
        transport: GeminiTransportFn | None = None,
    ) -> None:
        self.api_key = api_key or os.environ.get("GEMINI_API_KEY") or ""
        self.router = router or ModelRouter()
        self._transport = transport

    def _select_task_kind(self, diff: DiffResult) -> str:
        heavy_roles = {
            SemanticRole.HOMEWORK_TASK,
            SemanticRole.CONFUSED_EXPLAIN,
            SemanticRole.FORMULA_THEOREM,
        }
        for sel in diff.selected_pages:
            if any(ann.role in heavy_roles for ann in sel.page.annotations):
                return "homework"
            if sel.page.image_bytes_b64:
                return "proof"
        return "synthesize" if len(diff.selected_pages) >= 3 else "classify"

    @staticmethod
    def _estimate_cost(model: str, input_tokens: int, output_tokens: int) -> float:
        in_rate, out_rate = _EST_COST_PER_M.get(model, (0.30, 1.20))
        cost = (input_tokens / 1_000_000.0) * in_rate + (
            output_tokens / 1_000_000.0
        ) * out_rate
        return round(cost, 6)

    def _call_gemini(
        self,
        model: str,
        prompt: str,
        diff: DiffResult,
    ) -> tuple[str, int, int]:
        if not self.api_key and self._transport is None:
            raise ValueError(
                "GEMINI_API_KEY ayarlı değil. Google AI Studio'dan ücretsiz anahtar alın "
                "veya API anahtarsız kullanım için `studysync pack` komutunu kullanın."
            )

        # Eğer google-genai kuruluysa ve özel mock transport verilmemişse resmi SDK'yı kullan
        if self._transport is None:
            try:
                from google import genai  # type: ignore[import-not-found]
                from google.genai import types  # type: ignore[import-not-found]

                client = genai.Client(api_key=self.api_key)
                response = client.models.generate_content(
                    model=model,
                    contents=prompt,
                    config=types.GenerateContentConfig(
                        response_mime_type="application/json"
                    ),
                )
                usage = getattr(response, "usage_metadata", None)
                in_tok = int(getattr(usage, "prompt_token_count", 0) or 0)
                out_tok = int(getattr(usage, "candidates_token_count", 0) or 0)
                return str(response.text or ""), in_tok, out_tok
            except ImportError:
                pass

        # Stdlib REST fallback (veya enjekte edilen test transport'u)
        parts: list[dict[str, Any]] = [{"text": prompt}]
        for sel in diff.selected_pages:
            if sel.page.image_bytes_b64:
                parts.append(
                    {
                        "inlineData": {
                            "mimeType": "image/jpeg",
                            "data": sel.page.image_bytes_b64,
                        }
                    }
                )

        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/{model}"
            f":generateContent?key={self.api_key}"
        )
        payload = {
            "contents": [{"parts": parts}],
            "generationConfig": {"responseMimeType": "application/json"},
        }
        headers = {"Content-Type": "application/json"}
        transport = self._transport or _default_gemini_rest_transport
        data = transport(url, payload, headers)

        candidates = data.get("candidates") or []
        text = ""
        if candidates:
            content_parts = (candidates[0].get("content") or {}).get("parts") or []
            text = "\n".join(str(p.get("text") or "") for p in content_parts).strip()

        usage_meta = data.get("usageMetadata") or {}
        in_tok = int(usage_meta.get("promptTokenCount") or 0)
        out_tok = int(usage_meta.get("candidatesTokenCount") or 0)
        return text, in_tok, out_tok

    def synthesize_study_bundle(
        self,
        diff: DiffResult,
        notebook: ParsedNotebook,
        lms: LmsSnapshot | None = None,
        socratic_mode: bool = True,
    ) -> StudyBundle:
        task_kind = self._select_task_kind(diff)
        chosen_model = self.router.select_model(task_kind)
        prompt = build_synthesis_prompt(
            diff=diff, notebook=notebook, lms=lms, socratic_mode=socratic_mode
        )
        raw_text, in_tok, out_tok = self._call_gemini(chosen_model, prompt, diff)
        course_name = notebook.course_name or notebook.title
        bundle = parse_bundle_json(raw_text, course_name=course_name, verify_math=True)
        if lms and lms.deadlines:
            bundle.deadlines = list(lms.deadlines)
        bundle.token_usage = TokenUsageStats(
            provider="gemini",
            model_fast=self.router.fast_model,
            model_strong=self.router.strong_model,
            input_tokens=in_tok,
            output_tokens=out_tok,
            estimated_cost_usd=self._estimate_cost(chosen_model, in_tok, out_tok),
            diff_savings_percent=diff.savings_percent,
        )
        return bundle

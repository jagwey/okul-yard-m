"""AI sağlayıcıları (Gemini, Student Pack, Ollama), Gemini Notebook API ve MathVerifier testleri."""

from __future__ import annotations

import json
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from studysync.ai.gemini import GeminiProvider
from studysync.ai.notebooklm import GeminiNotebookClient, NotebookApiError
from studysync.ai.ollama import OllamaProvider
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.engine.verifier import MathVerifier
from studysync.models import (
    BoundingBox,
    DiffPageSelection,
    DiffResult,
    ParsedNotebook,
    ParsedPage,
    SemanticAnnotation,
    SemanticRole,
)


def _sample_notebook_and_diff() -> tuple[ParsedNotebook, DiffResult]:
    page = ParsedPage(
        page_id="p1",
        page_index=1,
        session_date="2026-12-07",
        text_content="İki kare farkı ve türev örnekleri",
        annotations=[
            SemanticAnnotation(
                role=SemanticRole.HOMEWORK_TASK,
                color_argb=0xFF00CC44,
                hue_deg=140.0,
                saturation=1.0,
                value=0.8,
                bbox=BoundingBox(min_x=10, min_y=10, max_x=100, max_y=40),
                text_hint="(x-1)(x+1) açılımı",
            )
        ],
    )
    nb = ParsedNotebook(
        notebook_id="nb-ai-1",
        title="Matematik I",
        course_name="Matematik I",
        source_path="/tmp/mat.nsa",
        source_format="noteshelf",
        pages=[page],
    )
    diff = DiffResult(
        notebook_id="nb-ai-1",
        total_pages=5,
        changed_pages=[page],
        context_pages=[],
        selected_pages=[DiffPageSelection(page=page, reason="changed")],
        unchanged_count=4,
        savings_percent=80.0,
    )
    return nb, diff


_SAMPLE_AI_JSON = {
    "feynman_summary": [
        "İki kare farkı ifadeleri sadeleştirmeyi hızlandırır.",
        "Türev anlık değişim hızıdır.",
        "Önceki dersteki limit tanımı bugün doğrudan kullanıldı.",
    ],
    "key_examples_and_proofs": ["$d/dx(x^2) = 2x$"],
    "board_error_flags": [
        {
            "page_index": 1,
            "student_wrote": "(x-1)(x+1) = x^2 + 1",
            "likely_intended": "(x-1)(x+1) = x^2 - 1",
            "explanation": "Tahtadan kopyalarken eksi işareti artı yazılmış.",
        }
    ],
    "socratic_homeworks": [
        {
            "source_page": 1,
            "problem_summary": "(x-1)(x+1) çarpımını sadeleştiriniz.",
            "hint_1_method": "İki kare farkı özdeşliğini kullanın.",
            "hint_2_first_step": "Terim terim dağıtarak orta terimlerin sadeleştiğini görün.",
            "full_solution_latex": "$$(x-1)(x+1) = x^2 - 1$$",
            "verification_check": {
                "lhs": "(x-1)*(x+1)",
                "rhs": "x**2 - 1",
                "variable": "x",
            },
        }
    ],
    "confused_explanations": ["Limitin sıfıra yaklaşması sezgisel olarak anlatıldı."],
    "formulas_and_theorems": ["$a^2 - b^2 = (a-b)(a+b)$"],
    "matched_past_questions": ["2024 Vize S1: (x^2-1)/(x-1) limitini bulunuz."],
    "active_recall_cards": [
        {
            "front": "İki kare farkı formülü nedir?",
            "back": "a^2 - b^2 = (a-b)(a+b)",
            "tags": ["cebir"],
            "exam_trap_warning": "Toplam için (a^2 + b^2) reel çarpanlara ayrılmaz!",
        }
    ],
    "exam_traps": ["(x-1)(x+1) açılımında -1 yerine +1 yazma tuzağı."],
    "lms_briefing": ["Cuma gününe kadar Ödev 1 teslim edilecek."],
}


class TestAiNotebookAndVerifier(unittest.TestCase):
    def test_math_verifier_valid_invalid_and_unsafe(self) -> None:
        ok_poly = MathVerifier.verify_equivalence("(x-1)*(x+1)", "x**2 - 1")
        self.assertTrue(ok_poly.verified)
        self.assertIn(ok_poly.method, ("sympy", "ast_numeric"))

        ok_const = MathVerifier.verify_equivalence("2+3*4", "14")
        self.assertTrue(ok_const.verified)

        bad_poly = MathVerifier.verify_equivalence("x**2 + 1", "(x+1)**2")
        self.assertFalse(bad_poly.verified)

        unsafe = MathVerifier.verify_equivalence("__import__('os').system('echo pwn')", "0")
        self.assertFalse(unsafe.verified)
        self.assertEqual(unsafe.method, "unverified")

    def test_gemini_notebook_client_lifecycle_and_errors(self) -> None:
        calls: list[tuple[str, str, dict[str, str]]] = []
        poll_count = {"n": 0}

        def fake_transport(method: str, url: str, headers: dict[str, str], body: bytes | None):
            calls.append((method, url, headers))
            if method == "GET" and url.endswith("/notebooks?pageSize=50"):
                return 200, {"notebooks": []}
            if method == "POST" and url.endswith("/v1/notebooks"):
                return 200, {
                    "name": "notebooks/nb-uuid-123",
                    "displayName": "Matematik I",
                }
            if method == "POST" and url.endswith("/notebooks/nb-uuid-123/sources"):
                return 200, {
                    "name": "notebooks/nb-uuid-123/sources/src-999",
                    "state": "PROCESSING",
                }
            if method == "POST" and "sources:upload" in url:
                return 200, {
                    "source": {
                        "name": "notebooks/nb-uuid-123/sources/src-file-1",
                        "state": "PROCESSING",
                    }
                }
            if method == "GET" and url.endswith("/sources/src-999"):
                poll_count["n"] += 1
                state = "PROCESSING" if poll_count["n"] == 1 else "ACTIVE"
                return 200, {"name": "notebooks/nb-uuid-123/sources/src-999", "state": state}
            return 404, {"error": {"message": "Unknown"}}

        client = GeminiNotebookClient(
            access_token="ya29.test-token",
            project_id="my-gcp-project",
            transport=fake_transport,
            sleep_fn=lambda _: None,
        )
        nb, diff = _sample_notebook_and_diff()
        sync_res = client.push_course_bundle(nb, diff, wait_active=True)

        self.assertEqual(sync_res.notebook_id, "nb-uuid-123")
        self.assertEqual(
            sync_res.notebook_url, "https://notebook.google/notebook/nb-uuid-123"
        )
        self.assertEqual(sync_res.uploaded_sources[0]["state"], "ACTIVE")
        self.assertTrue(
            all(h.get("x-goog-user-project") == "my-gcp-project" for _, _, h in calls)
        )

        # UploadSource {"source": ...} sarılı yanıtı doğru çözmeli
        with tempfile.TemporaryDirectory() as tmpdir:
            md_file = Path(tmpdir) / "ozet.md"
            md_file.write_text("# Not", encoding="utf-8")
            uploaded = client.upload_file_source("notebooks/nb-uuid-123", md_file)
            self.assertEqual(uploaded["name"], "notebooks/nb-uuid-123/sources/src-file-1")

        # 403 WORKSPACE_ACCOUNT_NOT_SUPPORTED ve 404 Account not found Türkçe mesajları
        ws_client = GeminiNotebookClient(
            access_token="tok",
            transport=lambda m, u, h, b: (
                403,
                {"error": {"message": "WORKSPACE_ACCOUNT_NOT_SUPPORTED"}},
            ),
        )
        with self.assertRaises(NotebookApiError) as ws_err:
            ws_client.list_notebooks()
        self.assertIn("kişisel", str(ws_err.exception).lower())

        nf_client = GeminiNotebookClient(
            access_token="tok",
            transport=lambda m, u, h, b: (
                404,
                {"error": {"message": "Account not found for user."}},
            ),
        )
        with self.assertRaises(NotebookApiError) as nf_err:
            nf_client.list_notebooks()
        self.assertIn("notebook.google", str(nf_err.exception))

        # NotebookLM Markdown export ingest testi
        md_export = """
        # Feynman Özeti
        - İki kare farkı temel özdeşliktir.
        # Formüller
        - a^2 - b^2 = (a-b)(a+b)
        # Active Recall Kartları
        - Türev nedir? :: Anlık değişim hızıdır.
        """
        ingested = client.ingest_notebook_export(
            md_export,
            course_name="Matematik I",
            notebook_url=sync_res.notebook_url,
        )
        self.assertEqual(ingested.notebooklm_url, sync_res.notebook_url)
        self.assertEqual(len(ingested.active_recall_cards), 1)
        self.assertEqual(ingested.active_recall_cards[0].front, "Türev nedir?")

    def test_gemini_provider_with_mock_rest_and_math_verifier(self) -> None:
        nb, diff = _sample_notebook_and_diff()

        def fake_gemini(url: str, payload: dict, headers: dict):
            self.assertIn("gemini-2.5-pro", url)
            return {
                "candidates": [
                    {
                        "content": {
                            "parts": [{"text": json.dumps(_SAMPLE_AI_JSON, ensure_ascii=False)}]
                        }
                    }
                ],
                "usageMetadata": {
                    "promptTokenCount": 420,
                    "candidatesTokenCount": 310,
                },
            }

        provider = GeminiProvider(api_key="test-key", transport=fake_gemini)
        bundle = provider.synthesize_study_bundle(diff, nb)
        self.assertEqual(bundle.course_name, "Matematik I")
        self.assertEqual(len(bundle.feynman_summary), 3)
        self.assertEqual(len(bundle.socratic_homeworks), 1)
        self.assertIsNotNone(bundle.socratic_homeworks[0].verification)
        self.assertTrue(bundle.socratic_homeworks[0].verification.verified)
        self.assertIsNotNone(bundle.token_usage)
        self.assertEqual(bundle.token_usage.input_tokens, 420)
        self.assertEqual(bundle.token_usage.diff_savings_percent, 80.0)

    def test_student_pack_round_trip_and_ollama_provider(self) -> None:
        nb, diff = _sample_notebook_and_diff()
        with tempfile.TemporaryDirectory() as tmpdir:
            files = StudentGeminiPackProvider.export_pack(tmpdir, nb, diff)
            self.assertTrue(files["source_bundle"].exists())
            self.assertTrue(files["gemini_prompt"].exists())
            self.assertIn("Matematik I", files["source_bundle"].read_text(encoding="utf-8"))

            fenced = f"```json\n{json.dumps(_SAMPLE_AI_JSON, ensure_ascii=False)}\n```"
            bundle = StudentGeminiPackProvider.ingest_response(
                fenced, course_name="Matematik I", diff_savings_percent=diff.savings_percent
            )
            self.assertEqual(bundle.token_usage.provider, "student_pack")
            self.assertTrue(bundle.socratic_homeworks[0].verification.verified)

        ollama = OllamaProvider(
            transport=lambda url, payload: {
                "response": json.dumps(_SAMPLE_AI_JSON, ensure_ascii=False),
                "prompt_eval_count": 100,
                "eval_count": 90,
            }
        )
        ollama_bundle = ollama.synthesize_study_bundle(diff, nb)
        self.assertEqual(ollama_bundle.token_usage.provider, "ollama")
        self.assertEqual(ollama_bundle.token_usage.estimated_cost_usd, 0.0)


if __name__ == "__main__":
    unittest.main()

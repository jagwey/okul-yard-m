"""Çıktı üreticileri (Markdown, Cheat Sheet, Anki, ICS) ve FastAPI ASGI testleri."""

from __future__ import annotations

import json
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

import anyio

from studysync.api.app import app
from studysync.models import (
    ActiveRecallCard,
    BoardErrorFlag,
    LmsDeadline,
    SocraticHomework,
    StudyBundle,
    VerificationResult,
)
from studysync.outputs import (
    export_anki_tsv,
    export_deadlines_ics,
    render_cheat_sheet,
    render_study_markdown,
)
from tests.fixtures import create_synthetic_nsa


async def _asgi_request(
    method: str,
    path: str,
    body: bytes = b"",
    headers: list[tuple[bytes, bytes]] | None = None,
) -> tuple[int, bytes]:
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method.upper(),
        "scheme": "http",
        "path": path,
        "raw_path": path.encode("ascii"),
        "query_string": b"",
        "headers": headers or [],
        "server": ("testserver", 80),
        "client": ("127.0.0.1", 12345),
    }

    sent_body = False
    status_code = 500
    chunks: list[bytes] = []

    async def receive():
        nonlocal sent_body
        if not sent_body:
            sent_body = True
            return {"type": "http.request", "body": body, "more_body": False}
        return {"type": "http.disconnect"}

    async def send(message):
        nonlocal status_code
        if message["type"] == "http.response.start":
            status_code = int(message["status"])
        elif message["type"] == "http.response.body":
            chunks.append(message.get("body", b""))

    await app(scope, receive, send)
    return status_code, b"".join(chunks)


class TestOutputsAndApi(unittest.TestCase):
    def test_markdown_cheat_sheet_anki_and_ics_outputs(self) -> None:
        bundle = StudyBundle(
            course_name="Lineer Cebir",
            feynman_summary=["Cümle 1", "Cümle 2", "Cümle 3"],
            key_examples_and_proofs=["$Ax = b$ çözümü"],
            board_error_flags=[
                BoardErrorFlag(
                    page_index=2,
                    student_wrote="det(A+lambda*I)",
                    likely_intended="det(A-lambda*I)",
                    explanation="İşaret hatası kontrolü.",
                )
            ],
            socratic_homeworks=[
                SocraticHomework(
                    source_page=2,
                    problem_summary="A matrisinin özdeğerlerini bulunuz.",
                    hint_1_method="Karakteristik polinom yazın.",
                    hint_2_first_step="det(A - lambda*I) = 0 kurun.",
                    full_solution_latex="$$\\lambda_1 = 2, \\lambda_2 = 3$$",
                    verification=VerificationResult(
                        expression="(x-2)*(x-3)",
                        expected="x**2 - 5*x + 6",
                        verified=True,
                        method="ast_numeric",
                        detail="Doğrulandı.",
                    ),
                )
            ],
            formulas_and_theorems=["$\\det(A - \\lambda I) = 0$"],
            active_recall_cards=[
                ActiveRecallCard(
                    front="Özdeğer denklemi\tnedir?",
                    back="Av = lambda v\n(v != 0)",
                    tags=["lineer-cebir", "vize"],
                    exam_trap_warning="v = 0 özvektör değildir!",
                )
            ],
            exam_traps=["Sıfır vektörü özvektör kabul etmeyin."],
            deadlines=[
                LmsDeadline(
                    title="Lineer Cebir Vize",
                    course="MAT202",
                    due_at=datetime(2026, 12, 20, 10, 0, tzinfo=timezone.utc),
                    kind="midterm",
                )
            ],
        )

        md = render_study_markdown(bundle, obsidian_frontmatter=True, socratic=True)
        self.assertIn("---\ncourse: \"Lineer Cebir\"", md)
        self.assertIn("<details>", md)
        self.assertIn("İpucu 1", md)
        self.assertIn("Matematik Doğrulandı", md)
        self.assertIn("Tahta Hatası Dedektörü", md)

        cs_md = render_cheat_sheet(bundle, format="markdown")
        self.assertIn("Formül Kağıdı", cs_md)
        cs_typ = render_cheat_sheet(bundle, format="typst")
        self.assertIn("#set page(", cs_typ)

        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            anki_path = export_anki_tsv(bundle.active_recall_cards, tmp / "cards.tsv")
            anki_text = anki_path.read_text(encoding="utf-8")
            self.assertTrue(anki_text.startswith("#separator:tab\n#html:true"))
            self.assertIn("<br>", anki_text)
            self.assertIn("lineer-cebir vize", anki_text)

            ics_path = export_deadlines_ics(bundle.deadlines, tmp / "deadlines.ics")
            ics_text = ics_path.read_text(encoding="utf-8")
            self.assertIn("BEGIN:VCALENDAR", ics_text)
            self.assertIn("BEGIN:VEVENT", ics_text)
            self.assertIn("BEGIN:VALARM", ics_text)
            self.assertIn("TRIGGER:-P3D", ics_text)
            self.assertIn("TRIGGER:-P1D", ics_text)

    def test_stateless_fastapi_endpoints_via_asgi(self) -> None:
        async def run_checks():
            st_h, body_h = await _asgi_request("GET", "/health")
            self.assertEqual(st_h, 200)
            self.assertTrue(json.loads(body_h)["zero_trust"])

            st_u, body_u = await _asgi_request("GET", "/v1/universities")
            self.assertEqual(st_u, 200)
            unis = json.loads(body_u)
            self.assertTrue(any(u["university_id"] == "iku_cats" for u in unis))

            verify_payload = json.dumps(
                {"lhs": "(x-1)*(x+1)", "rhs": "x**2 - 1", "variable": "x"}
            ).encode("utf-8")
            st_m, body_m = await _asgi_request(
                "POST",
                "/v1/verify-math",
                body=verify_payload,
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_m, 200)
            self.assertTrue(json.loads(body_m)["verified"])

            ingest_payload = json.dumps(
                {
                    "response_text": "# Feynman Özeti\n- Türev değişim hızıdır.\n# Active Recall\n- Türev? :: Eğim",
                    "course_name": "Analiz I",
                    "socratic": True,
                }
            ).encode("utf-8")
            st_i, body_i = await _asgi_request(
                "POST",
                "/v1/ingest",
                body=ingest_payload,
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_i, 200)
            ingest_data = json.loads(body_i)
            self.assertEqual(ingest_data["bundle"]["course_name"], "Analiz I")
            self.assertIn("#separator:tab", ingest_data["anki_tsv"])

            # Multipart .nsa upload kontrolü
            with tempfile.TemporaryDirectory() as tmpdir:
                nsa_path = create_synthetic_nsa(Path(tmpdir) / "test.nsa")
                nsa_bytes = nsa_path.read_bytes()
                boundary = b"----StudySyncBoundary7MA4YWxkTrZu0gW"
                multipart_body = (
                    b"--" + boundary + b"\r\n"
                    b'Content-Disposition: form-data; name="file"; filename="test.nsa"\r\n'
                    b"Content-Type: application/octet-stream\r\n\r\n"
                    + nsa_bytes
                    + b"\r\n--" + boundary + b"--\r\n"
                )
                st_p, body_p = await _asgi_request(
                    "POST",
                    "/v1/parse/noteshelf",
                    body=multipart_body,
                    headers=[
                        (
                            b"content-type",
                            b"multipart/form-data; boundary=" + boundary,
                        )
                    ],
                )
                self.assertEqual(st_p, 200)
                parsed_nb = json.loads(body_p)
                self.assertEqual(parsed_nb["source_format"], "noteshelf")
                self.assertEqual(len(parsed_nb["pages"]), 1)

            # Faz 3 Web Dashboard (GET /) ve sınav/ses/izlence/podcast uç noktaları
            st_dash, body_dash = await _asgi_request("GET", "/")
            self.assertEqual(st_dash, 200)
            self.assertIn("StudySync", body_dash.decode("utf-8"))

            bundle_dict = {
                "course_name": "Analiz I",
                "feynman_summary": ["Türev anlık değişim hızıdır."],
                "confused_explanations": ["Zincir kuralı türetimi"],
                "formulas_and_theorems": ["d/dx(x^2) = 2x"],
            }
            st_ex, body_ex = await _asgi_request(
                "POST",
                "/v1/exam/generate",
                body=json.dumps({"bundle": bundle_dict, "exam_type": "midterm"}).encode("utf-8"),
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_ex, 200)
            mock_exam = json.loads(body_ex)
            self.assertEqual(mock_exam["total_points"], 100)

            st_gr, body_gr = await _asgi_request(
                "POST",
                "/v1/exam/grade",
                body=json.dumps({"exam": mock_exam, "answers": []}).encode("utf-8"),
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_gr, 200)
            self.assertEqual(json.loads(body_gr)["total_earned"], 0)

            st_pod, body_pod = await _asgi_request(
                "POST",
                "/v1/podcast/script",
                body=json.dumps({"bundle": bundle_dict}).encode("utf-8"),
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_pod, 200)
            self.assertIn("Analiz I", json.loads(body_pod)["script"])

            st_syl, body_syl = await _asgi_request(
                "POST",
                "/v1/syllabus/gaps",
                body=json.dumps(
                    {
                        "course_name": "Analiz I",
                        "topics": [{"week": 1, "title": "Limit", "keywords": ["limit"]}],
                        "notebook": {
                            "notebook_id": "n1",
                            "title": "Analiz I",
                            "source_path": "/tmp/a.nsa",
                            "source_format": "noteshelf",
                            "pages": [],
                        },
                    }
                ).encode("utf-8"),
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_syl, 200)
            self.assertEqual(json.loads(body_syl)["missing_weeks"], [1])

            st_aud, body_aud = await _asgi_request(
                "POST",
                "/v1/audio/align",
                body=json.dumps(
                    {
                        "notebook": {
                            "notebook_id": "n1",
                            "title": "Analiz I",
                            "source_path": "/tmp/a.nsa",
                            "source_format": "noteshelf",
                            "pages": [
                                {
                                    "page_id": "p1",
                                    "page_index": 1,
                                    "last_updated": "2026-12-07T09:05:00Z",
                                }
                            ],
                        },
                        "srt_text": "1\n00:01:00,000 --> 00:01:10,000\nBu vizede kesin çıkar.\n",
                        "lecture_start": "2026-12-07T09:00:00Z",
                    }
                ).encode("utf-8"),
                headers=[(b"content-type", b"application/json")],
            )
            self.assertEqual(st_aud, 200)
            self.assertEqual(len(json.loads(body_aud)["all_exam_cues"]), 1)

        anyio.run(run_checks)


if __name__ == "__main__":
    unittest.main()

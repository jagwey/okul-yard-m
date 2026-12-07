import json
import os
import stat
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from click.testing import CliRunner

from studysync.cli import cli
from studysync.mcp_server import generate_mcp_client_config, handle_message
from studysync.models import (
    ActiveRecallCard,
    BoundingBox,
    ParsedNotebook,
    ParsedPage,
    SemanticAnnotation,
    SemanticRole,
    StudyBundle,
)
from studysync.storage.workspace_store import WorkspaceStore


class WorkspaceAndMcpTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.store = WorkspaceStore(self.root)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_workspace_store_persistence_and_0600_secrets(self) -> None:
        nb = ParsedNotebook(
            notebook_id="nb-diff",
            title="Diferansiyel Denklemler",
            source_path="/tmp/diff.nsa",
            source_format="noteshelf",
            course_name="MAT201",
            pages=[
                ParsedPage(
                    page_id="p1",
                    page_index=1,
                    text_content="İntegral çarpanı mu(x) = exp(integral P(x)dx)",
                    annotations=[
                        SemanticAnnotation(
                            role=SemanticRole.FORMULA_THEOREM,
                            color_argb=0xFF1166FF,
                            hue_deg=220.0,
                            saturation=0.9,
                            value=0.9,
                            bbox=BoundingBox(min_x=10, min_y=10, max_x=100, max_y=40),
                            text_hint="mu(x)",
                        )
                    ],
                )
            ],
        )
        saved_meta = self.store.save_note(nb)
        self.assertEqual(saved_meta["course_name"], "MAT201")
        self.assertEqual(len(self.store.search_notes("çarpanı")), 1)

        self.store.set_flashcard_mastery("b1_card_0", "known")
        self.store.save_exam_result("MAT201", earned_points=90, total_points=100)

        self.store.put_secret("gemini_api_key", "AIzaFakeSecret")
        mode = stat.S_IMODE(os.stat(self.store.secrets_path).st_mode)
        self.assertEqual(mode, 0o600)
        self.assertEqual(self.store.get_secret("gemini_api_key"), "AIzaFakeSecret")
        self.assertEqual(self.store.list_secret_keys(), ["gemini_api_key"])

        reopened = WorkspaceStore(self.root)
        self.assertIsNotNone(reopened.get_note("nb-diff"))
        self.assertEqual(reopened.get_flashcard_mastery("b1_card_0"), "known")
        self.assertEqual(reopened.list_exam_results()[0]["earned_points"], 90)
        stats = reopened.stats()
        self.assertEqual(stats["notes_count"], 1)
        self.assertEqual(stats["known_flashcards_count"], 1)

    def test_mcp_initialize_tools_list_and_tool_calls(self) -> None:
        init_res = handle_message({"jsonrpc": "2.0", "id": 1, "method": "initialize"}, self.store)
        self.assertEqual(init_res["result"]["serverInfo"]["name"], "studysync-mcp")

        notif = handle_message({"jsonrpc": "2.0", "method": "notifications/initialized"}, self.store)
        self.assertIsNone(notif)

        tools_res = handle_message({"jsonrpc": "2.0", "id": 2, "method": "tools/list"}, self.store)
        tool_names = [t["name"] for t in tools_res["result"]["tools"]]
        self.assertEqual(len(tool_names), 8)
        for expected in (
            "studysync_parse_note",
            "studysync_list_notes",
            "studysync_build_student_pack",
            "studysync_ingest_ai_output",
            "studysync_push_notebooklm",
            "studysync_verify_math",
            "studysync_generate_exam",
            "studysync_workspace_stats",
        ):
            self.assertIn(expected, tool_names)

        math_res = handle_message(
            {
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {
                    "name": "studysync_verify_math",
                    "arguments": {"lhs": "(x - 2)*(x + 2)", "rhs": "x^2 - 4"},
                },
            },
            self.store,
        )
        math_payload = json.loads(math_res["result"]["content"][0]["text"])
        self.assertTrue(math_payload["verified"])

        sample_json = json.dumps(
            {
                "feynman_summary": ["Özdeğer matrisi ölçekler."],
                "confused_explanations": ["Karakteristik polinom det(A - lambda*I) = 0'dır."],
                "formulas_and_theorems": ["Av = lambda * v"],
                "active_recall_cards": [{"front": "İz nedir?", "back": "Köşegen toplamı."}],
            }
        )
        ingest_res = handle_message(
            {
                "jsonrpc": "2.0",
                "id": 4,
                "method": "tools/call",
                "params": {
                    "name": "studysync_ingest_ai_output",
                    "arguments": {"raw_text": sample_json, "course_name": "Lineer Cebir"},
                },
            },
            self.store,
        )
        ingest_payload = json.loads(ingest_res["result"]["content"][0]["text"])
        self.assertEqual(ingest_payload["course_name"], "Lineer Cebir")
        self.assertEqual(ingest_payload["flashcards_count"], 1)

        exam_res = handle_message(
            {
                "jsonrpc": "2.0",
                "id": 5,
                "method": "tools/call",
                "params": {
                    "name": "studysync_generate_exam",
                    "arguments": {"bundle_id_or_course": "Lineer Cebir"},
                },
            },
            self.store,
        )
        exam_payload = json.loads(exam_res["result"]["content"][0]["text"])
        self.assertGreaterEqual(len(exam_payload["questions"]), 1)

        stats_res = handle_message(
            {
                "jsonrpc": "2.0",
                "id": 6,
                "method": "tools/call",
                "params": {"name": "studysync_workspace_stats", "arguments": {}},
            },
            self.store,
        )
        stats_payload = json.loads(stats_res["result"]["content"][0]["text"])
        self.assertEqual(stats_payload["bundles_count"], 1)

        unknown = handle_message(
            {
                "jsonrpc": "2.0",
                "id": 7,
                "method": "tools/call",
                "params": {"name": "nonexistent_tool", "arguments": {}},
            },
            self.store,
        )
        self.assertIn("error", unknown)

    def test_mcp_config_and_cli_command(self) -> None:
        cfg = generate_mcp_client_config()
        self.assertIn("studysync", cfg["mcpServers"])
        self.assertEqual(cfg["mcpServers"]["studysync"]["args"], ["-m", "studysync.cli", "mcp"])

        runner = CliRunner()
        res = runner.invoke(cli, ["mcp-config"])
        self.assertEqual(res.exit_code, 0)
        parsed = json.loads(res.output)
        self.assertIn("studysync", parsed["mcpServers"])


if __name__ == "__main__":
    unittest.main()

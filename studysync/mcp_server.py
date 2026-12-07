"""Antigravity / Claude Desktop / Cursor uyumlu saf stdlib stdio MCP (JSON-RPC 2.0) sunucusu."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from typing import Any

from studysync.ai.notebooklm import GeminiNotebookClient, NotebookApiError
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.engine.diff import DiffEngine
from studysync.engine.exam_engine import ExamEngine
from studysync.engine.verifier import MathVerifier
from studysync.models import SemanticRole
from studysync.parsers import parse_note_file
from studysync.storage.workspace_store import WorkspaceStore

MCP_PROTOCOL_VERSION = "2024-11-05"

MCP_TOOLS: list[dict[str, Any]] = [
    {
        "name": "studysync_parse_note",
        "description": "Bir .nsa, .pdf veya .goodnotes ders notunu ayrıştırıp 4 renkli HSV anotasyonlarıyla yerel StudySync deposuna kaydeder.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "file_path": {"type": "string", "description": "Not dosyasının mutlak yolu"},
                "course_name": {"type": "string", "description": "İsteğe bağlı ders adı"},
            },
            "required": ["file_path"],
        },
    },
    {
        "name": "studysync_list_notes",
        "description": "Yerel StudySync deposundaki defterleri listeler veya anahtar kelimeyle arar.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "İsteğe bağlı arama sorgusu"},
            },
        },
    },
    {
        "name": "studysync_build_student_pack",
        "description": "Defter için Kayan İkili Diff hesaplar ve API anahtarsız Gemini/NotebookLM istem paketi üretir.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "notebook_id": {"type": "string", "description": "Kayıtlı defter kimliği"},
                "output_dir": {"type": "string", "description": "İsteğe bağlı çıktı klasörü"},
                "socratic": {"type": "boolean", "description": "Sokratik ipucu modu (varsayılan true)"},
            },
            "required": ["notebook_id"],
        },
    },
    {
        "name": "studysync_ingest_ai_output",
        "description": "Gemini, NotebookLM veya kullanıcının yapıştırdığı JSON/Markdown ders özetini matematik doğrulamasıyla StudyBundle olarak kaydeder.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "raw_text": {"type": "string", "description": "Yapay zeka çıktısı (JSON veya Markdown)"},
                "course_name": {"type": "string", "description": "Ders adı"},
                "note_id": {"type": "string", "description": "İlişkili defter ID (isteğe bağlı)"},
            },
            "required": ["raw_text", "course_name"],
        },
    },
    {
        "name": "studysync_push_notebooklm",
        "description": "Kayıtlı ders notunu resmi Gemini Notebook API (notebook.googleapis.com/v1) ile NotebookLM'e yükler.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "notebook_id": {"type": "string", "description": "Kayıtlı defter kimliği"},
                "access_token": {"type": "string", "description": "OAuth2 erişim jetonu (boşsa kasadan/ortamdan okunur)"},
                "project_id": {"type": "string", "description": "İsteğe bağlı GCP x-goog-user-project ID"},
            },
            "required": ["notebook_id"],
        },
    },
    {
        "name": "studysync_verify_math",
        "description": "İki matematiksel ifadenin (lhs ve rhs) cebirsel/sayısal denkliğini SymPy veya güvenli AST motoruyla doğrular.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "lhs": {"type": "string", "description": "Sol taraf ifadesi"},
                "rhs": {"type": "string", "description": "Beklenen ifade"},
                "variable": {"type": "string", "description": "Bağımsız değişken (varsayılan x)"},
            },
            "required": ["lhs", "rhs"],
        },
    },
    {
        "name": "studysync_generate_exam",
        "description": "Kayıtlı bir StudyBundle veya ders adından Vize/Final/Quiz deneme sınavı oluşturur.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "bundle_id_or_course": {"type": "string", "description": "StudyBundle kimliği veya ders adı"},
                "exam_type": {
                    "type": "string",
                    "enum": ["midterm", "final", "quiz"],
                    "description": "Sınav türü (varsayılan midterm)",
                },
            },
            "required": ["bundle_id_or_course"],
        },
    },
    {
        "name": "studysync_workspace_stats",
        "description": "Yerel StudySync çalışma alanındaki defter, özet, flashcard ve sınav istatistiklerini döner.",
        "inputSchema": {
            "type": "object",
            "properties": {},
        },
    },
]


def _json_rpc_ok(req_id: Any, result: dict[str, Any]) -> dict[str, Any]:
    return {"jsonrpc": "2.0", "id": req_id, "result": result}


def _json_rpc_err(req_id: Any, code: int, message: str) -> dict[str, Any]:
    return {"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}}


def _tool_result(payload: Any, *, is_error: bool = False) -> dict[str, Any]:
    text = (
        payload
        if isinstance(payload, str)
        else json.dumps(payload, ensure_ascii=False, indent=2)
    )
    return {
        "content": [{"type": "text", "text": text}],
        "isError": is_error,
    }


def _execute_tool(name: str, args: dict[str, Any], store: WorkspaceStore) -> dict[str, Any]:
    if name == "studysync_parse_note":
        file_path = str(args.get("file_path") or "").strip()
        if not file_path:
            return _tool_result({"error": "file_path zorunludur."}, is_error=True)
        course_name = args.get("course_name")
        notebook = parse_note_file(file_path, course_name=course_name)
        meta = store.save_note(notebook)
        role_counts = {
            role.value: sum(
                1
                for page in notebook.pages
                for ann in page.annotations
                if ann.role == role
            )
            for role in SemanticRole
            if role != SemanticRole.NORMAL
        }
        return _tool_result({"saved": meta, "role_counts": role_counts})

    if name == "studysync_list_notes":
        query = str(args.get("query") or "")
        notes = store.search_notes(query) if query.strip() else store.list_notes()
        return _tool_result({"notes": notes})

    if name == "studysync_build_student_pack":
        notebook_id = str(args.get("notebook_id") or "").strip()
        notebook = store.get_note(notebook_id)
        if notebook is None:
            return _tool_result(
                {"error": f"Defter bulunamadı: {notebook_id}"}, is_error=True
            )
        diff_engine = DiffEngine(store.root_dir / "diff_state.db")
        diff = diff_engine.preview_diff(notebook)
        out_dir = Path(
            str(args.get("output_dir") or (store.root_dir / "packs" / notebook_id))
        )
        socratic = bool(args.get("socratic", True))
        files = StudentGeminiPackProvider.export_pack(
            out_dir, notebook, diff, socratic_mode=socratic
        )
        return _tool_result(
            {
                "notebook_id": notebook_id,
                "savings_percent": diff.savings_percent,
                "files": {k: str(v) for k, v in files.items()},
                "gemini_prompt": files["gemini_prompt"].read_text(encoding="utf-8"),
            }
        )

    if name == "studysync_ingest_ai_output":
        raw_text = str(args.get("raw_text") or "").strip()
        course_name = str(args.get("course_name") or "").strip()
        if not raw_text or not course_name:
            return _tool_result(
                {"error": "raw_text ve course_name zorunludur."}, is_error=True
            )
        note_id = args.get("note_id")
        bundle = StudentGeminiPackProvider.ingest_response(raw_text, course_name=course_name)
        bundle_id = store.save_bundle(bundle, note_id=note_id)
        return _tool_result(
            {
                "bundle_id": bundle_id,
                "course_name": bundle.course_name,
                "homeworks_count": len(bundle.socraticHomeworks if hasattr(bundle, "socraticHomeworks") else bundle.socratic_homeworks),
                "flashcards_count": len(bundle.active_recall_cards),
                "formulas_count": len(bundle.formulas_and_theorems),
            }
        )

    if name == "studysync_push_notebooklm":
        notebook_id = str(args.get("notebook_id") or "").strip()
        notebook = store.get_note(notebook_id)
        if notebook is None:
            return _tool_result(
                {"error": f"Defter bulunamadı: {notebook_id}"}, is_error=True
            )
        token = (
            str(args.get("access_token") or "").strip()
            or os.environ.get("STUDYSYNC_NOTEBOOK_TOKEN", "").strip()
            or (store.get_secret("gemini_notebook_token") or "").strip()
        )
        if not token:
            return _tool_result(
                {"error": "NotebookLM OAuth tokenı bulunamadı."}, is_error=True
            )
        project_id = (
            str(args.get("project_id") or "").strip()
            or os.environ.get("STUDYSYNC_GCP_PROJECT", "").strip()
            or (store.get_secret("gcp_project_id") or "").strip()
            or None
        )
        diff_engine = DiffEngine(store.root_dir / "diff_state.db")
        diff = diff_engine.preview_diff(notebook)
        client = GeminiNotebookClient(access_token=token, project_id=project_id)
        try:
            res = client.push_course_bundle(notebook, diff)
            diff_engine.commit(notebook, diff)
            return _tool_result(res.model_dump(mode="json"))
        except NotebookApiError as exc:
            return _tool_result({"error": str(exc)}, is_error=True)

    if name == "studysync_verify_math":
        lhs = str(args.get("lhs") or "")
        rhs = str(args.get("rhs") or "")
        variable = str(args.get("variable") or "x")
        res = MathVerifier.verify_equivalence(lhs, rhs, variable=variable)
        return _tool_result(res.model_dump(mode="json"))

    if name == "studysync_generate_exam":
        key = str(args.get("bundle_id_or_course") or "").strip()
        exam_type = str(args.get("exam_type") or "midterm")
        bundle = store.get_bundle(key)
        if bundle is None:
            return _tool_result(
                {"error": f"Çalışma paketi bulunamadı: {key}"}, is_error=True
            )
        if exam_type not in ("midterm", "final", "quiz"):
            exam_type = "midterm"
        exam = ExamEngine.generate_mock_exam(bundle, exam_type=exam_type)  # type: ignore[arg-type]
        return _tool_result(exam.model_dump(mode="json"))

    if name == "studysync_workspace_stats":
        return _tool_result(store.stats())

    return _tool_result({"error": f"Bilinmeyen araç: {name}"}, is_error=True)


def handle_message(msg: dict[str, Any], store: WorkspaceStore) -> dict[str, Any] | None:
    """Tek bir MCP JSON-RPC 2.0 iletisini işler."""
    method = str(msg.get("method") or "")
    req_id = msg.get("id")

    if method.startswith("notifications/") or req_id is None:
        return None

    if method == "initialize":
        return _json_rpc_ok(
            req_id,
            {
                "protocolVersion": MCP_PROTOCOL_VERSION,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "studysync-mcp", "version": "1.0.0"},
            },
        )

    if method == "ping":
        return _json_rpc_ok(req_id, {})

    if method == "tools/list":
        return _json_rpc_ok(req_id, {"tools": MCP_TOOLS})

    if method == "tools/call":
        params = msg.get("params") or {}
        tool_name = str(params.get("name") or "")
        args = params.get("arguments") or {}
        if not isinstance(args, dict):
            return _json_rpc_err(req_id, -32602, "arguments nesnesi olmalıdır")
        known_names = {t["name"] for t in MCP_TOOLS}
        if tool_name not in known_names:
            return _json_rpc_err(req_id, -32601, f"Bilinmeyen araç: {tool_name}")
        try:
            result = _execute_tool(tool_name, args, store)
            return _json_rpc_ok(req_id, result)
        except Exception as exc:
            return _json_rpc_ok(
                req_id, _tool_result({"error": str(exc)}, is_error=True)
            )

    return _json_rpc_err(req_id, -32601, f"Desteklenmeyen yöntem: {method}")


def generate_mcp_client_config(
    python_executable: str | None = None,
    repo_root: Path | None = None,
) -> dict[str, Any]:
    """Antigravity / Claude Desktop / Cursor için hazır MCP istemci JSON şeması üretir."""
    py = python_executable or sys.executable
    root = str((repo_root or Path(__file__).resolve().parent.parent))
    return {
        "mcpServers": {
            "studysync": {
                "command": py,
                "args": ["-m", "studysync.cli", "mcp"],
                "env": {
                    "PYTHONPATH": root,
                },
            }
        }
    }


def run_stdio_server(store: WorkspaceStore | None = None) -> None:
    """stdin/stdout üzerinden newline-delimited JSON-RPC 2.0 MCP döngüsünü çalıştırır."""
    active_store = store or WorkspaceStore()
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError as exc:
            resp = _json_rpc_err(None, -32700, f"Geçersiz JSON: {exc}")
            sys.stdout.write(json.dumps(resp, ensure_ascii=False) + "\n")
            sys.stdout.flush()
            continue

        if not isinstance(msg, dict):
            continue
        reply = handle_message(msg, active_store)
        if reply is not None:
            sys.stdout.write(json.dumps(reply, ensure_ascii=False) + "\n")
            sys.stdout.flush()

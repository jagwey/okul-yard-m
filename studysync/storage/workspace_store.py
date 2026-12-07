"""Masaüstü ve Antigravity MCP için SQLite çalışma alanı + 0600 anahtar kasası."""

from __future__ import annotations

import json
import os
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from studysync.models import ParsedNotebook, StudyBundle


class WorkspaceStore:
    """Kullanıcının yerel defter, StudyBundle, flashcard, LMS ve sınav geçmişini saklar."""

    def __init__(self, root_dir: Path | str | None = None) -> None:
        self.root_dir = Path(root_dir) if root_dir is not None else (Path.home() / ".studysync")
        self.root_dir.mkdir(parents=True, exist_ok=True)
        self.db_path = self.root_dir / "workspace.db"
        self.secrets_path = self.root_dir / "secrets.json"
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(self.db_path))
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS notes (
                    notebook_id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    course_name TEXT NOT NULL,
                    source_format TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    payload_json TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS bundles (
                    bundle_id TEXT PRIMARY KEY,
                    note_id TEXT,
                    course_name TEXT NOT NULL,
                    provider TEXT NOT NULL,
                    generated_at TEXT NOT NULL,
                    payload_json TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS flashcard_mastery (
                    card_key TEXT PRIMARY KEY,
                    state TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS lms_items (
                    item_id TEXT PRIMARY KEY,
                    university_id TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    payload_json TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS exam_results (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    course_name TEXT NOT NULL,
                    earned_points INTEGER NOT NULL,
                    total_points INTEGER NOT NULL,
                    taken_at TEXT NOT NULL,
                    payload_json TEXT NOT NULL
                );
                """
            )
            conn.commit()

    def _now_iso(self) -> str:
        return datetime.now(timezone.utc).isoformat()

    # ── Notlar ──────────────────────────────────────────────────────────

    def save_note(self, notebook: ParsedNotebook) -> dict[str, Any]:
        now = self._now_iso()
        course = notebook.course_name or notebook.title
        payload = notebook.model_dump_json()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO notes (notebook_id, title, course_name, source_format, updated_at, payload_json)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(notebook_id) DO UPDATE SET
                    title = excluded.title,
                    course_name = excluded.course_name,
                    source_format = excluded.source_format,
                    updated_at = excluded.updated_at,
                    payload_json = excluded.payload_json
                """,
                (notebook.notebook_id, notebook.title, course, notebook.source_format, now, payload),
            )
            conn.commit()
        return {
            "notebook_id": notebook.notebook_id,
            "title": notebook.title,
            "course_name": course,
            "page_count": len(notebook.pages),
            "updated_at": now,
        }

    def list_notes(self) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT notebook_id, title, course_name, source_format, updated_at, payload_json "
                "FROM notes ORDER BY updated_at DESC"
            ).fetchall()
        results: list[dict[str, Any]] = []
        for r in rows:
            data = json.loads(str(r["payload_json"]))
            results.append(
                {
                    "notebook_id": str(r["notebook_id"]),
                    "title": str(r["title"]),
                    "course_name": str(r["course_name"]),
                    "source_format": str(r["source_format"]),
                    "updated_at": str(r["updated_at"]),
                    "page_count": len(data.get("pages") or []),
                }
            )
        return results

    def get_note(self, notebook_id: str) -> ParsedNotebook | None:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT payload_json FROM notes WHERE notebook_id = ?",
                (notebook_id,),
            ).fetchone()
        if row is None:
            return None
        return ParsedNotebook.model_validate_json(str(row["payload_json"]))

    def search_notes(self, query: str) -> list[dict[str, Any]]:
        q = query.strip().lower()
        if not q:
            return self.list_notes()
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT notebook_id, title, course_name, source_format, updated_at, payload_json "
                "FROM notes ORDER BY updated_at DESC"
            ).fetchall()
        matched: list[dict[str, Any]] = []
        for r in rows:
            raw_json = str(r["payload_json"])
            if (
                q in str(r["title"]).lower()
                or q in str(r["course_name"]).lower()
                or q in raw_json.lower()
            ):
                data = json.loads(raw_json)
                matched.append(
                    {
                        "notebook_id": str(r["notebook_id"]),
                        "title": str(r["title"]),
                        "course_name": str(r["course_name"]),
                        "source_format": str(r["source_format"]),
                        "updated_at": str(r["updated_at"]),
                        "page_count": len(data.get("pages") or []),
                    }
                )
        return matched

    # ── StudyBundle'lar ─────────────────────────────────────────────────

    def save_bundle(
        self,
        bundle: StudyBundle,
        *,
        bundle_id: str | None = None,
        note_id: str | None = None,
    ) -> str:
        resolved_id = bundle_id or f"{bundle.course_name.lower().replace(' ', '-')}-{int(bundle.generated_at.timestamp())}"
        provider = bundle.token_usage.provider if bundle.token_usage else "local"
        payload = bundle.model_dump_json()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO bundles (bundle_id, note_id, course_name, provider, generated_at, payload_json)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(bundle_id) DO UPDATE SET
                    note_id = excluded.note_id,
                    course_name = excluded.course_name,
                    provider = excluded.provider,
                    generated_at = excluded.generated_at,
                    payload_json = excluded.payload_json
                """,
                (
                    resolved_id,
                    note_id,
                    bundle.course_name,
                    provider,
                    bundle.generated_at.isoformat(),
                    payload,
                ),
            )
            conn.commit()
        return resolved_id

    def list_bundles(self) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT bundle_id, note_id, course_name, provider, generated_at "
                "FROM bundles ORDER BY generated_at DESC"
            ).fetchall()
        return [
            {
                "bundle_id": str(r["bundle_id"]),
                "note_id": r["note_id"],
                "course_name": str(r["course_name"]),
                "provider": str(r["provider"]),
                "generated_at": str(r["generated_at"]),
            }
            for r in rows
        ]

    def get_bundle(self, bundle_id_or_course: str) -> StudyBundle | None:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT payload_json FROM bundles WHERE bundle_id = ? "
                "OR lower(course_name) = lower(?) ORDER BY generated_at DESC LIMIT 1",
                (bundle_id_or_course, bundle_id_or_course),
            ).fetchone()
        if row is None:
            return None
        return StudyBundle.model_validate_json(str(row["payload_json"]))

    # ── Flashcard, LMS & Sınav Geçmişi ──────────────────────────────────

    def set_flashcard_mastery(self, card_key: str, state: str) -> None:
        now = self._now_iso()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO flashcard_mastery (card_key, state, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(card_key) DO UPDATE SET
                    state = excluded.state,
                    updated_at = excluded.updated_at
                """,
                (card_key, state, now),
            )
            conn.commit()

    def get_flashcard_mastery(self, card_key: str) -> str:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT state FROM flashcard_mastery WHERE card_key = ?",
                (card_key,),
            ).fetchone()
        return str(row["state"]) if row is not None else "newCard"

    def save_lms_items(
        self, university_id: str, kind: str, items: list[dict[str, Any]]
    ) -> int:
        with self._connect() as conn:
            for idx, item in enumerate(items):
                item_id = str(item.get("announcement_id") or item.get("title") or f"{kind}-{idx}")
                conn.execute(
                    """
                    INSERT INTO lms_items (item_id, university_id, kind, payload_json)
                    VALUES (?, ?, ?, ?)
                    ON CONFLICT(item_id) DO UPDATE SET
                        university_id = excluded.university_id,
                        kind = excluded.kind,
                        payload_json = excluded.payload_json
                    """,
                    (item_id, university_id, kind, json.dumps(item, ensure_ascii=False)),
                )
            conn.commit()
        return len(items)

    def list_lms_items(self, university_id: str | None = None) -> list[dict[str, Any]]:
        with self._connect() as conn:
            if university_id:
                rows = conn.execute(
                    "SELECT item_id, university_id, kind, payload_json FROM lms_items WHERE university_id = ?",
                    (university_id,),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT item_id, university_id, kind, payload_json FROM lms_items"
                ).fetchall()
        return [
            {
                "item_id": str(r["item_id"]),
                "university_id": str(r["university_id"]),
                "kind": str(r["kind"]),
                "data": json.loads(str(r["payload_json"])),
            }
            for r in rows
        ]

    def save_exam_result(
        self,
        course_name: str,
        earned_points: int,
        total_points: int,
        payload: dict[str, Any] | None = None,
    ) -> None:
        now = self._now_iso()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO exam_results (course_name, earned_points, total_points, taken_at, payload_json)
                VALUES (?, ?, ?, ?, ?)
                """,
                (
                    course_name,
                    earned_points,
                    total_points,
                    now,
                    json.dumps(payload or {}, ensure_ascii=False),
                ),
            )
            conn.commit()

    def list_exam_results(self) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT course_name, earned_points, total_points, taken_at, payload_json "
                "FROM exam_results ORDER BY id DESC"
            ).fetchall()
        return [
            {
                "course_name": str(r["course_name"]),
                "earned_points": int(r["earned_points"]),
                "total_points": int(r["total_points"]),
                "taken_at": str(r["taken_at"]),
                "details": json.loads(str(r["payload_json"])),
            }
            for r in rows
        ]

    def stats(self) -> dict[str, Any]:
        with self._connect() as conn:
            notes_cnt = conn.execute("SELECT COUNT(*) FROM notes").fetchone()[0]
            bundles_cnt = conn.execute("SELECT COUNT(*) FROM bundles").fetchone()[0]
            known_cards = conn.execute(
                "SELECT COUNT(*) FROM flashcard_mastery WHERE state = 'known'"
            ).fetchone()[0]
            exams_cnt = conn.execute("SELECT COUNT(*) FROM exam_results").fetchone()[0]
        return {
            "root_dir": str(self.root_dir),
            "notes_count": int(notes_cnt),
            "bundles_count": int(bundles_cnt),
            "known_flashcards_count": int(known_cards),
            "exams_count": int(exams_cnt),
            "recent_bundles": self.list_bundles()[:5],
        }

    # ── 0600 Gizli Anahtar Kasası ────────────────────────────────────────

    def _read_secrets(self) -> dict[str, str]:
        if not self.secrets_path.exists():
            return {}
        try:
            raw = json.loads(self.secrets_path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                return {str(k): str(v) for k, v in raw.items()}
        except Exception:
            pass
        return {}

    def _write_secrets(self, data: dict[str, str]) -> None:
        self.secrets_path.write_text(
            json.dumps(data, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        os.chmod(self.secrets_path, 0o600)

    def put_secret(self, key: str, value: str) -> None:
        data = self._read_secrets()
        data[key] = value
        self._write_secrets(data)

    def get_secret(self, key: str) -> str | None:
        return self._read_secrets().get(key)

    def delete_secret(self, key: str) -> None:
        data = self._read_secrets()
        if key in data:
            del data[key]
            self._write_secrets(data)

    def list_secret_keys(self) -> list[str]:
        return sorted(self._read_secrets().keys())

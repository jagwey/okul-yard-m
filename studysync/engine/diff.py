"""Delta / Kayan İkili (Sliding Pair) Diff Motoru ve SQLite önbelleği."""

from __future__ import annotations

import sqlite3
from datetime import datetime, timezone
from pathlib import Path

from studysync.models import DiffPageSelection, DiffResult, ParsedNotebook, ParsedPage
from studysync.parsers.base import compute_page_hash


class DiffEngine:
    """Sayfa SHA-256 özetlerini takip eder ve yalnızca değişen + önceki ders bağlamını seçer."""

    def __init__(self, db_path: Path | str = Path(".studysync/state.db")) -> None:
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(self.db_path))
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS notebooks (
                    notebook_id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    last_synced_at TEXT NOT NULL
                )
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS pages (
                    notebook_id TEXT NOT NULL,
                    page_id TEXT NOT NULL,
                    page_index INTEGER NOT NULL,
                    content_hash TEXT NOT NULL,
                    last_updated TEXT,
                    session_date TEXT,
                    PRIMARY KEY (notebook_id, page_id)
                )
                """
            )
            conn.commit()

    def _load_cached_hashes(self, notebook_id: str) -> dict[str, str]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT page_id, content_hash FROM pages WHERE notebook_id = ?",
                (notebook_id,),
            ).fetchall()
        return {str(r["page_id"]): str(r["content_hash"]) for r in rows}

    def preview_diff(self, notebook: ParsedNotebook) -> DiffResult:
        """Veritabanını değiştirmeden değişen sayfaları ve Kayan İkili bağlamını hesaplar."""
        total_pages = len(notebook.pages)
        if total_pages == 0:
            return DiffResult(
                notebook_id=notebook.notebook_id,
                total_pages=0,
                changed_pages=[],
                context_pages=[],
                selected_pages=[],
                unchanged_count=0,
                savings_percent=0.0,
            )

        cached = self._load_cached_hashes(notebook.notebook_id)
        changed_pages: list[ParsedPage] = []
        for page in notebook.pages:
            page_hash = page.content_hash or compute_page_hash(page)
            if cached.get(page.page_id) != page_hash:
                changed_pages.append(page)

        changed_ids = {p.page_id for p in changed_pages}
        non_changed = [p for p in notebook.pages if p.page_id not in changed_ids]

        context_pages: list[ParsedPage] = []
        if changed_pages and non_changed:
            context_pages = self._select_sliding_pair_context(changed_pages, non_changed)

        selections_by_id: dict[str, DiffPageSelection] = {}
        for page in context_pages:
            selections_by_id[page.page_id] = DiffPageSelection(
                page=page, reason="previous_lecture_context"
            )
        for page in changed_pages:
            selections_by_id[page.page_id] = DiffPageSelection(
                page=page, reason="changed"
            )

        selected_pages = sorted(
            selections_by_id.values(), key=lambda sel: sel.page.page_index
        )
        unchanged_count = total_pages - len(changed_pages)
        raw_savings = (1.0 - (len(selected_pages) / float(total_pages))) * 100.0
        savings_percent = round(max(0.0, min(100.0, raw_savings)), 1)

        return DiffResult(
            notebook_id=notebook.notebook_id,
            total_pages=total_pages,
            changed_pages=changed_pages,
            context_pages=context_pages,
            selected_pages=selected_pages,
            unchanged_count=unchanged_count,
            savings_percent=savings_percent,
        )

    @staticmethod
    def _select_sliding_pair_context(
        changed_pages: list[ParsedPage],
        non_changed: list[ParsedPage],
    ) -> list[ParsedPage]:
        """Kayan İkili Kuralı: değişen sayfalar dışındaki en son önceki ders oturumunu seçer."""
        dated_non_changed = [p for p in non_changed if p.session_date]
        if dated_non_changed:
            changed_dates = sorted(
                {p.session_date for p in changed_pages if p.session_date}
            )
            if changed_dates:
                earliest_changed = changed_dates[0]
                earlier_sessions = [
                    p
                    for p in dated_non_changed
                    if p.session_date is not None and p.session_date < earliest_changed
                ]
                if earlier_sessions:
                    target_date = max(
                        p.session_date for p in earlier_sessions if p.session_date
                    )
                    return [
                        p
                        for p in earlier_sessions
                        if p.session_date == target_date
                    ]

            latest_date = max(
                p.session_date for p in dated_non_changed if p.session_date
            )
            return [p for p in dated_non_changed if p.session_date == latest_date]

        # session_date yoksa değişen en küçük sayfa indeksinin hemen öncesindeki 1-2 sayfayı seç
        min_changed_index = min(p.page_index for p in changed_pages)
        preceding = sorted(
            [p for p in non_changed if p.page_index < min_changed_index],
            key=lambda p: p.page_index,
        )
        if preceding:
            return preceding[-2:]
        return sorted(non_changed, key=lambda p: p.page_index)[:2]

    def commit(self, notebook: ParsedNotebook) -> None:
        """AI sentezi/senkronizasyonu başarıyla tamamlandıktan sonra yeni hash checkpoint'ini yazar."""
        now_iso = datetime.now(timezone.utc).isoformat()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO notebooks (notebook_id, title, last_synced_at)
                VALUES (?, ?, ?)
                ON CONFLICT(notebook_id) DO UPDATE SET
                    title = excluded.title,
                    last_synced_at = excluded.last_synced_at
                """,
                (notebook.notebook_id, notebook.title, now_iso),
            )
            conn.execute(
                "DELETE FROM pages WHERE notebook_id = ?",
                (notebook.notebook_id,),
            )
            for page in notebook.pages:
                page_hash = page.content_hash or compute_page_hash(page)
                conn.execute(
                    """
                    INSERT INTO pages (
                        notebook_id, page_id, page_index, content_hash, last_updated, session_date
                    ) VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    (
                        notebook.notebook_id,
                        page.page_id,
                        page.page_index,
                        page_hash,
                        page.last_updated.isoformat() if page.last_updated else None,
                        page.session_date,
                    ),
                )
            conn.commit()

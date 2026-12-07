"""Delta / Kayan İkili (Sliding Pair) DiffEngine testleri."""

from __future__ import annotations

import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from studysync.engine.diff import DiffEngine
from studysync.models import ParsedNotebook, ParsedPage
from studysync.parsers.base import compute_page_hash


def _make_notebook(
    pages_spec: list[tuple[int, str, str]],
    notebook_id: str = "nb-diff-01",
) -> ParsedNotebook:
    pages: list[ParsedPage] = []
    for idx, session_date, text in pages_spec:
        dt = datetime.fromisoformat(f"{session_date}T10:00:00+00:00")
        page = ParsedPage(
            page_id=f"page-{idx}",
            page_index=idx,
            last_updated=dt,
            session_date=session_date,
            text_content=text,
        )
        page.content_hash = compute_page_hash(page)
        pages.append(page)
    return ParsedNotebook(
        notebook_id=notebook_id,
        title="Analiz II",
        source_path="/tmp/analiz.nsa",
        source_format="noteshelf",
        pages=pages,
    )


class TestDiffEngine(unittest.TestCase):
    def test_first_scan_and_repeat_scan(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            engine = DiffEngine(Path(tmpdir) / "state.db")
            nb = _make_notebook(
                [
                    (1, "2026-11-24", "Ders 1 Sayfa 1"),
                    (2, "2026-11-24", "Ders 1 Sayfa 2"),
                ]
            )

            # İlk taramada tüm sayfalar değişmiş olmalı
            first = engine.preview_diff(nb)
            self.assertEqual(len(first.changed_pages), 2)
            self.assertEqual(len(first.context_pages), 0)
            self.assertEqual(first.savings_percent, 0.0)

            # commit() çağrılmadan checkpoint ilerlememeli
            still_first = engine.preview_diff(nb)
            self.assertEqual(len(still_first.changed_pages), 2)

            # commit() sonrası aynı defter 0 değişiklik ve %100 tasarruf vermeli
            engine.commit(nb)
            second = engine.preview_diff(nb)
            self.assertEqual(len(second.changed_pages), 0)
            self.assertEqual(len(second.selected_pages), 0)
            self.assertEqual(second.unchanged_count, 2)
            self.assertEqual(second.savings_percent, 100.0)

    def test_sliding_pair_10_pages_last_2_changed(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            engine = DiffEngine(Path(tmpdir) / "state.db")
            initial_specs = [
                (1, "2026-11-10", "Hafta 1 s1"),
                (2, "2026-11-10", "Hafta 1 s2"),
                (3, "2026-11-17", "Hafta 2 s1"),
                (4, "2026-11-17", "Hafta 2 s2"),
                (5, "2026-11-24", "Hafta 3 s1"),
                (6, "2026-11-24", "Hafta 3 s2"),
                (7, "2026-12-01", "Onceki ders s1"),
                (8, "2026-12-01", "Onceki ders s2"),
                (9, "2026-12-07", "Taslak s9"),
                (10, "2026-12-07", "Taslak s10"),
            ]
            nb_initial = _make_notebook(initial_specs)
            engine.commit(nb_initial)

            # Son 2 sayfa güncelleniyor
            updated_specs = initial_specs[:8] + [
                (9, "2026-12-07", "Bugünkü ders s9 güncel"),
                (10, "2026-12-07", "Bugünkü ders s10 güncel"),
            ]
            nb_updated = _make_notebook(updated_specs)

            diff = engine.preview_diff(nb_updated)
            self.assertEqual(diff.total_pages, 10)
            self.assertEqual([p.page_index for p in diff.changed_pages], [9, 10])
            # Kayan İkili: yalnızca önceki yüz yüze dersin sayfaları (7, 8) bağlam olarak eklenmeli
            self.assertEqual([p.page_index for p in diff.context_pages], [7, 8])
            self.assertEqual(
                [s.page.page_index for s in diff.selected_pages], [7, 8, 9, 10]
            )
            self.assertEqual(diff.unchanged_count, 8)
            self.assertEqual(diff.savings_percent, 60.0)


if __name__ == "__main__":
    unittest.main()

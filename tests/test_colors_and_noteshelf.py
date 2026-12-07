"""HSV renk sınıflandırması, Noteshelf (.nsa), PDF ve Goodnotes parser testleri."""

from __future__ import annotations

import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from studysync.models import BoundingBox, SemanticAnnotation, SemanticRole
from studysync.parsers import parse_note_file
from studysync.parsers.base import (
    argb_to_hsv,
    argb_to_rgba,
    classify_stroke_color,
    cluster_annotations,
)
from studysync.parsers.noteshelf import NoteshelfParser
from tests.fixtures import (
    PageSpec,
    StrokeSpec,
    create_synthetic_goodnotes,
    create_synthetic_nsa,
    create_synthetic_pdf,
    to_signed_int32,
)


class TestColorAndNoteshelfParser(unittest.TestCase):
    def test_signed_32bit_argb_masking_and_hsv(self) -> None:
        green_unsigned = 0xFF00CC44
        green_signed = to_signed_int32(green_unsigned)
        self.assertLess(green_signed, 0)
        self.assertEqual(argb_to_rgba(green_signed), (0, 204, 68, 255))

        role, hue, sat, val = classify_stroke_color(green_signed)
        self.assertEqual(role, SemanticRole.HOMEWORK_TASK)
        self.assertGreaterEqual(hue, 80.0)
        self.assertLessEqual(hue, 165.0)
        self.assertGreater(sat, 0.5)
        self.assertGreater(val, 0.5)

    def test_dark_mode_and_neutral_colors_are_normal(self) -> None:
        # Siyah (açık kağıt kalemi) ve beyaz (koyu kağıt kalemi) NORMAL olmalı
        for color in (0xFF000000, 0xFFFFFFFF, 0xFF666666, 0x1000FF00):
            role, _, _, _ = classify_stroke_color(to_signed_int32(color))
            self.assertEqual(role, SemanticRole.NORMAL)

    def test_all_four_semantic_roles_detected(self) -> None:
        cases = [
            (0xFF00CC44, SemanticRole.HOMEWORK_TASK),
            (0xFFFF2222, SemanticRole.CONFUSED_EXPLAIN),
            (0xFFFFEE00, SemanticRole.EXAM_IMPORTANT),
            (0xFF1166FF, SemanticRole.FORMULA_THEOREM),
        ]
        for color, expected_role in cases:
            role, _, _, _ = classify_stroke_color(to_signed_int32(color))
            self.assertEqual(role, expected_role)

    def test_cluster_annotations_merges_nearby_same_role(self) -> None:
        h, s, v, _ = argb_to_hsv(0xFF00CC44)
        a1 = SemanticAnnotation(
            role=SemanticRole.HOMEWORK_TASK,
            color_argb=0xFF00CC44,
            hue_deg=h,
            saturation=s,
            value=v,
            bbox=BoundingBox(min_x=10, min_y=10, max_x=50, max_y=30),
            stroke_count=1,
            text_hint="Soru 1",
        )
        a2 = SemanticAnnotation(
            role=SemanticRole.HOMEWORK_TASK,
            color_argb=0xFF00CC44,
            hue_deg=h,
            saturation=s,
            value=v,
            bbox=BoundingBox(min_x=20, min_y=40, max_x=80, max_y=60),
            stroke_count=1,
            text_hint="devam",
        )
        a3 = SemanticAnnotation(
            role=SemanticRole.HOMEWORK_TASK,
            color_argb=0xFF00CC44,
            hue_deg=h,
            saturation=s,
            value=v,
            bbox=BoundingBox(min_x=300, min_y=300, max_x=350, max_y=330),
            stroke_count=1,
        )
        clustered = cluster_annotations([a1, a2, a3], margin=24.0)
        self.assertEqual(len(clustered), 2)
        self.assertEqual(clustered[0].stroke_count, 2)
        self.assertEqual(clustered[0].bbox.max_x, 80.0)
        self.assertEqual(clustered[0].bbox.max_y, 60.0)

    def test_noteshelf_parser_xml_and_binary_plist(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            pages = [
                PageSpec(
                    page_id="p-alpha",
                    last_updated=datetime(2026, 12, 1, 9, 0, tzinfo=timezone.utc),
                    recognition_text="Sayfa 1: Matris Çarpımı",
                    strokes=[
                        StrokeSpec(0xFF000000, 10, 10, 50, 20),
                        StrokeSpec(0xFF00CC44, 20, 100, 120, 120, "Ödev 1a"),
                        StrokeSpec(0xFF00CC44, 25, 130, 140, 150, "Ödev 1b"),
                    ],
                ),
                PageSpec(
                    page_id="p-beta",
                    last_updated=datetime(2026, 12, 5, 11, 30, tzinfo=timezone.utc),
                    recognition_text="Sayfa 2: Özdeğerler",
                    strokes=[
                        StrokeSpec(0xFFFF2222, 10, 50, 120, 80, "Neden det(A-lambda*I)=0?"),
                        StrokeSpec(0xFFFFEE00, 10, 120, 150, 140, "Sınavda çıkar"),
                        StrokeSpec(0xFF1166FF, 10, 180, 160, 200, "Av = lambda v"),
                    ],
                ),
            ]
            nsa_xml = create_synthetic_nsa(
                tmp / "lineer_xml.nsa",
                title="Lineer Cebir",
                pages=pages,
                binary_plist=False,
            )
            nsa_bin = create_synthetic_nsa(
                tmp / "lineer_bin.nsa",
                title="Lineer Cebir",
                pages=pages,
                binary_plist=True,
            )

            for nsa_path in (nsa_xml, nsa_bin):
                nb = NoteshelfParser().parse(nsa_path)
                self.assertEqual(nb.title, "Lineer Cebir")
                self.assertEqual(len(nb.pages), 2)
                self.assertEqual(nb.pages[0].page_id, "p-alpha")
                self.assertEqual(nb.pages[0].session_date, "2026-12-01")
                self.assertIn("Matris Çarpımı", nb.pages[0].text_content)
                # İki yakın yeşil vuruş tek bir kümede birleşmiş olmalı
                self.assertEqual(len(nb.pages[0].annotations), 1)
                self.assertEqual(
                    nb.pages[0].annotations[0].role, SemanticRole.HOMEWORK_TASK
                )
                self.assertEqual(nb.pages[0].annotations[0].stroke_count, 2)

                # Sayfa 2'de 3 farklı renk rolü olmalı
                roles_p2 = {a.role for a in nb.pages[1].annotations}
                self.assertEqual(
                    roles_p2,
                    {
                        SemanticRole.CONFUSED_EXPLAIN,
                        SemanticRole.EXAM_IMPORTANT,
                        SemanticRole.FORMULA_THEOREM,
                    },
                )
                self.assertTrue(nb.pages[1].content_hash)

    def test_pdf_and_goodnotes_graceful_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            pdf_path = create_synthetic_pdf(tmp / "ders.pdf", "Laplace Donusumu")
            nb_pdf = parse_note_file(pdf_path)
            self.assertEqual(nb_pdf.source_format, "pdf")
            self.assertEqual(len(nb_pdf.pages), 2)
            self.assertIn("Laplace Donusumu", nb_pdf.pages[0].text_content)

            gn_fb = create_synthetic_goodnotes(tmp / "notlar.goodnotes", embed_pdf=False)
            nb_gn_fb = parse_note_file(gn_fb)
            self.assertEqual(nb_gn_fb.source_format, "goodnotes")
            self.assertGreaterEqual(len(nb_gn_fb.pages), 1)
            self.assertTrue(nb_gn_fb.parse_warnings)

            gn_pdf = create_synthetic_goodnotes(tmp / "slayt.goodnotes", embed_pdf=True)
            nb_gn_pdf = parse_note_file(gn_pdf)
            self.assertEqual(len(nb_gn_pdf.pages), 2)
            self.assertIn("Goodnotes Embedded Slide", nb_gn_pdf.pages[0].text_content)


if __name__ == "__main__":
    unittest.main()

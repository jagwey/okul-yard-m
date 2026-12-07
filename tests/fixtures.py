"""Testler için sentetik .nsa (Noteshelf), .pdf ve .goodnotes dosya üreteçleri."""

from __future__ import annotations

import plistlib
import sqlite3
import tempfile
import zipfile
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path


def to_signed_int32(argb: int) -> int:
    """İşaretsiz 32-bit ARGB rengini SQLite işaretli 32-bit tamsayıya dönüştürür."""
    val = argb & 0xFFFFFFFF
    return val - 0x100000000 if val >= 0x80000000 else val


@dataclass
class StrokeSpec:
    color_argb: int
    min_x: float
    min_y: float
    max_x: float
    max_y: float
    text_hint: str | None = None
    signed_in_db: bool = True


@dataclass
class PageSpec:
    page_id: str
    last_updated: datetime
    recognition_text: str = ""
    strokes: list[StrokeSpec] | None = None
    template_name: str = "grid.ns_pdf"


def create_synthetic_nsa(
    target_path: Path,
    title: str = "Diferansiyel Denklemler",
    notebook_id: str = "nb-test-001",
    pages: list[PageSpec] | None = None,
    binary_plist: bool = False,
) -> Path:
    """Gerçek Noteshelf (.nsa) arşiv yapısına sadık test dosyası üretir."""
    if pages is None:
        pages = [
            PageSpec(
                page_id="page-1",
                last_updated=datetime(2026, 12, 1, 10, 0, tzinfo=timezone.utc),
                recognition_text="1. Mertebe Lineer Diferansiyel Denklemler",
                strokes=[
                    StrokeSpec(0xFF000000, 10, 10, 100, 30, "Normal siyah yazı"),
                    StrokeSpec(0xFFFFFFFF, 10, 40, 100, 60, "Normal beyaz yazı"),
                    StrokeSpec(0xFF00CC44, 20, 100, 180, 130, "Ödev: y' + 2y = e^x"),
                    StrokeSpec(0xFF00CC44, 25, 138, 190, 160, "Ödev devamı"),
                    StrokeSpec(0xFFFF2222, 20, 200, 200, 230, "İntegral çarpanı nereden geldi?"),
                    StrokeSpec(0xFFFFEE00, 20, 260, 210, 285, "Sınavda kesin çıkar"),
                    StrokeSpec(0xFF1166FF, 20, 310, 220, 340, "mu(x) = exp(integral(P(x)dx))"),
                ],
            )
        ]

    target_path.parent.mkdir(parents=True, exist_ok=True)
    plist_fmt = plistlib.FMT_BINARY if binary_plist else plistlib.FMT_XML

    doc_plist = {
        "uuid": notebook_id,
        "title": title,
        "pages": [
            {
                "uuid": p.page_id,
                "lastUpdated": (
                    p.last_updated.astimezone(timezone.utc).replace(tzinfo=None)
                    if binary_plist and p.last_updated.tzinfo
                    else p.last_updated
                ),
                "template": p.template_name,
            }
            for p in pages
        ],
    }

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)
        with zipfile.ZipFile(target_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("Document.plist", plistlib.dumps(doc_plist, fmt=plist_fmt))
            zf.writestr("Templates/grid.ns_pdf", b"%PDF-1.4\n%fake-template\n")

            for p in pages:
                if p.recognition_text:
                    rec_plist = {
                        "pageId": p.page_id,
                        "recognizedText": p.recognition_text,
                    }
                    zf.writestr(
                        f"RecognitionInfo_{p.page_id}.plist",
                        plistlib.dumps(rec_plist, fmt=plist_fmt),
                    )

                db_path = tmp / f"{p.page_id}.sqlite"
                conn = sqlite3.connect(str(db_path))
                conn.execute(
                    """
                    CREATE TABLE annotation (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        strokeColor INTEGER NOT NULL,
                        minX REAL,
                        minY REAL,
                        maxX REAL,
                        maxY REAL,
                        textHint TEXT,
                        lastUpdated REAL
                    )
                    """
                )
                for stroke in p.strokes or []:
                    stored_color = (
                        to_signed_int32(stroke.color_argb)
                        if stroke.signed_in_db
                        else stroke.color_argb
                    )
                    conn.execute(
                        """
                        INSERT INTO annotation (strokeColor, minX, minY, maxX, maxY, textHint, lastUpdated)
                        VALUES (?, ?, ?, ?, ?, ?, ?)
                        """,
                        (
                            stored_color,
                            stroke.min_x,
                            stroke.min_y,
                            stroke.max_x,
                            stroke.max_y,
                            stroke.text_hint,
                            p.last_updated.timestamp(),
                        ),
                    )
                conn.commit()
                conn.close()
                zf.write(db_path, arcname=f"Annotations/{p.page_id}")

    return target_path


def create_synthetic_pdf(target_path: Path, text: str = "Turev ve Integral Ozeti") -> Path:
    """Stdlib fallbacks tarafından okunabilen minimal sentetik PDF üretir."""
    target_path.parent.mkdir(parents=True, exist_ok=True)
    escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
    content = (
        b"%PDF-1.4\n"
        b"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
        b"2 0 obj << /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >> endobj\n"
        b"3 0 obj << /Type /Page /Parent 2 0 R /Contents 5 0 R >> endobj\n"
        b"4 0 obj << /Type /Page /Parent 2 0 R >> endobj\n"
        b"5 0 obj << /Length 44 >> stream\n"
        b"BT /F1 12 Tf 72 720 Td (" + escaped.encode("utf-8") + b") Tj ET\n"
        b"endstream endobj\n"
        b"%%EOF\n"
    )
    target_path.write_bytes(content)
    return target_path


def create_synthetic_goodnotes(
    target_path: Path,
    embed_pdf: bool = False,
) -> Path:
    """Gömülü PDF'li veya fallback gerektiren sentetik .goodnotes arşivi üretir."""
    target_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(target_path, "w") as zf:
        if embed_pdf:
            with tempfile.TemporaryDirectory() as tmpdir:
                pdf_path = create_synthetic_pdf(
                    Path(tmpdir) / "embedded.pdf", text="Goodnotes Embedded Slide"
                )
                zf.write(pdf_path, arcname="attachments/slides.pdf")
        else:
            zf.writestr("notes/index.pb", b"\x08\x01\x12\x09goodnotes")
            zf.writestr("metadata.json", '{"title": "Analiz Notları"}')
    return target_path

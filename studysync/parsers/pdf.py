"""PDF (.pdf) ve Goodnotes (.goodnotes) ayrıştırıcıları + Graceful Fallback."""

from __future__ import annotations

import base64
import hashlib
import io
import json
import re
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path

from studysync.config import ColorHueRule
from studysync.models import ParsedNotebook, ParsedPage
from studysync.parsers.base import BaseNoteParser, compute_page_hash

_PDF_TEXT_BLOCK_RE = re.compile(rb"\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj")
_PDF_TJ_ARRAY_RE = re.compile(rb"\[(.*?)\]\s*TJ", re.DOTALL)
_PDF_PAGE_RE = re.compile(rb"/Type\s*/Page(?!s)\b")


def _extract_stdlib_pdf_text(raw_bytes: bytes) -> list[str]:
    """pypdfium2 yokken basit/sentetik PDF'lerden gömülü metin bloklarını ayıklar."""
    text_parts: list[str] = []
    for match in _PDF_TEXT_BLOCK_RE.finditer(raw_bytes):
        fragment = (
            match.group(1)
            .replace(rb"\(", b"(")
            .replace(rb"\)", b")")
            .replace(rb"\\", b"\\")
        )
        decoded = fragment.decode("utf-8", errors="ignore").strip()
        if decoded:
            text_parts.append(decoded)

    for arr_match in _PDF_TJ_ARRAY_RE.finditer(raw_bytes):
        inner = re.findall(rb"\(([^()\\]*(?:\\.[^()\\]*)*)\)", arr_match.group(1))
        joined = "".join(
            part.decode("utf-8", errors="ignore") for part in inner
        ).strip()
        if joined:
            text_parts.append(joined)
    return text_parts


class GenericPdfParser(BaseNoteParser):
    """PDF dosyalarını sayfa bazında ayrıştırır (pypdfium2 varsa render + metin, yoksa stdlib fallback)."""

    supported_extensions = (".pdf",)

    def parse(
        self,
        file_path: Path,
        color_rules: list[ColorHueRule] | None = None,
    ) -> ParsedNotebook:
        del color_rules  # PDF düz görsel/metin hattından gelir
        path = Path(file_path)
        if not path.exists():
            raise FileNotFoundError(f"PDF dosyası bulunamadı: {path}")

        warnings: list[str] = []
        pages: list[ParsedPage] = []
        mtime = datetime.fromtimestamp(path.stat().st_mtime, tz=timezone.utc)
        session_date = mtime.date().isoformat()

        try:
            import pypdfium2 as pdfium  # type: ignore[import-not-found]

            pages = self._parse_with_pypdfium(path, pdfium, mtime, session_date)
        except ImportError:
            warnings.append(
                "pypdfium2 kurulu değil; görsel render için pip install studysync[pdf]"
            )
            pages = self._parse_stdlib_fallback(path, mtime, session_date)
        except Exception as exc:  # pragma: no cover - defensive fallback
            warnings.append(f"pypdfium2 okuma hatası, stdlib fallback uygulandı: {exc}")
            pages = self._parse_stdlib_fallback(path, mtime, session_date)

        notebook_id = hashlib.sha256(path.name.encode("utf-8")).hexdigest()[:16]
        return ParsedNotebook(
            notebook_id=notebook_id,
            title=path.stem,
            source_path=str(path),
            source_format="pdf",
            pages=pages,
            parse_warnings=warnings,
        )

    @staticmethod
    def _parse_with_pypdfium(
        path: Path,
        pdfium: object,
        mtime: datetime,
        session_date: str,
    ) -> list[ParsedPage]:
        from PIL import Image

        doc = pdfium.PdfDocument(str(path))  # type: ignore[attr-defined]
        pages: list[ParsedPage] = []
        try:
            for idx in range(len(doc)):
                pdf_page = doc[idx]
                textpage = pdf_page.get_textpage()
                text = textpage.get_text_range().strip()

                width, height = pdf_page.get_size()
                max_dim = max(width, height, 1.0)
                scale = min(2.0, 1568.0 / max_dim)
                bitmap = pdf_page.render(scale=scale)
                pil_image: Image.Image = bitmap.to_pil()
                if max(pil_image.size) > 1568:
                    pil_image.thumbnail((1568, 1568))
                buf = io.BytesIO()
                pil_image.convert("RGB").save(buf, format="JPEG", quality=82)
                img_b64 = base64.b64encode(buf.getvalue()).decode("ascii")

                page = ParsedPage(
                    page_id=f"{path.stem}-p{idx + 1}",
                    page_index=idx + 1,
                    last_updated=mtime,
                    session_date=session_date,
                    text_content=text,
                    image_bytes_b64=img_b64,
                )
                page.content_hash = compute_page_hash(page)
                pages.append(page)
        finally:
            doc.close()
        return pages

    @staticmethod
    def _parse_stdlib_fallback(
        path: Path,
        mtime: datetime,
        session_date: str,
    ) -> list[ParsedPage]:
        raw_bytes = path.read_bytes()
        page_count = max(1, len(_PDF_PAGE_RE.findall(raw_bytes)))
        text_fragments = _extract_stdlib_pdf_text(raw_bytes)
        combined_text = "\n".join(text_fragments)
        digest = hashlib.sha256(raw_bytes).hexdigest()

        pages: list[ParsedPage] = []
        for idx in range(page_count):
            page_text = combined_text if idx == 0 else ""
            page = ParsedPage(
                page_id=f"{path.stem}-p{idx + 1}",
                page_index=idx + 1,
                last_updated=mtime,
                session_date=session_date,
                text_content=page_text,
                template_hash=digest[:16],
            )
            page.content_hash = compute_page_hash(page)
            pages.append(page)
        return pages


class GoodnotesParser(BaseNoteParser):
    """Goodnotes (.goodnotes) arşivini okur; gömülü PDF yoksa graceful fallback uygular."""

    supported_extensions = (".goodnotes",)

    def parse(
        self,
        file_path: Path,
        color_rules: list[ColorHueRule] | None = None,
    ) -> ParsedNotebook:
        path = Path(file_path)
        if not path.exists():
            raise FileNotFoundError(f"Goodnotes dosyası bulunamadı: {path}")

        warnings: list[str] = []
        mtime = datetime.fromtimestamp(path.stat().st_mtime, tz=timezone.utc)
        session_date = mtime.date().isoformat()
        notebook_id = hashlib.sha256(path.name.encode("utf-8")).hexdigest()[:16]

        if not zipfile.is_zipfile(path):
            warnings.append(
                "Goodnotes dosyası ZIP formatında değil; PDF olarak dışa aktarıp tekrar deneyin."
            )
            fallback_page = ParsedPage(
                page_id=f"{path.stem}-p1",
                page_index=1,
                last_updated=mtime,
                session_date=session_date,
                template_hash=hashlib.sha256(path.read_bytes()).hexdigest()[:16],
            )
            fallback_page.content_hash = compute_page_hash(fallback_page)
            return ParsedNotebook(
                notebook_id=notebook_id,
                title=path.stem,
                source_path=str(path),
                source_format="goodnotes",
                pages=[fallback_page],
                parse_warnings=warnings,
            )

        with zipfile.ZipFile(path, "r") as zf:
            names = zf.namelist()
            pdf_entries = sorted(n for n in names if n.lower().endswith(".pdf"))

            if pdf_entries:
                pdf_parser = GenericPdfParser()
                all_pages: list[ParsedPage] = []
                with tempfile.TemporaryDirectory() as tmpdir:
                    for idx, pdf_name in enumerate(pdf_entries):
                        tmp_pdf = Path(tmpdir) / f"embedded_{idx}.pdf"
                        tmp_pdf.write_bytes(zf.read(pdf_name))
                        parsed_pdf = pdf_parser.parse(tmp_pdf, color_rules=color_rules)
                        warnings.extend(parsed_pdf.parse_warnings)
                        for p in parsed_pdf.pages:
                            p.page_index = len(all_pages) + 1
                            p.page_id = f"{Path(pdf_name).stem}-p{p.page_index}"
                            p.content_hash = compute_page_hash(p)
                            all_pages.append(p)
                return ParsedNotebook(
                    notebook_id=notebook_id,
                    title=path.stem,
                    source_path=str(path),
                    source_format="goodnotes",
                    pages=all_pages,
                    parse_warnings=warnings,
                )

            # Gömülü PDF yoksa Goodnotes proprietary not/index içeriğinden güvenli fallback
            warnings.append(
                "Gömülü PDF bulunamadı; Goodnotes özel şeması için PDF/görsel dışa aktarım önerilir (graceful fallback)."
            )
            extracted_texts: list[str] = []
            for name in sorted(names):
                lower = name.lower()
                if lower.endswith((".txt", ".md", ".json")):
                    try:
                        raw_str = zf.read(name).decode("utf-8", errors="ignore")
                        if lower.endswith(".json"):
                            parsed_json = json.loads(raw_str)
                            extracted_texts.append(
                                json.dumps(parsed_json, ensure_ascii=False)
                            )
                        else:
                            extracted_texts.append(raw_str.strip())
                    except Exception:
                        continue

            note_entries = [
                n for n in names if not n.endswith("/") and ("notes/" in n.lower() or "index" in n.lower())
            ]
            archive_digest = hashlib.sha256("|".join(sorted(names)).encode()).hexdigest()
            page = ParsedPage(
                page_id=f"{path.stem}-fallback-p1",
                page_index=1,
                last_updated=mtime,
                session_date=session_date,
                text_content="\n".join(t for t in extracted_texts if t),
                template_hash=archive_digest[:16],
            )
            page.content_hash = compute_page_hash(page)
            if note_entries and not page.text_content:
                page.text_content = f"Goodnotes arşiv öğeleri: {', '.join(note_entries[:5])}"
                page.content_hash = compute_page_hash(page)

            return ParsedNotebook(
                notebook_id=notebook_id,
                title=path.stem,
                source_path=str(path),
                source_format="goodnotes",
                pages=[page],
                parse_warnings=warnings,
            )

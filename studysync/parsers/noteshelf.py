"""Noteshelf (.nsa) ZIP/Plist/SQLite ayrıştırıcısı."""

from __future__ import annotations

import hashlib
import json
import plistlib
import re
import sqlite3
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from studysync.config import ColorHueRule
from studysync.models import (
    BoundingBox,
    ParsedNotebook,
    ParsedPage,
    SemanticAnnotation,
    SemanticRole,
)
from studysync.parsers.base import (
    BaseNoteParser,
    classify_stroke_color,
    cluster_annotations,
    compute_page_hash,
)

_ANNOTATION_TABLES = ("annotation", "annotations", "zannotation", "strokes", "stroke")
_CGRECT_RE = re.compile(
    r"\{\{\s*([-+]?\d*\.?\d+)\s*,\s*([-+]?\d*\.?\d+)\s*\}\s*,\s*\{\s*([-+]?\d*\.?\d+)\s*,\s*([-+]?\d*\.?\d+)\s*\}\}"
)


def _parse_datetime(raw: Any) -> datetime | None:
    if raw is None:
        return None
    if isinstance(raw, datetime):
        return raw if raw.tzinfo else raw.replace(tzinfo=timezone.utc)
    if isinstance(raw, (int, float)):
        ts = float(raw)
        if ts > 1e12:
            ts /= 1000.0
        try:
            return datetime.fromtimestamp(ts, tz=timezone.utc)
        except (OverflowError, OSError, ValueError):
            return None
    if isinstance(raw, str):
        text = raw.strip()
        if not text:
            return None
        if text.endswith("Z"):
            text = text[:-1] + "+00:00"
        try:
            dt = datetime.fromisoformat(text)
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


def _extract_recognition_strings(obj: Any, parent_key: str = "") -> list[str]:
    """RecognitionInfo plist yapısından tanınmış el yazısı metinlerini çıkarır."""
    results: list[str] = []
    text_keys = {
        "text",
        "recognizedtext",
        "recognitiontext",
        "string",
        "content",
        "value",
        "lines",
        "words",
        "items",
        "candidates",
    }
    if isinstance(obj, str):
        stripped = obj.strip()
        if stripped and (not parent_key or parent_key.lower() in text_keys):
            results.append(stripped)
    elif isinstance(obj, list):
        for elem in obj:
            results.extend(_extract_recognition_strings(elem, parent_key))
    elif isinstance(obj, dict):
        for key, val in obj.items():
            key_str = str(key)
            if isinstance(val, str):
                if key_str.lower() in text_keys and val.strip():
                    results.append(val.strip())
            elif isinstance(val, (list, dict)):
                results.extend(_extract_recognition_strings(val, key_str))
    return results


def _parse_bounds_field(raw: Any) -> BoundingBox | None:
    if raw is None:
        return None
    if isinstance(raw, (bytes, bytearray)):
        raw = raw.decode("utf-8", errors="ignore")
    if isinstance(raw, str):
        cg_match = _CGRECT_RE.search(raw)
        if cg_match:
            x, y, w, h = (float(g) for g in cg_match.groups())
            return BoundingBox(min_x=x, min_y=y, max_x=x + max(w, 0.0), max_y=y + max(h, 0.0))
        try:
            raw = json.loads(raw)
        except json.JSONDecodeError:
            return None
    if isinstance(raw, list) and len(raw) == 4:
        x, y, w, h = (float(v) for v in raw)
        return BoundingBox(min_x=x, min_y=y, max_x=x + max(w, 0.0), max_y=y + max(h, 0.0))
    if isinstance(raw, dict):
        lower = {str(k).lower(): v for k, v in raw.items()}
        if {"minx", "miny", "maxx", "maxy"} <= lower.keys():
            return BoundingBox(
                min_x=float(lower["minx"]),
                min_y=float(lower["miny"]),
                max_x=float(lower["maxx"]),
                max_y=float(lower["maxy"]),
            )
        if {"x", "y", "width", "height"} <= lower.keys():
            x, y = float(lower["x"]), float(lower["y"])
            return BoundingBox(
                min_x=x,
                min_y=y,
                max_x=x + max(float(lower["width"]), 0.0),
                max_y=y + max(float(lower["height"]), 0.0),
            )
    return None


class NoteshelfParser(BaseNoteParser):
    """Noteshelf `.nsa` paketlerini (Document.plist, Templates, RecognitionInfo, Annotations) ayrıştırır."""

    supported_extensions = (".nsa",)

    def parse(
        self,
        file_path: Path,
        color_rules: list[ColorHueRule] | None = None,
    ) -> ParsedNotebook:
        path = Path(file_path)
        if not path.exists():
            raise FileNotFoundError(f"Not dosyası bulunamadı: {path}")

        warnings: list[str] = []
        with zipfile.ZipFile(path, "r") as zf:
            names = zf.namelist()
            name_by_lower = {name.lower(): name for name in names}

            doc_plist_name = self._find_entry(names, "document.plist")
            doc_data: dict[str, Any] = {}
            if doc_plist_name:
                try:
                    loaded = plistlib.loads(zf.read(doc_plist_name))
                    if isinstance(loaded, dict):
                        doc_data = loaded
                except Exception as exc:  # pragma: no cover - defensive
                    warnings.append(f"Document.plist okunamadı: {exc}")
            else:
                warnings.append("Document.plist arşiv içinde bulunamadı; Annotations taranacak.")

            template_hashes = self._collect_template_hashes(zf, names)
            default_template_hash = (
                hashlib.sha256("|".join(sorted(template_hashes.values())).encode()).hexdigest()
                if template_hashes
                else ""
            )

            raw_pages = doc_data.get("pages") or doc_data.get("Pages") or []
            if not raw_pages:
                raw_pages = self._discover_pages_from_annotations(names)

            pages: list[ParsedPage] = []
            for idx, entry in enumerate(raw_pages):
                if isinstance(entry, str):
                    page_meta: dict[str, Any] = {"uuid": entry}
                elif isinstance(entry, dict):
                    page_meta = entry
                else:
                    continue

                page_id = str(
                    page_meta.get("uuid")
                    or page_meta.get("id")
                    or page_meta.get("pageId")
                    or f"page-{idx + 1}"
                )
                last_updated = _parse_datetime(
                    page_meta.get("lastUpdated")
                    or page_meta.get("modifiedDate")
                    or page_meta.get("updatedAt")
                )
                explicit_session = page_meta.get("sessionDate") or page_meta.get("session_date")
                session_date = (
                    str(explicit_session)
                    if explicit_session
                    else (last_updated.date().isoformat() if last_updated else None)
                )

                template_name = str(
                    page_meta.get("template") or page_meta.get("templateName") or ""
                ).lower()
                template_hash = template_hashes.get(template_name, default_template_hash)

                rec_text = self._read_recognition_text(zf, names, page_id, warnings)
                annotations = self._read_annotations(
                    zf, name_by_lower, names, page_id, color_rules, warnings
                )

                page = ParsedPage(
                    page_id=page_id,
                    page_index=idx + 1,
                    last_updated=last_updated,
                    session_date=session_date,
                    text_content=rec_text,
                    template_hash=template_hash,
                    annotations=annotations,
                )
                page.content_hash = compute_page_hash(page)
                pages.append(page)

        notebook_id = str(
            doc_data.get("uuid")
            or doc_data.get("id")
            or hashlib.sha256(path.stem.encode("utf-8")).hexdigest()[:16]
        )
        title = str(
            doc_data.get("title") or doc_data.get("name") or path.stem
        )
        course_name = doc_data.get("courseName") or doc_data.get("course")

        return ParsedNotebook(
            notebook_id=notebook_id,
            title=title,
            source_path=str(path),
            source_format="noteshelf",
            course_name=str(course_name) if course_name else None,
            pages=pages,
            parse_warnings=warnings,
        )

    @staticmethod
    def _find_entry(names: list[str], target_filename: str) -> str | None:
        target_lower = target_filename.lower()
        for name in names:
            if name.lower() == target_lower or name.lower().endswith(f"/{target_lower}"):
                return name
        return None

    @staticmethod
    def _collect_template_hashes(zf: zipfile.ZipFile, names: list[str]) -> dict[str, str]:
        hashes: dict[str, str] = {}
        for name in names:
            lower = name.lower()
            if (lower.startswith("templates/") or "/templates/" in lower) and not name.endswith("/"):
                digest = hashlib.sha256(zf.read(name)).hexdigest()
                basename = Path(name).name.lower()
                hashes[basename] = digest
                hashes[Path(name).stem.lower()] = digest
        return hashes

    @staticmethod
    def _discover_pages_from_annotations(names: list[str]) -> list[dict[str, str]]:
        discovered: list[dict[str, str]] = []
        for name in sorted(names):
            lower = name.lower()
            if (lower.startswith("annotations/") or "/annotations/" in lower) and not name.endswith("/"):
                stem = Path(name).stem
                if stem:
                    discovered.append({"uuid": stem})
        return discovered

    @staticmethod
    def _read_recognition_text(
        zf: zipfile.ZipFile,
        names: list[str],
        page_id: str,
        warnings: list[str],
    ) -> str:
        candidates = (
            f"recognitioninfo_{page_id}.plist",
            f"recognitioninfo_{page_id}.xml",
        )
        matched: str | None = None
        for name in names:
            base = Path(name).name.lower()
            if base in candidates or (
                "recognitioninfo" in base and page_id.lower() in base
            ):
                matched = name
                break
        if not matched:
            return ""
        try:
            data = plistlib.loads(zf.read(matched))
            strings = _extract_recognition_strings(data)
            # Sırayı koruyarak tekrarları temizle
            seen: set[str] = set()
            unique: list[str] = []
            for s in strings:
                if s not in seen:
                    seen.add(s)
                    unique.append(s)
            return "\n".join(unique)
        except Exception as exc:
            warnings.append(f"{matched} okunamadı: {exc}")
            return ""

    def _read_annotations(
        self,
        zf: zipfile.ZipFile,
        name_by_lower: dict[str, str],
        names: list[str],
        page_id: str,
        color_rules: list[ColorHueRule] | None,
        warnings: list[str],
    ) -> list[SemanticAnnotation]:
        candidates = [
            f"annotations/{page_id}".lower(),
            f"annotations/{page_id}.sqlite".lower(),
            f"annotations/{page_id}.db".lower(),
        ]
        matched_entry: str | None = None
        for cand in candidates:
            if cand in name_by_lower:
                matched_entry = name_by_lower[cand]
                break
        if matched_entry is None:
            for name in names:
                lower = name.lower()
                if "/annotations/" in lower and Path(lower).stem == page_id.lower():
                    matched_entry = name
                    break
        if matched_entry is None:
            return []

        raw_bytes = zf.read(matched_entry)
        if not raw_bytes:
            return []

        with tempfile.TemporaryDirectory() as tmpdir:
            db_file = Path(tmpdir) / "annotations.sqlite"
            db_file.write_bytes(raw_bytes)
            try:
                conn = sqlite3.connect(f"file:{db_file}?mode=ro", uri=True)
            except sqlite3.OperationalError:
                conn = sqlite3.connect(str(db_file))
            conn.row_factory = sqlite3.Row
            try:
                return self._extract_annotations_from_sqlite(conn, color_rules)
            except sqlite3.DatabaseError as exc:
                warnings.append(f"{matched_entry} SQLite hatası: {exc}")
                return []
            finally:
                conn.close()

    @staticmethod
    def _extract_annotations_from_sqlite(
        conn: sqlite3.Connection,
        color_rules: list[ColorHueRule] | None,
    ) -> list[SemanticAnnotation]:
        tables = [
            row[0]
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        ]
        if not tables:
            return []

        lower_to_actual = {t.lower(): t for t in tables}
        target_table: str | None = None
        for preferred in _ANNOTATION_TABLES:
            if preferred in lower_to_actual:
                target_table = lower_to_actual[preferred]
                break
        if target_table is None:
            target_table = tables[0]

        cols_info = conn.execute(f'PRAGMA table_info("{target_table}")').fetchall()
        col_names = {str(r[1]).lower(): str(r[1]) for r in cols_info}

        color_col = next(
            (
                col_names[c]
                for c in ("strokecolor", "stroke_color", "color", "zcolor", "argb")
                if c in col_names
            ),
            None,
        )
        if color_col is None:
            return []

        rows = conn.execute(f'SELECT * FROM "{target_table}"').fetchall()
        raw_annotations: list[SemanticAnnotation] = []

        for row in rows:
            row_dict = {str(k).lower(): row[k] for k in row.keys()}
            color_val = row_dict.get(color_col.lower())
            if color_val is None:
                continue
            try:
                color_int = int(color_val)
            except (TypeError, ValueError):
                continue

            role, hue_deg, sat, val = classify_stroke_color(color_int, color_rules)
            if role == SemanticRole.NORMAL:
                continue

            bbox = _extract_row_bbox(row_dict)
            text_hint_raw = (
                row_dict.get("texthint")
                or row_dict.get("text_hint")
                or row_dict.get("text")
                or row_dict.get("label")
                or row_dict.get("note")
            )
            ts = _parse_datetime(
                row_dict.get("lastupdated")
                or row_dict.get("last_updated")
                or row_dict.get("timestamp")
                or row_dict.get("createdat")
                or row_dict.get("updated_at")
            )

            raw_annotations.append(
                SemanticAnnotation(
                    role=role,
                    color_argb=color_int & 0xFFFFFFFF,
                    hue_deg=hue_deg,
                    saturation=sat,
                    value=val,
                    bbox=bbox,
                    stroke_count=1,
                    text_hint=str(text_hint_raw).strip() if text_hint_raw else None,
                    timestamp=ts,
                )
            )

        return cluster_annotations(raw_annotations)


def _extract_row_bbox(row_dict: dict[str, Any]) -> BoundingBox:
    if {"minx", "miny", "maxx", "maxy"} <= row_dict.keys() and all(
        row_dict[k] is not None for k in ("minx", "miny", "maxx", "maxy")
    ):
        return BoundingBox(
            min_x=float(row_dict["minx"]),
            min_y=float(row_dict["miny"]),
            max_x=float(row_dict["maxx"]),
            max_y=float(row_dict["maxy"]),
        )
    if {"min_x", "min_y", "max_x", "max_y"} <= row_dict.keys() and all(
        row_dict[k] is not None for k in ("min_x", "min_y", "max_x", "max_y")
    ):
        return BoundingBox(
            min_x=float(row_dict["min_x"]),
            min_y=float(row_dict["min_y"]),
            max_x=float(row_dict["max_x"]),
            max_y=float(row_dict["max_y"]),
        )
    if {"x", "y", "width", "height"} <= row_dict.keys() and all(
        row_dict[k] is not None for k in ("x", "y", "width", "height")
    ):
        x = float(row_dict["x"])
        y = float(row_dict["y"])
        return BoundingBox(
            min_x=x,
            min_y=y,
            max_x=x + max(float(row_dict["width"]), 0.0),
            max_y=y + max(float(row_dict["height"]), 0.0),
        )
    parsed_bounds = _parse_bounds_field(row_dict.get("bounds"))
    if parsed_bounds is not None:
        return parsed_bounds
    return BoundingBox(min_x=0.0, min_y=0.0, max_x=0.0, max_y=0.0)

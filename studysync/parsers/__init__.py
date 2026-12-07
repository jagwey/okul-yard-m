"""Ayrıştırıcı kayıt defteri ve tek giriş noktası."""

from __future__ import annotations

from pathlib import Path

from studysync.config import ColorHueRule
from studysync.models import ParsedNotebook
from studysync.parsers.base import BaseNoteParser
from studysync.parsers.noteshelf import NoteshelfParser
from studysync.parsers.pdf import GenericPdfParser, GoodnotesParser


class ParserRegistry:
    """Dosya uzantısına göre uygun BaseNoteParser örneğini seçer."""

    def __init__(self) -> None:
        self._parsers: dict[str, BaseNoteParser] = {}
        self.register(NoteshelfParser())
        self.register(GenericPdfParser())
        self.register(GoodnotesParser())

    def register(self, parser: BaseNoteParser) -> None:
        for ext in parser.supported_extensions:
            self._parsers[ext.lower()] = parser

    def get_parser(self, file_path: Path) -> BaseNoteParser:
        ext = file_path.suffix.lower()
        parser = self._parsers.get(ext)
        if parser is None:
            supported = ", ".join(sorted(self._parsers.keys()))
            raise ValueError(
                f"Desteklenmeyen dosya uzantısı '{ext}'. Desteklenenler: {supported}"
            )
        return parser


_DEFAULT_REGISTRY = ParserRegistry()


def parse_note_file(
    file_path: str | Path,
    color_rules: list[ColorHueRule] | None = None,
    course_name: str | None = None,
) -> ParsedNotebook:
    """Verilen not dosyasını (.nsa, .pdf, .goodnotes) uygun ayrıştırıcı ile okur."""
    path = Path(file_path)
    parser = _DEFAULT_REGISTRY.get_parser(path)
    notebook = parser.parse(path, color_rules=color_rules)
    if course_name:
        notebook.course_name = course_name
    return notebook


__all__ = [
    "BaseNoteParser",
    "GenericPdfParser",
    "GoodnotesParser",
    "NoteshelfParser",
    "ParserRegistry",
    "parse_note_file",
]

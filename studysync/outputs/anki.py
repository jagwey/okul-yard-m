"""Anki Desktop / AnkiDroid doğrudan içe aktarım uyumlu TSV üreticisi."""

from __future__ import annotations

from pathlib import Path

from studysync.models import ActiveRecallCard


def _sanitize_anki_field(text: str) -> str:
    return (
        text.replace("\t", " ")
        .replace("\r\n", "<br>")
        .replace("\n", "<br>")
        .strip()
    )


def format_anki_tsv(cards: list[ActiveRecallCard]) -> str:
    """Active Recall kartlarını Anki `#separator:tab` formatına çevirir."""
    lines = [
        "#separator:tab",
        "#html:true",
        "#tags column:3",
    ]
    for card in cards:
        front = _sanitize_anki_field(card.front)
        back_text = card.back
        if card.exam_trap_warning:
            back_text = f"{back_text}<br><b>⚠️ Sınav Tuzağı:</b> {card.exam_trap_warning}"
        back = _sanitize_anki_field(back_text)
        tags = " ".join(t.strip().replace(" ", "_") for t in card.tags if t.strip())
        lines.append(f"{front}\t{back}\t{tags}")
    return "\n".join(lines) + "\n"


def export_anki_tsv(
    cards: list[ActiveRecallCard],
    output_path: Path | str,
) -> Path:
    """Kartları `.tsv` dosyası olarak diske yazar."""
    path = Path(output_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(format_anki_tsv(cards), encoding="utf-8")
    return path

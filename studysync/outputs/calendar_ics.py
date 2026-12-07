"""RFC 5545 `.ics` takvim ve 3 gün / 1 gün kala VALARM hatırlatma üreticisi."""

from __future__ import annotations

import hashlib
from datetime import datetime, timedelta, timezone
from pathlib import Path

from studysync.models import LmsDeadline


def _escape_ics(text: str) -> str:
    return (
        text.replace("\\", "\\\\")
        .replace(";", r"\;")
        .replace(",", r"\,")
        .replace("\r\n", r"\n")
        .replace("\n", r"\n")
    )


def _fmt_utc(dt: datetime) -> str:
    utc_dt = dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    return utc_dt.strftime("%Y%m%dT%H%M%SZ")


def format_deadlines_ics(deadlines: list[LmsDeadline]) -> str:
    """Teslim tarihlerini 3 gün ve 1 gün önce alarmlı RFC 5545 iCalendar metnine çevirir."""
    now_stamp = _fmt_utc(datetime.now(timezone.utc))
    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//StudySync//Academic Assistant//TR",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
    ]

    for dl in deadlines:
        start = dl.due_at
        end = start + timedelta(hours=1)
        uid_seed = f"{dl.course}|{dl.title}|{start.isoformat()}"
        uid = f"{hashlib.sha256(uid_seed.encode('utf-8')).hexdigest()[:16]}@studysync.local"
        summary = f"[{dl.kind.upper()}] {dl.title}"
        if dl.course:
            summary = f"{dl.course}: {summary}"

        lines.extend(
            [
                "BEGIN:VEVENT",
                f"UID:{uid}",
                f"DTSTAMP:{now_stamp}",
                f"DTSTART:{_fmt_utc(start)}",
                f"DTEND:{_fmt_utc(end)}",
                f"SUMMARY:{_escape_ics(summary)}",
                f"DESCRIPTION:{_escape_ics(f'StudySync LMS Takibi ({dl.kind})')}",
            ]
        )
        if dl.url:
            lines.append(f"URL:{dl.url}")

        for trigger, desc in (
            ("-P3D", "3 gün kala StudySync hatırlatması"),
            ("-P1D", "1 gün kala StudySync son teslim uyarısı"),
        ):
            lines.extend(
                [
                    "BEGIN:VALARM",
                    "ACTION:DISPLAY",
                    f"TRIGGER:{trigger}",
                    f"DESCRIPTION:{_escape_ics(desc)}",
                    "END:VALARM",
                ]
            )
        lines.append("END:VEVENT")

    lines.append("END:VCALENDAR")
    return "\r\n".join(lines) + "\r\n"


def export_deadlines_ics(
    deadlines: list[LmsDeadline],
    output_path: Path | str,
) -> Path:
    """Teslim tarihlerini `.ics` takvim dosyası olarak kaydeder."""
    path = Path(output_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(format_deadlines_ics(deadlines), encoding="utf-8")
    return path

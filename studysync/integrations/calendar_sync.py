"""LMS teslim tarihlerini `.ics` ve isteğe bağlı `gcalendar` CLI ile senkronize etme."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path
from typing import Any, Callable

from studysync.models import LmsDeadline
from studysync.outputs.calendar_ics import export_deadlines_ics

GCalendarRunnerFn = Callable[[list[str]], tuple[int, str]]


def _default_gcalendar_runner(cmd: list[str]) -> tuple[int, str]:
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    return int(proc.returncode), (proc.stdout or proc.stderr or "").strip()


def sync_deadlines(
    deadlines: list[LmsDeadline],
    ics_output_path: Path | str,
    gcalendar_runner: GCalendarRunnerFn | None = None,
    use_gcalendar_cli: bool = False,
) -> dict[str, Any]:
    """Teslim tarihlerini `.ics` olarak yazar; istenirse `gcalendar` CLI ile ekler."""
    ics_path = export_deadlines_ics(deadlines, ics_output_path)
    gcal_synced = 0
    gcal_errors: list[str] = []

    if gcalendar_runner is not None or (use_gcalendar_cli and shutil.which("gcalendar")):
        runner = gcalendar_runner or _default_gcalendar_runner
        for dl in deadlines:
            start_iso = dl.due_at.isoformat()
            summary = f"[{dl.kind.upper()}] {dl.title}"
            if dl.course:
                summary = f"{dl.course}: {summary}"
            cmd = [
                "gcalendar",
                "events",
                "create",
                "--summary",
                summary,
                "--start",
                start_iso,
            ]
            code, msg = runner(cmd)
            if code == 0:
                gcal_synced += 1
            else:
                gcal_errors.append(msg or f"exit={code}")

    return {
        "ics_path": str(ics_path),
        "ics_count": len(deadlines),
        "gcalendar_synced": gcal_synced,
        "gcalendar_errors": gcal_errors,
    }

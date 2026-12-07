"""Ders programı tabanlı akıllı tetikleme (.json ve .ics VEVENT desteği)."""

from __future__ import annotations

import json
import re
from datetime import datetime
from pathlib import Path

from pydantic import BaseModel, Field

from studysync.models import ScheduleDecision, ScheduleSlot

_ICS_DAY_MAP: dict[str, int] = {
    "MO": 0,
    "TU": 1,
    "WE": 2,
    "TH": 3,
    "FR": 4,
    "SA": 5,
    "SU": 6,
}


class CourseSchedule(BaseModel):
    """Haftalık ders programı ve çalışma penceresi ayarları."""

    slots: list[ScheduleSlot] = Field(default_factory=list)
    run_window_start: str = "17:30"
    run_window_end: str = "18:30"


def load_schedule_json(path: Path | str) -> CourseSchedule:
    """JSON ders programı dosyasını yükler."""
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    if isinstance(raw, list):
        return CourseSchedule(slots=[ScheduleSlot.model_validate(item) for item in raw])
    return CourseSchedule.model_validate(raw)


def _parse_ics_dt(raw: str) -> datetime | None:
    cleaned = raw.strip().rstrip("Z")
    for fmt in ("%Y%m%dT%H%M%S", "%Y%m%d"):
        try:
            return datetime.strptime(cleaned, fmt)
        except ValueError:
            continue
    return None


def parse_schedule_ics(ics_text: str) -> CourseSchedule:
    """Standart `.ics` takviminden (VEVENT / SUMMARY / DTSTART / RRULE:BYDAY) ders programı çıkarır."""
    slots: list[ScheduleSlot] = []
    in_event = False
    summary = ""
    dtstart_str = ""
    dtend_str = ""
    bydays: list[int] = []

    for raw_line in ics_text.splitlines():
        line = raw_line.strip()
        if line == "BEGIN:VEVENT":
            in_event = True
            summary = ""
            dtstart_str = ""
            dtend_str = ""
            bydays = []
            continue
        if line == "END:VEVENT":
            if in_event and summary:
                dt_start = _parse_ics_dt(dtstart_str) if dtstart_str else None
                dt_end = _parse_ics_dt(dtend_str) if dtend_str else None
                start_hhmm = dt_start.strftime("%H:%M") if dt_start else "09:00"
                end_hhmm = dt_end.strftime("%H:%M") if dt_end else "11:00"
                days = bydays if bydays else ([dt_start.weekday()] if dt_start else [0])
                for d in days:
                    slots.append(
                        ScheduleSlot(
                            day_of_week=d,
                            course_name=summary,
                            start_time=start_hhmm,
                            end_time=end_hhmm,
                        )
                    )
            in_event = False
            continue
        if not in_event:
            continue

        if line.startswith("SUMMARY:"):
            summary = line.split(":", 1)[1].strip()
        elif line.startswith("DTSTART"):
            dtstart_str = line.split(":", 1)[1].strip()
        elif line.startswith("DTEND"):
            dtend_str = line.split(":", 1)[1].strip()
        elif line.startswith("RRULE:"):
            m = re.search(r"BYDAY=([A-Z,]+)", line)
            if m:
                for token in m.group(1).split(","):
                    if token in _ICS_DAY_MAP:
                        bydays.append(_ICS_DAY_MAP[token])

    return CourseSchedule(slots=slots)


def evaluate_day(schedule: CourseSchedule, target_dt: datetime) -> ScheduleDecision:
    """Hedef günde ders olup olmadığını kontrol ederek otomatik çalıştırma kararı verir."""
    weekday = target_dt.weekday()
    date_str = target_dt.date().isoformat()
    todays_slots = [s for s in schedule.slots if s.day_of_week == weekday]

    unique_courses: list[str] = []
    for slot in sorted(todays_slots, key=lambda s: s.start_time):
        if slot.course_name not in unique_courses:
            unique_courses.append(slot.course_name)

    if not unique_courses:
        return ScheduleDecision(
            target_date=date_str,
            should_run=False,
            courses_today=[],
            recommended_run_time=schedule.run_window_start,
            reason=f"{date_str} tarihinde programda ders bulunmuyor; StudySync çalıştırılmadı.",
        )

    return ScheduleDecision(
        target_date=date_str,
        should_run=True,
        courses_today=unique_courses,
        recommended_run_time=schedule.run_window_start,
        reason=(
            f"{date_str} tarihinde {len(unique_courses)} ders bulundu "
            f"({', '.join(unique_courses)}). Önerilen pencere: "
            f"{schedule.run_window_start}–{schedule.run_window_end}."
        ),
    )

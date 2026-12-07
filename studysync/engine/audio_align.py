"""Ders sesi / SRT altyazısı ile el yazısı vuruş zaman damgalarını eşleştirme motoru."""

from __future__ import annotations

import re
from datetime import datetime, timezone

from studysync.models import (
    AlignedPageAudio,
    AudioAlignmentResult,
    ExamCue,
    ParsedNotebook,
    TranscriptSegment,
)

_SRT_TIME_RE = re.compile(
    r"(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})"
)

_EXAM_CUE_PATTERNS: tuple[str, ...] = (
    "sınavda çıkar",
    "sinavda cikar",
    "vizede kesin",
    "vizede çıkar",
    "vizede sorarım",
    "finalde çıkar",
    "finalde sorarım",
    "kesin sorarım",
    "buna dikkat",
    "ispatından sorumlusunuz",
    "ödeviniz",
    "exam",
)


def _srt_ts_to_sec(h: str, m: str, s: str, ms: str) -> float:
    return int(h) * 3600.0 + int(m) * 60.0 + int(s) + int(ms) / 1000.0


def parse_srt(srt_text: str) -> list[TranscriptSegment]:
    """Standart `.srt` transkriptini zaman damgalı segment listesine çevirir."""
    blocks = re.split(r"\r?\n\s*\r?\n", srt_text.strip())
    segments: list[TranscriptSegment] = []

    for block in blocks:
        lines = [line.strip() for line in block.splitlines() if line.strip()]
        if not lines:
            continue
        time_idx = -1
        match = None
        for idx, line in enumerate(lines):
            match = _SRT_TIME_RE.search(line)
            if match:
                time_idx = idx
                break
        if match is None or time_idx == -1:
            continue

        start_sec = _srt_ts_to_sec(*match.groups()[:4])
        end_sec = _srt_ts_to_sec(*match.groups()[4:])
        text = " ".join(lines[time_idx + 1 :]).strip()
        if text:
            segments.append(
                TranscriptSegment(start_sec=start_sec, end_sec=end_sec, text=text)
            )
    return segments


def detect_exam_cues(
    segments: list[TranscriptSegment],
    page_index: int,
) -> list[ExamCue]:
    """Konuşma parçalarında hocanın sınav/vize/ödev vurgularını yakalar."""
    cues: list[ExamCue] = []
    for seg in segments:
        lower = seg.text.lower()
        for phrase in _EXAM_CUE_PATTERNS:
            if phrase in lower:
                cues.append(
                    ExamCue(
                        page_index=page_index,
                        timestamp_sec=seg.start_sec,
                        matched_phrase=phrase,
                        excerpt=seg.text,
                    )
                )
                break
    return cues


class AudioStrokeAligner:
    """Sayfa ve vuruş zaman damgalarını ders ses kaydındaki segmentlerle eşleştirir."""

    @staticmethod
    def align(
        notebook: ParsedNotebook,
        segments: list[TranscriptSegment],
        lecture_start: datetime,
    ) -> AudioAlignmentResult:
        ref_start = (
            lecture_start
            if lecture_start.tzinfo
            else lecture_start.replace(tzinfo=timezone.utc)
        )

        # Her sayfanın göreceli zamanını çıkar (annotation timestamp öncelikli, yoksa last_updated)
        timed_pages: list[tuple[int, str, float]] = []
        for page in sorted(notebook.pages, key=lambda p: p.page_index):
            ann_times = [
                (
                    ann.timestamp
                    if ann.timestamp.tzinfo
                    else ann.timestamp.replace(tzinfo=timezone.utc)
                )
                for ann in page.annotations
                if ann.timestamp is not None
            ]
            page_dt = None
            if ann_times:
                page_dt = min(ann_times)
            elif page.last_updated is not None:
                page_dt = (
                    page.last_updated
                    if page.last_updated.tzinfo
                    else page.last_updated.replace(tzinfo=timezone.utc)
                )

            if page_dt is not None:
                offset = max(0.0, (page_dt - ref_start).total_seconds())
                timed_pages.append((page.page_index, page.page_id, offset))

        if not timed_pages:
            return AudioAlignmentResult(
                notebook_id=notebook.notebook_id,
                aligned_pages=[
                    AlignedPageAudio(page_index=p.page_index, page_id=p.page_id)
                    for p in notebook.pages
                ],
                all_exam_cues=[],
                unmatched_segments=list(segments),
            )

        # Sayfa pencereleri oluştur: i. sayfanın sonu bir sonraki sayfanın başlangıcıdır
        windows: list[tuple[int, str, float, float]] = []
        for idx, (page_index, page_id, offset) in enumerate(timed_pages):
            win_start = 0.0 if idx == 0 else offset
            win_end = (
                timed_pages[idx + 1][2]
                if idx + 1 < len(timed_pages)
                else float("inf")
            )
            windows.append((page_index, page_id, win_start, win_end))

        page_buckets: dict[int, list[TranscriptSegment]] = {
            w[0]: [] for w in windows
        }
        unmatched: list[TranscriptSegment] = []

        for seg in segments:
            mid = (seg.start_sec + seg.end_sec) / 2.0
            placed = False
            for page_index, _, win_start, win_end in windows:
                if win_start <= mid < win_end:
                    page_buckets[page_index].append(seg)
                    placed = True
                    break
            if not placed:
                unmatched.append(seg)

        aligned_pages: list[AlignedPageAudio] = []
        all_cues: list[ExamCue] = []
        for page_index, page_id, _, _ in windows:
            segs = page_buckets[page_index]
            cues = detect_exam_cues(segs, page_index=page_index)
            all_cues.extend(cues)
            aligned_pages.append(
                AlignedPageAudio(
                    page_index=page_index,
                    page_id=page_id,
                    segments=segs,
                    exam_cues=cues,
                )
            )

        return AudioAlignmentResult(
            notebook_id=notebook.notebook_id,
            aligned_pages=aligned_pages,
            all_exam_cues=all_cues,
            unmatched_segments=unmatched,
        )

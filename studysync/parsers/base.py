"""Evrensel not ayrıştırıcı tabanı, HSV renk sınıflandırması ve bounding-box kümeleme."""

from __future__ import annotations

import colorsys
import hashlib
import json
from abc import ABC, abstractmethod
from pathlib import Path

from studysync.config import ColorHueRule, DEFAULT_COLOR_RULES
from studysync.models import (
    ParsedNotebook,
    ParsedPage,
    SemanticAnnotation,
    SemanticRole,
)


def argb_to_rgba(color_int: int) -> tuple[int, int, int, int]:
    """32-bit işaretli/işaretsiz ARGB tamsayısını (r, g, b, a) 0..255 demetine çevirir.

    SQLite veya iOS/Android katmanından negatif işaretli 32-bit int geldiğinde
    (ör. -16711936 == 0xFF00FF00) bit maskesiyle güvenli biçimde çözümler.
    """
    unsigned = int(color_int) & 0xFFFFFFFF
    a = (unsigned >> 24) & 0xFF
    r = (unsigned >> 16) & 0xFF
    g = (unsigned >> 8) & 0xFF
    b = unsigned & 0xFF
    return r, g, b, a


def argb_to_hsv(color_int: int) -> tuple[float, float, float, int]:
    """32-bit ARGB rengini (hue_deg [0..360], saturation [0..1], value [0..1], alpha [0..255]) döndürür."""
    r, g, b, a = argb_to_rgba(color_int)
    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    return round(h * 360.0, 2), round(s, 4), round(v, 4), a


def classify_stroke_color(
    color_int: int,
    rules: list[ColorHueRule] | None = None,
) -> tuple[SemanticRole, float, float, float]:
    """Vuruş rengini HSV renk uzayında anlamsal role sınıflandırır.

    Siyah, beyaz, gri (düşük doygunluk) ve neredeyse şeffaf vuruşlar hem açık hem
    koyu kağıt temalarında güvenle SemanticRole.NORMAL olarak sınıflandırılır.
    """
    active_rules = rules if rules is not None else DEFAULT_COLOR_RULES
    hue_deg, sat, val, alpha = argb_to_hsv(color_int)

    if alpha < 25:
        return SemanticRole.NORMAL, hue_deg, sat, val

    for rule in active_rules:
        if sat < rule.min_saturation or val < rule.min_value:
            continue
        for low, high in rule.hue_ranges:
            if low <= hue_deg <= high:
                return rule.role, hue_deg, sat, val

    return SemanticRole.NORMAL, hue_deg, sat, val


def cluster_annotations(
    raw_annotations: list[SemanticAnnotation],
    margin: float = 24.0,
) -> list[SemanticAnnotation]:
    """Aynı anlamsal role sahip ve komşu/kesişen vuruşları mantıksal bloklarda birleştirir."""
    if not raw_annotations:
        return []

    clusters: list[SemanticAnnotation] = []
    for item in raw_annotations:
        merged_indices: list[int] = []
        for idx, existing in enumerate(clusters):
            if existing.role == item.role and existing.bbox.overlaps_or_near(
                item.bbox, margin=margin
            ):
                merged_indices.append(idx)

        if not merged_indices:
            clusters.append(item.model_copy(deep=True))
            continue

        # Zincirleme komşuluk varsa eşleşen tüm kümeleri tek bir kümede birleştir
        combined_bbox = item.bbox
        total_strokes = item.stroke_count
        hints: list[str] = [item.text_hint] if item.text_hint else []
        latest_ts = item.timestamp
        base = clusters[merged_indices[0]]

        for idx in merged_indices:
            cluster = clusters[idx]
            combined_bbox = combined_bbox.union(cluster.bbox)
            total_strokes += cluster.stroke_count
            if cluster.text_hint and cluster.text_hint not in hints:
                hints.append(cluster.text_hint)
            if cluster.timestamp and (latest_ts is None or cluster.timestamp > latest_ts):
                latest_ts = cluster.timestamp

        merged = SemanticAnnotation(
            role=base.role,
            color_argb=base.color_argb,
            hue_deg=base.hue_deg,
            saturation=base.saturation,
            value=base.value,
            bbox=combined_bbox,
            stroke_count=total_strokes,
            text_hint="; ".join(hints) if hints else None,
            timestamp=latest_ts,
        )
        for idx in sorted(merged_indices, reverse=True):
            clusters.pop(idx)
        clusters.append(merged)

    clusters.sort(key=lambda ann: (ann.bbox.min_y, ann.bbox.min_x, ann.role.value))
    return clusters


def compute_page_hash(page: ParsedPage) -> str:
    """Sayfanın metni, şablonu, anlamsal anotasyonları ve görselinden deterministik SHA-256 üretir."""
    image_digest = (
        hashlib.sha256(page.image_bytes_b64.encode("utf-8")).hexdigest()
        if page.image_bytes_b64
        else ""
    )
    payload = {
        "page_id": page.page_id,
        "text_content": page.text_content.strip(),
        "template_hash": page.template_hash,
        "last_updated": page.last_updated.isoformat() if page.last_updated else None,
        "image_digest": image_digest,
        "annotations": [
            {
                "role": ann.role.value,
                "color_argb": ann.color_argb & 0xFFFFFFFF,
                "stroke_count": ann.stroke_count,
                "bbox": [
                    round(ann.bbox.min_x, 2),
                    round(ann.bbox.min_y, 2),
                    round(ann.bbox.max_x, 2),
                    round(ann.bbox.max_y, 2),
                ],
                "text_hint": ann.text_hint,
            }
            for ann in sorted(
                page.annotations,
                key=lambda a: (a.role.value, a.bbox.min_y, a.bbox.min_x),
            )
        ],
    }
    encoded = json.dumps(payload, sort_keys=True, ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


class BaseNoteParser(ABC):
    """Tüm not formatı ayrıştırıcılarının uyguladığı soyut temel sınıf."""

    supported_extensions: tuple[str, ...] = ()

    @abstractmethod
    def parse(
        self,
        file_path: Path,
        color_rules: list[ColorHueRule] | None = None,
    ) -> ParsedNotebook:
        """Verilen dosyayı okuyup ParsedNotebook döndürür."""

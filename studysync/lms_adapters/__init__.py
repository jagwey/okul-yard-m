"""LMS adaptör fabrikası ve dışa aktarımlar."""

from __future__ import annotations

from studysync.lms_adapters.base import (
    BaseLmsAdapter,
    HttpGetFn,
    LmsAuthExpiredError,
    list_bundled_universities,
    load_university_config,
)
from studysync.lms_adapters.generic import GenericWebAdapter
from studysync.lms_adapters.moodle import CanvasAdapter, MoodleAdapter
from studysync.lms_adapters.sakai import SakaiAdapter
from studysync.models import LmsConfig


def create_lms_adapter(
    config: LmsConfig,
    http_get: HttpGetFn | None = None,
) -> BaseLmsAdapter:
    """LmsConfig.adapter alanına göre uygun adaptör sınıfını örnekler."""
    adapters: dict[str, type[BaseLmsAdapter]] = {
        "sakai": SakaiAdapter,
        "moodle": MoodleAdapter,
        "canvas": CanvasAdapter,
        "generic": GenericWebAdapter,
    }
    adapter_cls = adapters.get(config.adapter)
    if adapter_cls is None:
        raise ValueError(f"Desteklenmeyen LMS adaptörü: {config.adapter}")
    return adapter_cls(config=config, http_get=http_get)


__all__ = [
    "BaseLmsAdapter",
    "CanvasAdapter",
    "GenericWebAdapter",
    "LmsAuthExpiredError",
    "MoodleAdapter",
    "SakaiAdapter",
    "create_lms_adapter",
    "list_bundled_universities",
    "load_university_config",
]

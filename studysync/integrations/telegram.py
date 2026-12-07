"""Telegram Bot API bildirim gönderici (stdlib urllib + multipart ek dosya desteği)."""

from __future__ import annotations

import json
import mimetypes
import urllib.error
import urllib.request
import uuid
from pathlib import Path
from typing import Any, Callable

from studysync.models import StudyBundle, TelegramDeliveryResult

TelegramTransportFn = Callable[[str, bytes, dict[str, str]], dict[str, Any]]


def _default_telegram_transport(
    url: str,
    body: bytes,
    headers: dict[str, str],
) -> dict[str, Any]:
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30.0) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        raw = err.read().decode("utf-8", errors="replace") if err.fp else ""
        raise RuntimeError(f"Telegram API hatası (HTTP {err.code}): {raw}") from err


def _build_multipart(
    fields: dict[str, str],
    file_field: str,
    file_path: Path,
) -> tuple[bytes, str]:
    boundary = f"----StudySyncTg{uuid.uuid4().hex}"
    chunks: list[bytes] = []
    for k, v in fields.items():
        chunks.append(
            (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="{k}"\r\n\r\n'
                f"{v}\r\n"
            ).encode("utf-8")
        )
    mime_type, _ = mimetypes.guess_type(str(file_path))
    content_type = mime_type or "application/octet-stream"
    chunks.append(
        (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="{file_field}"; filename="{file_path.name}"\r\n'
            f"Content-Type: {content_type}\r\n\r\n"
        ).encode("utf-8")
    )
    chunks.append(file_path.read_bytes())
    chunks.append(f"\r\n--{boundary}--\r\n".encode("utf-8"))
    return b"".join(chunks), f"multipart/form-data; boundary={boundary}"


class TelegramNotifier:
    """StudySync özetini ve PDF/Markdown/Anki eklerini Telegram'a gönderir."""

    def __init__(
        self,
        bot_token: str,
        chat_id: str,
        transport: TelegramTransportFn | None = None,
    ) -> None:
        self.bot_token = bot_token
        self.chat_id = chat_id
        self._transport = transport or _default_telegram_transport

    @staticmethod
    def format_briefing_message(bundle: StudyBundle) -> str:
        lines: list[str] = [f"📚 *StudySync Günlük Özeti — {bundle.course_name}*", ""]

        if bundle.feynman_summary:
            lines.append("🎯 *Feynman Özeti:*")
            for idx, item in enumerate(bundle.feynman_summary[:3], start=1):
                lines.append(f"{idx}. {item}")
            lines.append("")

        hw_total = len(bundle.socratic_homeworks)
        hw_verified = sum(
            1
            for hw in bundle.socratic_homeworks
            if hw.verification is not None and hw.verification.verified
        )
        lines.append(
            f"🟢 *Yeşil Ödevler:* {hw_total} adet (Doğrulanan: {hw_verified}/{hw_total})"
        )
        if bundle.board_error_flags:
            lines.append(f"⚠️ *Tahta Hatası Uyarısı:* {len(bundle.board_error_flags)} nokta")
        if bundle.active_recall_cards:
            lines.append(f"🧠 *Active Recall Kartları:* {len(bundle.active_recall_cards)} kart")

        if bundle.deadlines:
            lines.append("")
            lines.append("🗓️ *Yaklaşan Teslim/Sınavlar:*")
            for dl in bundle.deadlines[:5]:
                lines.append(f"- [{dl.kind.upper()}] {dl.title} ({dl.due_at.strftime('%d.%m.%Y')})")

        if bundle.notebooklm_url:
            lines.append("")
            lines.append(f"📓 Gemini Notebook: {bundle.notebooklm_url}")

        return "\n".join(lines).strip()

    def send_study_bundle(
        self,
        bundle: StudyBundle,
        attachments: list[Path] | None = None,
    ) -> TelegramDeliveryResult:
        base_url = f"https://api.telegram.org/bot{self.bot_token}"
        msg_text = self.format_briefing_message(bundle)

        msg_payload = json.dumps(
            {
                "chat_id": self.chat_id,
                "text": msg_text,
                "parse_mode": "Markdown",
            },
            ensure_ascii=False,
        ).encode("utf-8")
        resp = self._transport(
            f"{base_url}/sendMessage",
            msg_payload,
            {"Content-Type": "application/json"},
        )
        if not resp.get("ok", False):
            return TelegramDeliveryResult(
                ok=False,
                chat_id=self.chat_id,
                messages_sent=0,
                attachments_sent=0,
                detail=str(resp),
            )

        sent_files = 0
        for file_path in attachments or []:
            path = Path(file_path)
            if not path.exists():
                continue
            body_bytes, content_type = _build_multipart(
                fields={"chat_id": self.chat_id},
                file_field="document",
                file_path=path,
            )
            doc_resp = self._transport(
                f"{base_url}/sendDocument",
                body_bytes,
                {"Content-Type": content_type},
            )
            if doc_resp.get("ok", False):
                sent_files += 1

        return TelegramDeliveryResult(
            ok=True,
            chat_id=self.chat_id,
            messages_sent=1,
            attachments_sent=sent_files,
            detail="Telegram bildirimi başarıyla gönderildi.",
        )

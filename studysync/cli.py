"""StudySync komut satırı arayüzü (Click)."""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

import click

from studysync.ai.notebooklm import GeminiNotebookClient
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.config import StudySyncConfig
from studysync.engine.audio_align import AudioStrokeAligner, parse_srt
from studysync.engine.diff import DiffEngine
from studysync.engine.exam_engine import ExamEngine
from studysync.engine.pipeline import StudySyncPipeline
from studysync.engine.syllabus import SyllabusTracker
from studysync.integrations.schedule import (
    evaluate_day,
    load_schedule_json,
    parse_schedule_ics,
)
from studysync.integrations.telegram import TelegramNotifier
from studysync.lms_adapters import list_bundled_universities
from studysync.models import (
    LmsSnapshot,
    MockExam,
    SemanticRole,
    StudentAnswer,
    StudyBundle,
    SyllabusTopic,
)
from studysync.outputs.audio_briefing import AudioBriefingGenerator
from studysync.parsers import parse_note_file


@click.group(help="StudySync — Evrensel Öğrenci Not, LMS & Gemini/NotebookLM Asistanı")
def cli() -> None:
    pass


@cli.command("parse")
@click.argument("file_path", type=click.Path(exists=True, path_type=Path))
@click.option("--course", default=None, help="İsteğe bağlı ders adı")
def cmd_parse(file_path: Path, course: str | None) -> None:
    """Not dosyasını (.nsa, .pdf, .goodnotes) ayrıştırır ve renk kodlu görevleri özetler."""
    nb = parse_note_file(file_path, course_name=course)
    click.echo(f"Defter: {nb.title} ({nb.source_format}) | Sayfa sayısı: {len(nb.pages)}")
    if nb.parse_warnings:
        for warn in nb.parse_warnings:
            click.echo(f"Uyarı: {warn}", err=True)

    counts: dict[str, int] = {r.value: 0 for r in SemanticRole}
    for page in nb.pages:
        for ann in page.annotations:
            counts[ann.role.value] = counts.get(ann.role.value, 0) + 1
        click.echo(
            f"  Sayfa {page.page_index} [{page.page_id}] "
            f"tarih={page.session_date or '-'} "
            f"anotasyon={len(page.annotations)} "
            f"hash={page.content_hash[:10]}"
        )
    click.echo(
        "Renk Özeti -> "
        f"Yeşil(Ödev)={counts[SemanticRole.HOMEWORK_TASK.value]}, "
        f"Kırmızı(Anlaşılmayan)={counts[SemanticRole.CONFUSED_EXPLAIN.value]}, "
        f"Sarı(Sınav)={counts[SemanticRole.EXAM_IMPORTANT.value]}, "
        f"Mavi(Formül)={counts[SemanticRole.FORMULA_THEOREM.value]}"
    )


@cli.command("diff")
@click.argument("file_path", type=click.Path(exists=True, path_type=Path))
@click.option("--db", default=".studysync/state.db", help="Diff SQLite veritabanı yolu")
@click.option("--commit", is_flag=True, help="Önizleme sonrası yeni hash durumunu kaydet")
def cmd_diff(file_path: Path, db: str, commit: bool) -> None:
    """Değişen + Kayan İkili sayfalarını ve token tasarruf yüzdesini hesaplar."""
    nb = parse_note_file(file_path)
    engine = DiffEngine(Path(db))
    result = engine.preview_diff(nb)
    click.echo(
        f"Defter: {nb.title} | Toplam: {result.total_pages} | "
        f"Değişen: {len(result.changed_pages)} | "
        f"Kayan İkili Bağlamı: {len(result.context_pages)} | "
        f"Seçilen: {len(result.selected_pages)} | "
        f"Tasarruf: %{result.savings_percent}"
    )
    for sel in result.selected_pages:
        click.echo(f"  - Sayfa {sel.page.page_index} ({sel.reason})")
    if commit:
        engine.commit(nb)
        click.echo("Checkpoint veritabanına kaydedildi.")


@cli.command("pack")
@click.argument("file_path", type=click.Path(exists=True, path_type=Path))
@click.option("--course", required=False, default=None, help="Ders adı")
@click.option("--out", "out_dir", default="studysync_out", help="Çıktı klasörü")
@click.option("--db", default=".studysync/state.db", help="Diff SQLite veritabanı yolu")
def cmd_pack(file_path: Path, course: str | None, out_dir: str, db: str) -> None:
    """API anahtarı olmadan Ücretsiz Öğrenci Gemini / NotebookLM için paket üretir."""
    cfg = StudySyncConfig(state_db_path=Path(db))
    pipeline = StudySyncPipeline(cfg)
    res = pipeline.run(
        file_path=file_path,
        output_dir=out_dir,
        course_name=course,
        mode="student_pack",
    )
    click.echo(f"Öğrenci Gemini/NotebookLM paketi hazır ({len(res.diff.selected_pages)} sayfa seçildi):")
    for key, path_str in res.generated_files.items():
        click.echo(f"  - {key}: {path_str}")


@cli.command("ingest")
@click.argument("response_file", type=click.Path(exists=True, path_type=Path))
@click.option("--course", required=True, help="Ders adı")
@click.option("--out", "out_dir", default="studysync_out", help="Çıktı klasörü")
@click.option("--notebook-url", default=None, help="İsteğe bağlı Gemini Notebook linki")
@click.option("--no-socratic", is_flag=True, help="Sokratik ipucu gizlemeyi kapat")
def cmd_ingest(
    response_file: Path,
    course: str,
    out_dir: str,
    notebook_url: str | None,
    no_socratic: bool,
) -> None:
    """Gemini veya NotebookLM'den alınan yanıtı Markdown + Cheat Sheet + Anki'ye dönüştürür."""
    raw_text = response_file.read_text(encoding="utf-8")
    bundle = StudentGeminiPackProvider.ingest_response(raw_text, course_name=course)
    if notebook_url:
        bundle.notebooklm_url = notebook_url
    files = StudySyncPipeline.write_bundle_outputs(
        bundle, Path(out_dir), socratic=not no_socratic
    )
    click.echo(f"StudySync çıktıları oluşturuldu ({course}):")
    for key, path_str in files.items():
        click.echo(f"  - {key}: {path_str}")


@cli.command("notebook-push")
@click.argument("file_path", type=click.Path(exists=True, path_type=Path))
@click.option("--course", required=False, default=None, help="Ders / Notebook adı")
@click.option("--out", "out_dir", default="studysync_out", help="Çıktı klasörü")
@click.option("--db", default=".studysync/state.db", help="Diff SQLite veritabanı yolu")
@click.option("--token", envvar="GEMINI_NOTEBOOK_TOKEN", default=None, help="OAuth2 Bearer token")
@click.option("--project", envvar="GOOGLE_CLOUD_PROJECT", default=None, help="GCP Project ID")
def cmd_notebook_push(
    file_path: Path,
    course: str | None,
    out_dir: str,
    db: str,
    token: str | None,
    project: str | None,
) -> None:
    """Resmi Gemini Notebook API (`notebook.googleapis.com/v1`) ile ders notlarını yükler."""
    if not token:
        raise click.ClickException(
            "GEMINI_NOTEBOOK_TOKEN veya --token gerekli (OAuth 2.0 `https://www.googleapis.com/auth/notebook`)."
        )
    cfg = StudySyncConfig(
        state_db_path=Path(db),
        gemini_notebook_token=token,
        google_cloud_project=project,
    )
    client = GeminiNotebookClient(access_token=token, project_id=project)
    res = StudySyncPipeline(cfg).run(
        file_path=file_path,
        output_dir=out_dir,
        course_name=course,
        mode="notebooklm",
        notebook_client=client,
    )
    assert res.notebook_sync is not None
    click.echo(f"Gemini Notebook hazır: {res.notebook_sync.notebook_url}")
    for key, path_str in res.generated_files.items():
        click.echo(f"  - {key}: {path_str}")


@cli.command("run")
@click.argument("file_path", type=click.Path(exists=True, path_type=Path))
@click.option(
    "--provider",
    type=click.Choice(["gemini", "ollama", "pack"], case_sensitive=False),
    default="pack",
    help="AI çalışma modu",
)
@click.option("--course", default=None, help="Ders adı")
@click.option("--out", "out_dir", default="studysync_out", help="Çıktı klasörü")
@click.option("--db", default=".studysync/state.db", help="Diff SQLite veritabanı yolu")
@click.option("--no-socratic", is_flag=True, help="Sokratik ipuçlarını kapat")
def cmd_run(
    file_path: Path,
    provider: str,
    course: str | None,
    out_dir: str,
    db: str,
    no_socratic: bool,
) -> None:
    """Uçtan uca StudySync hattını çalıştırır."""
    cfg = StudySyncConfig(state_db_path=Path(db))
    mode_map = {
        "gemini": "gemini_api",
        "ollama": "ollama",
        "pack": "student_pack",
    }
    res = StudySyncPipeline(cfg).run(
        file_path=file_path,
        output_dir=out_dir,
        course_name=course,
        mode=mode_map[provider.lower()],  # type: ignore[arg-type]
        socratic_mode=not no_socratic,
    )
    click.echo(
        f"Tamamlandı ({provider}) | Seçilen sayfa: {len(res.diff.selected_pages)} "
        f"(Tasarruf: %{res.diff.savings_percent})"
    )
    for key, path_str in res.generated_files.items():
        click.echo(f"  - {key}: {path_str}")


@cli.command("exam-gen")
@click.argument("bundle_json", type=click.Path(exists=True, path_type=Path))
@click.option(
    "--type",
    "exam_type",
    type=click.Choice(["midterm", "final", "quiz"], case_sensitive=False),
    default="midterm",
    help="Sınav türü",
)
@click.option("--out", "out_file", default="mock_exam.json", type=click.Path(path_type=Path))
def cmd_exam_gen(bundle_json: Path, exam_type: str, out_file: Path) -> None:
    """StudyBundle JSON'dan kişiselleştirilmiş Vize/Final deneme sınavı üretir."""
    bundle = StudyBundle.model_validate_json(bundle_json.read_text(encoding="utf-8"))
    exam = ExamEngine.generate_mock_exam(
        bundle=bundle, exam_type=exam_type.lower()  # type: ignore[arg-type]
    )
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(exam.model_dump_json(indent=2), encoding="utf-8")
    click.echo(
        f"Deneme sınavı hazır ({exam.exam_type}, {len(exam.questions)} soru, "
        f"{exam.total_points} puan): {out_file}"
    )


@cli.command("exam-grade")
@click.argument("exam_json", type=click.Path(exists=True, path_type=Path))
@click.argument("answers_json", type=click.Path(exists=True, path_type=Path))
def cmd_exam_grade(exam_json: Path, answers_json: Path) -> None:
    """Deneme sınavı cevaplarını rubrik ve MathVerifier ile notlandırır."""
    exam = MockExam.model_validate_json(exam_json.read_text(encoding="utf-8"))
    raw_answers = json.loads(answers_json.read_text(encoding="utf-8"))
    answers = [StudentAnswer.model_validate(item) for item in raw_answers]
    report = ExamEngine.grade_submission(exam, answers)
    click.echo(
        f"Sınav Sonucu ({report.course_name}): "
        f"{report.total_earned}/{report.total_possible} (%{report.percentage})"
    )
    for item in report.items:
        click.echo(
            f"  - {item.question_id}: {item.earned_points}/{item.max_points} "
            f"[{item.error_category}] {item.feedback}"
        )


@cli.command("align-audio")
@click.argument("nsa_file", type=click.Path(exists=True, path_type=Path))
@click.argument("srt_file", type=click.Path(exists=True, path_type=Path))
@click.option("--start", "lecture_start_str", required=True, help="Ders başlangıç zamanı (ISO 8601)")
def cmd_align_audio(nsa_file: Path, srt_file: Path, lecture_start_str: str) -> None:
    """Ders ses transkriptini (.srt) not sayfalarının zaman damgalarıyla eşleştirir."""
    nb = parse_note_file(nsa_file)
    segments = parse_srt(srt_file.read_text(encoding="utf-8"))
    dt_str = lecture_start_str.strip().replace("Z", "+00:00")
    lecture_start = datetime.fromisoformat(dt_str)
    if lecture_start.tzinfo is None:
        lecture_start = lecture_start.replace(tzinfo=timezone.utc)
    result = AudioStrokeAligner.align(nb, segments, lecture_start=lecture_start)
    click.echo(
        f"Ses Eşleştirme: {len(result.aligned_pages)} sayfa işlendi, "
        f"{len(result.all_exam_cues)} sınav ipucu yakalandı."
    )
    for cue in result.all_exam_cues:
        click.echo(f"  - Sayfa {cue.page_index} ({cue.timestamp_sec:.1f}s): {cue.excerpt}")


@cli.command("syllabus-check")
@click.argument("nsa_file", type=click.Path(exists=True, path_type=Path))
@click.argument("syllabus_json", type=click.Path(exists=True, path_type=Path))
@click.option("--lms", "lms_json", default=None, type=click.Path(exists=True, path_type=Path))
def cmd_syllabus_check(
    nsa_file: Path, syllabus_json: Path, lms_json: Path | None
) -> None:
    """İzlence haftalarını defter notları ve LMS materyalleriyle karşılaştırır."""
    nb = parse_note_file(nsa_file)
    raw = json.loads(syllabus_json.read_text(encoding="utf-8"))
    if isinstance(raw, dict):
        course_name = str(raw.get("course_name") or nb.title)
        raw_topics = raw.get("topics") or []
    else:
        course_name = nb.title
        raw_topics = raw
    topics = [SyllabusTopic.model_validate(t) for t in raw_topics]
    lms_snap = (
        LmsSnapshot.model_validate_json(lms_json.read_text(encoding="utf-8"))
        if lms_json
        else None
    )
    report = SyllabusTracker.analyze_gaps(course_name, topics, nb, lms=lms_snap)
    click.echo(
        f"İzlence Raporu ({report.course_name}) | "
        f"İşlenen: {report.covered_weeks} | Eksik: {report.missing_weeks}"
    )
    for gap in report.gaps:
        click.echo(f"  - Hafta {gap.week} ({gap.topic}): {gap.recommendation}")


@cli.command("podcast")
@click.argument("bundle_json", type=click.Path(exists=True, path_type=Path))
@click.option("--out", "out_dir", default="studysync_out", help="Çıktı klasörü")
def cmd_podcast(bundle_json: Path, out_dir: str) -> None:
    """3 dakikalık Türkçe sesli özet (podcast) senaryosunu üretir."""
    bundle = StudyBundle.model_validate_json(bundle_json.read_text(encoding="utf-8"))
    info = AudioBriefingGenerator.generate(bundle, Path(out_dir))
    click.echo(
        f"Podcast senaryosu hazır ({info['estimated_minutes']} dk, "
        f"{info['word_count']} kelime): {info['script_path']}"
    )


@cli.command("schedule-check")
@click.argument("schedule_file", type=click.Path(exists=True, path_type=Path))
@click.option("--date", "date_str", default=None, help="Kontrol tarihi (YYYY-MM-DD)")
def cmd_schedule_check(schedule_file: Path, date_str: str | None) -> None:
    """Hedef günde ders olup olmadığını kontrol edip otomatik çalışma kararı verir."""
    if schedule_file.suffix.lower() == ".ics":
        schedule = parse_schedule_ics(schedule_file.read_text(encoding="utf-8"))
    else:
        schedule = load_schedule_json(schedule_file)
    target_dt = (
        datetime.fromisoformat(f"{date_str}T17:30:00+00:00")
        if date_str
        else datetime.now(timezone.utc)
    )
    decision = evaluate_day(schedule, target_dt)
    click.echo(
        f"Karar ({decision.target_date}): should_run={decision.should_run} | "
        f"{decision.reason}"
    )


@cli.command("notify-telegram")
@click.argument("bundle_json", type=click.Path(exists=True, path_type=Path))
@click.option("--token", envvar="TELEGRAM_BOT_TOKEN", required=True, help="Telegram Bot Token")
@click.option("--chat-id", envvar="TELEGRAM_CHAT_ID", required=True, help="Hedef Chat ID")
@click.option("--attach", multiple=True, type=click.Path(exists=True, path_type=Path))
def cmd_notify_telegram(
    bundle_json: Path,
    token: str,
    chat_id: str,
    attach: tuple[Path, ...],
) -> None:
    """StudyBundle özetini ve ek dosyaları Telegram botuna gönderir."""
    bundle = StudyBundle.model_validate_json(bundle_json.read_text(encoding="utf-8"))
    res = TelegramNotifier(bot_token=token, chat_id=chat_id).send_study_bundle(
        bundle, attachments=list(attach)
    )
    if not res.ok:
        raise click.ClickException(f"Telegram gönderimi başarısız: {res.detail}")
    click.echo(f"Telegram gönderildi (mesaj={res.messages_sent}, ek={res.attachments_sent}).")


@cli.command("universities")
def cmd_universities() -> None:
    """Hazır üniversite LMS şablonlarını listeler."""
    configs = list_bundled_universities()
    if not configs:
        click.echo("Kayıtlı üniversite yapılandırması bulunamadı.")
        return
    for cfg in configs:
        click.echo(
            f"{cfg.university_id}: {cfg.university_name} "
            f"[{cfg.adapter}] -> {cfg.base_url}"
        )


@cli.command("serve")
@click.option("--host", default="127.0.0.1", help="Dinlenecek adres")
@click.option("--port", default=8000, type=int, help="Port numarası")
def cmd_serve(host: str, port: int) -> None:
    """Stateless FastAPI sunucusunu ve Web Dashboard'u başlatır."""
    import uvicorn

    uvicorn.run("studysync.api.app:app", host=host, port=port, reload=False)


@cli.command("mcp")
@click.option("--workspace-dir", default=None, help="Özel çalışma alanı klasörü (varsayılan ~/.studysync)")
def cmd_mcp(workspace_dir: str | None) -> None:
    """Antigravity / IDE istemcileri için stdio JSON-RPC 2.0 MCP sunucusunu başlatır."""
    from studysync.mcp_server import run_stdio_server
    from studysync.storage.workspace_store import WorkspaceStore

    store = WorkspaceStore(workspace_dir) if workspace_dir else WorkspaceStore()
    run_stdio_server(store)


@cli.command("mcp-config")
def cmd_mcp_config() -> None:
    """Antigravity / Claude Desktop için hazır mcpServers JSON yapılandırmasını yazdırır."""
    from studysync.mcp_server import generate_mcp_client_config

    click.echo(json.dumps(generate_mcp_client_config(), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    cli()

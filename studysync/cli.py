"""StudySync komut satırı arayüzü (Click)."""

from __future__ import annotations

from pathlib import Path

import click

from studysync.ai.notebooklm import GeminiNotebookClient
from studysync.ai.student_pack import StudentGeminiPackProvider
from studysync.config import StudySyncConfig
from studysync.engine.diff import DiffEngine
from studysync.engine.pipeline import StudySyncPipeline
from studysync.lms_adapters import list_bundled_universities
from studysync.models import SemanticRole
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
    """Stateless FastAPI sunucusunu başlatır."""
    import uvicorn

    uvicorn.run("studysync.api.app:app", host=host, port=port, reload=False)


if __name__ == "__main__":
    cli()

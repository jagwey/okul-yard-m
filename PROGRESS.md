# PROGRESS — StudySync (okul-yard-m)

## Durum (2026-12-08)
- Güncel yayınlanan sürüm: **v1.2.3 (`1.2.3+6`)** — Android tablet (`R52Y90MGTJX`) üzerinde uçtan uca canlı doğrulandı.
- CI & Release: `StudySync CI` + `Build StudySync Tablet APK` (kalıcı release keystore ile imzalı, GitHub Release `v1.2.3`).

## Bitenler
- Phase 3: ders sesi eşleştirme, izlence takibi, sınav motoru, podcast, web dashboard, TR LMS kayıt defteri.
- Android tablet APK (Editorial Paper UI), Kotlin parser, APK CI, otomatik Release.
- v1.2.0 – v1.2.3 arası düzeltilen ve tablette canlı doğrulanan yetenekler:
  - `WorkManager` (`AutomationWorker.kt`) + `proguard-rules.pro` (`v1.2.1` AGP 9 / R8 `WorkDatabase_Impl` ve worker sınıf koruma düzeltmesi).
  - `defaultDartIoHttpExecutor` (`v1.2.2` – `v1.2.3`): `utf8.encode(body)` + `req.contentLength = bodyBytes.length` ile chunked/framing çakışması ve Türkçe karakter `Contains invalid characters` hatası giderildi; `DirectGeminiClient` içinde `TimeoutException` model yedekleme eklendi.
  - `WorkspaceFileLock` + `WidgetsBindingObserver` + `onWorkspaceUpdated` ile arka plan / ön plan veri ezilmesi ve çift çalışma engellendi.
  - `VaultCrypto.kt` (AES-256-GCM kasa) + `GoogleOAuthTokenManager` (`jagweyy@gmail.com` / `kage-513609` OAuth2 otomatik yenileme aktif).
  - `AutomationBootReceiver` + `SCHEDULE_EXACT_ALARM` (`window=0` kesin alarm) + Android 13+ runtime `POST_NOTIFICATIONS` + tıklanabilir bildirim.
  - Çakışmasız SAF cache adları, klasör-adı filtresi (`scanSafDirectoryEntries`), içerik hash değişiklik kontrolü ve Türkçe komut ayrıştırıcı (`Pazartesi günleri 8'de`, `Her gün HH:MM'de`) tablette canlı doğrulandı.
  - Canlı doğrulanan API'ler: Gemini 3.6/3.5 Flash (`Özetler`), Google NotebookLM v1 (`notebooks` + `text/markdown` kaynak yükleme + WebView), Google Drive API v3 (`Otomasyon`), SAF arka plan kesin alarm -> `AutomationWorker` -> Gemini özetleme + bildirim.

## Açık / doğrulanmamış
- Yok (tüm canlı tablet ve arka plan otomasyon testleri tamamlandı).

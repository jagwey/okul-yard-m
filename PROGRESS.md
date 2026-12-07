# PROGRESS — StudySync (okul-yard-m)

## Durum (2026-12-07)
- Hazırlanan sürüm: **v1.2.0 (`1.2.0+3`)** — Tam arka plan otomasyonu (`WorkManager`), kesin alarmlar (`SCHEDULE_EXACT_ALARM`), canlı Gemini 3.5/3.6 modelleri, OAuth otomatik yenileme, SAF klasör/çakışma düzeltmeleri ve kalıcı release imzalama.
- CI & Release: StudySync CI + Build StudySync Tablet APK (kalıcı keystore ile imzalı).

## Bitenler
- Phase 3: ders sesi eşleştirme, izlence takibi, sınav motoru, podcast, web dashboard, TR LMS kayıt defteri.
- Android tablet APK (Editorial Paper UI), Kotlin parser, APK CI, otomatik Release.
- v1.1.0 tablet testiyle tespit edilen 12 hata düzeltildi:
  - `WorkManager` (`AutomationWorker.kt`) ile uygulama kapalıyken bile SAF, özyinelemeli Google Drive streaming indirme, Gemini sentezleme ve NotebookLM yükleme.
  - `WorkspaceFileLock` + `WidgetsBindingObserver` + `onWorkspaceUpdated` ile arka plan / ön plan veri ezilmesi ve çift çalışma engellendi.
  - `VaultCrypto.kt` ile AES-256-GCM anahtar kasası ayrıştırıldı; `GoogleOAuthTokenManager` ile OAuth2 refresh token yenilemesi eklendi.
  - `AutomationBootReceiver` (`BOOT_COMPLETED`, `TIME_SET`, `TIMEZONE_CHANGED`, `MY_PACKAGE_REPLACED`, `SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED`) ve `exported="false"` güvenlik ayrımı.
  - Android 13+ runtime `POST_NOTIFICATIONS` izni ve tıklanabilir bildirim `PendingIntent`.
  - Çakışmasız SAF cache adları, klasör-adı filtresi (`scanSafDirectoryEntries`), içerik hash değişiklik kontrolü ve Türkçe komut ayrıştırıcı (`8'de`, `Akşam 9:30'da`, `gece 12`, `Cumaları`, genişletilmiş stop-words) düzeltmeleri.
  - Canlı doğrulanan `gemini-3.6-flash` → `gemini-3.5-flash` → `gemini-3.5-flash-lite` → `gemini-flash-lite-latest` model zinciri ve `x-goog-api-key` başlığı.
  - Kalıcı release imza anahtarı kurulumu (`1.2.0+3`).

## Açık / doğrulanmamış
- [ ] Tablet ekran kilidi açıldıktan sonra v1.2.0 uygulamasında Gemini API anahtarı + `jagweyy@gmail.com` OAuth otomatik yenileme kurulumu ve canlı UI/arka plan testinin tamamlanması.

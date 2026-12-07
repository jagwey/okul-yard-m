# StudySync Android Tablet İstemcisi (Sunucusuz Standalone APK)

StudySync'in PC veya arka uç sunucusu gerektirmeden doğrudan **Android Tablet** üzerinde çalışan, sıfır harici `pub.dev` bağımlılıklı Flutter + Kotlin uygulamasıdır.

## Öne Çıkan Özellikler (Tablet v1.0)

- **Editorial Academic Paper Tasarımı:** Warm Paper (`#F7F5F0`) / Warm Charcoal (`#141413`) okuma tuvali, Oxford Petrol (`#1F4E5F`) vurgu rengi, `>= 760dp` tabletlerde `NavigationRail` + Split-View okuma kolonu (`maxWidth: 740`) ve tekil 3px anlamsal sol kenar işaretçileri.
- **Sunucusuz Kotlin Ayrıştırıcı (`NoteParserEngine.kt`):** Noteshelf (`.nsa` Plist + SQLite + RecognitionInfo), PDF (`android.graphics.pdf.PdfRenderer`) ve Goodnotes dosyalarını cihaz içinde ayrıştırır; 4 renkli HSV kümeleme (`Ödev`, `Anlaşılmayan`, `Sınavda Çıkar`, `Formül`) ve SHA-256 sayfa özeti üretir.
- **Cihaz İçi Kalıcı Depo & Android Keystore:** Defterler, Kayan İkili Diff checkpoint'leri, çalışma paketleri, Active Recall flashcard ilerlemesi ve sınav geçmişi yerelde saklanır (`com.studysync/storage`). API anahtarları ve LMS çerezleri yalnız Android Keystore AES-256-GCM kasasında şifrelenir (`com.studysync/keystore`).
- **Doğrudan AI & NotebookLM Akışları:**
  - **Ücretsiz Google AI Studio (Gemini API):** `DirectGeminiClient` doğrudan `generativelanguage.googleapis.com` ile sentezler (`Flash -> Pro`).
  - **Google NotebookLM:** `DirectNotebookLmClient` resmi `notebook.googleapis.com/v1` API'siyle kaynak ekler ve In-App WebView (`Panoyu Aktar`) ile tek dokunuşta geri aktarım sağlar.
  - **API Anahtarsız Web + Panoyu Yapıştır:** Gemini/NotebookLM web çıktısını doğrudan yapıştırarak etkileşimli Sokratik okuyucuya ve Anki destesine dönüştürür (`LocalBundleParser`).
- **On-Device LMS & Deneme Sınavı:** 7 Türkiye üniversitesi ön tanımlı WebView girişi, `401` tek dokunuşta oturum kurtarma, işaretlenebilir teslim listesi ve saf Dart özyinelemeli matematik doğrulayıcılı (`LocalMathVerifier`) Vize/Final Stüdyosu.
- **Zamanlanmış Goodnotes / Not Otomasyonu (`AutomationScheduler.kt`):** Türkçe komutla (*"Her gün 21:00'de Goodnotes'tan Soyut notlarını al"*) belirlenen saat ve günlerde SAF klasöründen (alt klasörler dahil) veya Google Drive GoodNotes yedeğinden yalnızca seçili dersin notlarını otomatik toplar ve arka planda bildirir.
- **Çevrimdışı Türkçe Sesli Özet:** Android `TextToSpeech` (`tr-TR`) ile ders özetlerini sesli okur (`LocalTtsService`).

## APK İndirme veya Yerel Derleme

GitHub Actions (`.github/workflows/build-apk.yml`) her `main` push'unda `StudySync-Tablet-APK` yapıtını (`app-release.apk`) otomatik üretir. Yerelde test ve derleme için:

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

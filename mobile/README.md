# StudySync Mobil İstemcisi (Flutter + Android Native Köprü)

StudySync'in Zero-Trust ve On-Device mimarisini çalıştıran mobil uygulamasıdır (Android & iPadOS uyumlu).

## Mimari Özellikler

- **On-Device LMS Fetcher (`lib/services/on_device_lms_fetcher.dart`):** Okul LMS'i (CATS/Sakai, AKSİS, Moodle) isteklerini kullanıcının kendi cihaz IP'si ve WebView çerezleriyle doğrudan cihazdan atar. `401` / login yönlendirmesi yakalandığında tek dokunuşla WebView oturum yenileme penceresi açılır.
- **Android Keystore (`android/.../MainActivity.kt` & `lib/services/secure_vault.dart`):** LMS oturum çerezleri, OAuth token'ları ve BYOK Gemini anahtarları sunucuda değil, yalnızca cihazın donanım destekli AndroidKeyStore AES-GCM kasasında saklanır.
- **Android Share Target & SAF (`ACTION_SEND` & `ACTION_OPEN_DOCUMENT_TREE`):** Noteshelf (`.nsa`), Goodnotes ve Samsung Notes uygulamalarından *"Paylaş → StudySync"* ile doğrudan not alabilir veya yerel klasör seçebilir.
- **Offline-First Kuyruk (`lib/services/offline_queue.dart`):** Kampüste internet yokken alınan notları kuyruğa ekler ve bağlantı geldiğinde üssel geri çekilme (exponential backoff) ile senkronize eder.
- **Sokratik Okuyucu & Active Recall Flashcard (`lib/screens/study_reader_screen.dart`):** Yeşil ödevler için kademeli açılır ipuçları (`İpucu 1` → `İpucu 2` → `Tam Çözüm`), matematik doğrulama rozetleri, Tahta Hatası uyarıları ve dokunarak çevrilen bilgi kartları.
- **Sınav Stüdyosu (`lib/screens/exam_studio_screen.dart`):** Faz 3 vize/final karma deneme sınavı ve rubrikli puanlama sonucu + 3 dk sesli özet brifingi.

## Geliştirme ve Test

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
```

Android APK derlemesi için:

```bash
flutter build apk --release
```

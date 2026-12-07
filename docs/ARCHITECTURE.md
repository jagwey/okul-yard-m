# StudySync — Sistem Mimarisi ve Fazlar (Tamamlandı)

## 1. Genel Mimari: Zero-Trust + On-Device Fetcher + Stateless Çekirdek

StudySync, öğrenci verilerini ve okul LMS oturumlarını sunucu tarafında saklamayan **Zero-Trust** ve **On-Device Fetcher** yaklaşımıyla 3 ana katman ve 3 geliştirme fazı boyunca tasarlanıp tamamlanmıştır:

1. **Katman A — Mobil İstemci & On-Device Fetcher (`mobile/`):**
   - Üniversite LMS'lerinin çoğu (Sakai/CATS, AKSİS, Ninova, Moodle) oturum çerezlerini istemci IP adresine veya User-Agent'a bağlar ve bulut sunucu IP'lerini engeller. Bu nedenle LMS istekleri doğrudan cihaz üzerinde (`OnDeviceLmsFetcher` + Android `WebView CookieManager`) yapılır.
   - Çerezler, OAuth token'ları ve BYOK API anahtarları yalnızca cihazın donanım destekli güvenli alanında (`AndroidKeyStore` AES-256-GCM / `MethodChannelSecureVault`) tutulur.
   - Arka planda `401 Unauthorized` veya `/portal/login` (CAS/Shibboleth) yönlendirmesi alındığında, uygulama kullanıcıya tek dokunuşla oturum yenileme ekranı açar (`LmsSessionExpiredException`).
   - Kampüste internet yokken alınan notlar `OfflineSyncQueue` içinde üssel geri çekilme (exponential backoff) ile kuyruklanır; Android `ACTION_SEND` Share Target ve SAF klasör seçici ile notlar doğrudan toplanır.
2. **Katman B — Evrensel Parser, HSV Renk Motoru, Kayan İkili Diff & Faz 3 Motorları (`studysync/`):**
   - **Noteshelf (`.nsa`), PDF (`.pdf`) ve Goodnotes (`.goodnotes`)** ayrıştırıcıları; desteklenmeyen formatlarda otomatik görsel/PDF fallback sağlar.
   - **HSV Çoklu Anlamsal Renk Paleti:** SQLite'tan gelen işaretli 32-bit ARGB değerlerini (`color_int & 0xFFFFFFFF`) HSV uzayına çevirerek koyu/açık kağıt temalarından bağımsız biçimde sınıflandırır:
     - Yeşil (`80°–165°`): `HOMEWORK_TASK` (Sokratik ipucu + çözüm)
     - Kırmızı/Turuncu (`0°–28°`, `340°–360°`): `CONFUSED_EXPLAIN` (Feynman anlatımı)
     - Sarı (`35°–75°`): `EXAM_IMPORTANT` (Anki kartı + sınav tuzağı)
     - Mavi (`195°–255°`): `FORMULA_THEOREM` (Formül kağıdı / Cheat Sheet)
   - **Delta / Kayan İkili (Sliding Pair) Diff Motoru (`studysync/engine/diff.py`):** SHA-256 sayfa özetlerini tutar; yalnızca değişen sayfaları ve önceki ders oturumunun bağlam sayfalarını seçer. Yalnızca sentez tamamlandığında `commit()` ile checkpoint ilerletilir.
   - **SymPy / AST Matematik Doğrulama (`studysync/engine/verifier.py`):** LLM çıktısındaki ödev çözümleri mekanik olarak sembolik (`sympy`) veya güvenli AST sayısal örnekleme (`ast_numeric`) ile doğrulanır.
   - **Faz 3 Öğrenme Motorları:**
     - `studysync/engine/audio_align.py`: `.srt` ders ses kaydı zaman damgalarını el yazısı sayfa/vuruş zamanlarıyla eşleştirip sınav ipuçlarını yakalar.
     - `studysync/engine/syllabus.py`: Haftalık izlence ile defter notları/LMS slaytları arasındaki boşlukları tespit eder (`SyllabusTracker`, `SlideNoteMatcher`).
     - `studysync/engine/exam_engine.py`: Kırmızı/sarı/formül/çıkmış soru ağırlıklı deneme sınavı üretir ve rubrik + `MathVerifier` ile notlandırır.
3. **Katman C — Evrensel LMS Adaptörleri, Entegrasyonlar & AI/NotebookLM Köprüsü:**
   - `university_configs/tr/*.json` (7 Türkiye üniversitesi) topluluk şemalarıyla kod değiştirmeden çalışır (`SakaiAdapter`, `MoodleAdapter`, `CanvasAdapter`, `GenericWebAdapter`).
   - `studysync/integrations/`: Ders programı kontrolü (`schedule.py`), Telegram Bot bildirimi (`telegram.py`), Google Drive + `Archive/Silinecekler` döndürme (`drive_sync.py`), `.ics` + `gcalendar` takvim senkronizasyonu (`calendar_sync.py`).
   - `studysync/api/`: Stateless FastAPI + gömülü interaktif HTML Web Dashboard (`studysync/api/dashboard.py`).

---

## 2. Veri Akış Diyagramı

```mermaid
flowchart TD
    Notes["Ders Notları (.nsa / .pdf / .goodnotes)"] --> Parser["Evrensel Parser + HSV Renk Kümeleme"]
    LMS["Üniversite LMS (CATS / AKSİS / Ninova / Moodle)"] --> Adapter["LMS / On-Device Adaptörü (Son 48s + Deadline)"]
    Parser --> Diff["Delta Diff Motoru (Kayan İkili Kuralı)"]
    Diff -->|"Yalnızca değişen + önceki ders"| Router{"AI / Çalışma Modu Seçimi"}
    Adapter --> Router

    Router -->|"Ücretsiz Öğrenci API / BYOK"| Gemini["Gemini Provider (Flash -> Pro Routing)"]
    Router -->|"Resmi Public Preview API"| NotebookLM["Gemini Notebook API (notebook.googleapis.com/v1)"]
    Router -->|"API Anahtarsız Öğrenci"| Pack["Student Gemini Pack (source_bundle.md + prompt)"]
    Router -->|"$0 Yerel"| Ollama["Ollama (qwen2.5vl vb.)"]

    NotebookLM -->|"Kullanıcı NotebookLM'den Study Guide/Chat dışa aktarır"| Ingest["Ingest Köprüsü"]
    Pack -->|"Öğrenci ücretsiz Gemini Pro web/mobil çıktısını yapıştırır"| Ingest

    Gemini --> Verifier["SymPy / AST Matematik Doğrulayıcı"]
    Ingest --> Verifier
    Ollama --> Verifier

    Verifier --> Outputs["Çıktılar: Study Markdown + Typst Cheat Sheet + Anki .tsv + Takvim .ics + Podcast"]
    Verifier --> Faz3["Faz 3: Ses Eşleştirme + İzlence Takibi + Sınav Stüdyosu"]
    Outputs -->|"Başarılı"| Commit["Diff Checkpoint Commit"]
    Outputs --> Delivery["Telegram + Google Drive (Archive/Silinecekler) + Flutter Mobil"]
```

---

## 3. Google NotebookLM (Gemini Notebook) ve Ücretsiz Öğrenci Gemini Entegrasyonu

### A. Resmi Gemini Notebook API (`https://notebook.googleapis.com/v1`)
- **Ne yapar:** Google'ın resmi REST arayüzü üzerinden OAuth 2.0 (`https://www.googleapis.com/auth/notebook` scope'u ve opsiyonel `x-goog-user-project` başlığı) ile kullanıcının Google hesabında ders notebook'u bulur/oluşturur (`POST /v1/notebooks`), değişen sayfalar + LMS özetini kaynak olarak ekler (`CreateSource` / `UploadSource`) ve `PROCESSING -> ACTIVE` olana kadar bekler.
- **Şeffaf kapsam notu:** Google'ın mevcut Public Preview resmi API'si notebook ve kaynak yönetimini destekler; doğrudan API üzerinden sohbet/soru-cevap üretimi Google'ın yol haritasındadır. Bu nedenle StudySync cookie-scraping yöntemlerini kullanmaz; kaynakları yükleyip hazır prompt + `https://notebook.google/notebook/<id>` linkini döndürür ve alınan çıktıyı `studysync ingest` ile dönüştürür.
- **Hesap uyumluluğu:** Public Preview döneminde yalnızca **kişisel Google hesapları (`@gmail.com`)** desteklenir (`@okul.edu.tr` hesaplarında `403 WORKSPACE_ACCOUNT_NOT_SUPPORTED`, ilk giriş yapılmamış hesaplarda `404 Account not found` döner).

### B. Ücretsiz Öğrenci Gemini (AI Studio Free Tier & API-Anahtarsız Köprü)
1. **Tam Otomatik (AI Studio Free Tier / BYOK):** `GEMINI_API_KEY` ile `ModelRouter` hafif işleri `gemini-2.5-flash`, ağır ispat ve ödev çözümlerini `gemini-2.5-pro` modeline yönlendirir; token ve tahmini USD maliyetini (`TokenUsageStats`) raporlar.
2. **Sıfır API Anahtarlı Köprü (`StudentGeminiPackProvider`):** Üniversitelerin ücretsiz sağladığı öğrenci Gemini Pro aboneliğini yalnızca web/mobil arayüzden kullanabilen öğrenciler için tek tıkla `source_bundle.md` + `gemini_prompt.txt` üretir ve yapıştırılan yanıtı otomatik ayrıştırıp doğrular.

---

## 4. Geliştirme Fazları Durumu

| Faz | Kapsam | Durum |
| --- | --- | --- |
| **Faz 1 (Çekirdek)** | Evrensel parserlar (`.nsa`, `.pdf`, `.goodnotes`), HSV çoklu renk sınıflandırma, Kayan İkili Diff motoru, SymPy/AST doğrulama, LMS adaptörleri, Gemini API + Gemini Notebook resmi API + Student Pack + Ollama, Markdown/Typst/Anki/ICS çıktıları, Stateless FastAPI + CLI | **Tamamlandı** |
| **Faz 2 (Mobil & Bulut/Program)** | Flutter 3.50 mobil istemci (`mobile/`), Android Share Target (`ACTION_SEND`), SAF, `AndroidKeyStore` AES-GCM kasası, In-App WebView çerez köprüsü, `OnDeviceLmsFetcher` (`401` kurtarma), `OfflineSyncQueue`, Telegram Bot, Google Drive (`Archive/Silinecekler`), Ders programı (`.json`/`.ics`) ve `gcalendar` senkronizasyonu | **Tamamlandı** |
| **Faz 3 (Gelişmiş Öğrenme & Dashboard)** | `.srt` ders sesi–vuruş zaman damgası eşleştirme + sınav ipucu tespiti, izlence boşluk & slayt eşleştirme, Vize/Final karma deneme sınavı + rubrikli/Matematik doğrulamalı notlandırma, 3 dk Türkçe podcast senaryosu, 7 TR üniversitesi şeması, gömülü HTML Web Dashboard (`GET /`) ve GitHub Actions CI | **Tamamlandı** |

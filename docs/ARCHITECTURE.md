# StudySync — Sistem Mimarisi ve Yol Haritası

## 1. Genel Mimari: Zero-Trust + On-Device Fetcher + Stateless Çekirdek

StudySync, öğrenci verilerini ve okul LMS oturumlarını sunucu tarafında saklamayan **Zero-Trust** ve **On-Device Fetcher** yaklaşımıyla 3 katmanlı olarak tasarlanmıştır:

1. **Katman A — İstemci / On-Device Fetcher (Faz 2: Android / Flutter):**
   - Üniversite LMS'lerinin çoğu (Sakai/CATS, AKSİS, Moodle) oturum çerezlerini istemci IP adresine veya User-Agent'a bağlar ve bulut sunucu IP'lerini engeller. Bu nedenle LMS istekleri ve Drive indirmeleri doğrudan cihaz üzerinde (`WorkManager` + `WebView CookieJar`) yapılır.
   - Çerezler, OAuth token'ları ve BYOK API anahtarları yalnızca cihazın donanım destekli güvenli alanında (`Android Keystore` / `EncryptedSharedPreferences`) tutulur.
   - Arka planda `401 Unauthorized` veya `/portal/login` (CAS/Shibboleth) yönlendirmesi alındığında, uygulama kullanıcıya tek dokunuşla oturum yenileme bildirimi gösterir.
2. **Katman B — Evrensel Parser, HSV Renk Motoru, Kayan İkili Diff & Doğrulama (Faz 1 — Bu Repo):**
   - **Noteshelf (`.nsa`), PDF (`.pdf`) ve Goodnotes (`.goodnotes`)** ayrıştırıcıları; desteklenmeyen formatlarda otomatik görsel/PDF fallback sağlar.
   - **HSV Çoklu Anlamsal Renk Paleti:** SQLite'tan gelen işaretli 32-bit ARGB değerlerini (`color_int & 0xFFFFFFFF`) HSV uzayına çevirerek koyu/açık kağıt temalarından bağımsız biçimde sınıflandırır:
     - Yeşil (`80°–165°`): `HOMEWORK_TASK` (Sokratik ipucu + çözüm)
     - Kırmızı/Turuncu (`0°–28°`, `340°–360°`): `CONFUSED_EXPLAIN` (Feynman anlatımı)
     - Sarı (`35°–75°`): `EXAM_IMPORTANT` (Anki kartı + sınav tuzağı)
     - Mavi (`195°–255°`): `FORMULA_THEOREM` (Formül kağıdı / Cheat Sheet)
   - **Delta / Kayan İkili (Sliding Pair) Diff Motoru:** SHA-256 sayfa özetlerini tutar; yalnızca değişen sayfaları ve önceki ders oturumunun bağlam sayfalarını seçer. Yalnızca sentez başarıyla tamamlandığında `commit()` ile checkpoint ilerletilir.
   - **SymPy / AST Matematik Doğrulama (`MathVerifier`):** LLM çıktısındaki ödev çözümleri mekanik olarak sembolik (`sympy`) veya güvenli AST sayısal örnekleme (`ast_numeric`) ile doğrulanır.
3. **Katman C — Evrensel LMS Adaptörleri & AI / NotebookLM Köprüsü:**
   - `university_configs/tr/*.json` topluluk şemalarıyla kod değiştirmeden çalışır (`SakaiAdapter`, `MoodleAdapter`, `CanvasAdapter`, `GenericWebAdapter`).
   - Son 24–48 saat içindeki duyuru/kaynak/teslim tarihlerini ayıklar.

---

## 2. Veri Akış Diyagramı

```mermaid
flowchart TD
    Notes["Ders Notları (.nsa / .pdf / .goodnotes)"] --> Parser["Evrensel Parser + HSV Renk Kümeleme"]
    LMS["Üniversite LMS (CATS / AKSİS / Moodle)"] --> Adapter["LMS Adaptörü (Son 48s + Deadline)"]
    Parser --> Diff["Delta Diff Motoru (Kayan İkili Kuralı)"]
    Diff -->|"Yalnızca değişen + önceki ders"| Router{"AI / Çalışma Modu Seçimi"}
    Adapter --> Router

    Router -->|"Ücretsiz Öğrenci API / BYOK"| Gemini["Gemini Provider (Flash -> Pro Routing)"]
    Router -->|"Resmi Public Preview API"| NotebookLM["Gemini Notebook API (notebook.googleapis.com/v1)"]
    Router -->|"API Anahtarsız Öğrenci"| Pack["Student Gemini Pack (source_bundle.md + prompt)"]
    Router -->|"$0 Yerel"| Ollama["Ollama (Qwen-VL vb.)"]

    NotebookLM -->|"Kullanıcı NotebookLM'den Study Guide/Chat dışa aktarır"| Ingest["Ingest Köprüsü"]
    Pack -->|"Öğrenci ücretsiz Gemini Pro web/mobil çıktısını yapıştırır"| Ingest

    Gemini --> Verifier["SymPy / AST Matematik Doğrulayıcı"]
    Ingest --> Verifier
    Ollama --> Verifier

    Verifier --> Outputs["Çıktılar: Study Markdown + Sokratik İpuçları + Cheat Sheet (MD/Typst) + Anki .tsv + Takvim .ics"]
    Outputs -->|"Başarılı"| Commit["Diff Checkpoint Commit"]
```

---

## 3. Google NotebookLM (Gemini Notebook) ve Ücretsiz Öğrenci Gemini Entegrasyonu

### A. Resmi Gemini Notebook API (`https://notebook.googleapis.com/v1`)
- **Ne yapar:** Google'ın resmi REST arayüzü üzerinden OAuth 2.0 (`https://www.googleapis.com/auth/notebook` scope'u ve opsiyonel `x-goog-user-project` başlığı) ile kullanıcının Google hesabında ders notebook'u bulur/oluşturur (`POST /v1/notebooks`), değişen sayfalar + LMS özetini kaynak olarak ekler (`CreateSource` / `UploadSource`) ve `PROCESSING -> ACTIVE` olana kadar bekler.
- **Şeffaf kapsam notu:** Google'ın mevcut Public Preview resmi API'si notebook ve kaynak yönetimini destekler; doğrudan API üzerinden sohbet/soru-cevap ve Audio Overview üretimi Google'ın yol haritasındadır. Bu nedenle StudySync:
  - Resmî olmayan cookie-scraping yöntemlerini kullanmaz.
  - Kaynakları tek komutla NotebookLM'e yükleyip hazır **StudySync analiz promptu** ile notebook linkini (`https://notebook.google/notebook/<id>`) verir; ardından kullanıcının NotebookLM'den aldığı çıktıyı `studysync ingest` (veya `/v1/ingest`) ile StudySync paketine (Anki, Cheat Sheet, Sokratik çözümler) çevirir.
- **Hesap uyumluluğu:** Public Preview döneminde yalnızca **kişisel Google hesapları (`@gmail.com`)** desteklenir; Google Workspace (`@okul.edu.tr`) hesapları `403 WORKSPACE_ACCOUNT_NOT_SUPPORTED` döner ve hesap en az bir kez `notebook.google` açmamışsa `404 Account not found for user.` hatası alınır. İstemci bu durumları yakalayıp net Türkçe yönlendirme gösterir.

### B. Ücretsiz Öğrenci Gemini (AI Studio Free Tier & API-Anahtarsız Köprü)
1. **Tam Otomatik (AI Studio Free Tier / BYOK):** `GEMINI_API_KEY` ile `ModelRouter` hafif işleri `gemini-2.5-flash`, ağır ispat ve ödev çözümlerini `gemini-2.5-pro` modeline yönlendirir; token ve tahmini USD maliyetini (`TokenUsageStats`) raporlar.
2. **Sıfır API Anahtarlı Köprü (`StudentGeminiPackProvider`):** Üniversitelerin ücretsiz sağladığı öğrenci Gemini Pro aboneliğini yalnızca web/mobil arayüzden kullanabilen öğrenciler için tek tıkla `source_bundle.md` + `gemini_prompt.txt` üretir ve yapıştırılan yanıtı otomatik ayrıştırıp doğrular.

---

## 4. Geliştirme Yol Haritası

| Faz | Kapsam | Durum |
| --- | --- | --- |
| **Faz 1 (Çekirdek)** | Evrensel parserlar (`.nsa`, `.pdf`, `.goodnotes`), HSV çoklu renk sınıflandırma, Kayan İkili Diff motoru, SymPy/AST matematik doğrulayıcı, LMS adaptörleri + `tr/` configleri, Gemini API + Gemini Notebook resmi API + Student Pack + Ollama, Markdown/Typst/Anki/ICS çıktıları, Stateless FastAPI + CLI + unittest paketi | **Tamamlandı (Bu Faz)** |
| **Faz 2 (Mobil & On-Device)** | Kotlin + Jetpack Compose (veya Flutter) istemcisi, Android Share Target (`ACTION_SEND`), SAF klasör izleyici, `WorkManager` + `Room` offline-first kuyruk, cihaz içi WebView CookieJar LMS çekici, `401` tek tık oturum kurtarma, Google Drive/Calendar senkronizasyonu | Planlandı |
| **Faz 3 (Gelişmiş Öğrenme)** | `.nsa` vuruş zaman damgası ile ders ses kaydı eşleştirme, Vize/Final karma deneme sınavı + kağıt fotoğrafından rubrikli notlandırma, 3 dakikalık Türkçe TTS Podcast özeti, Topluluk LMS Kayıt Defteri (PR şablonlu okul config deposu) | Planlandı |

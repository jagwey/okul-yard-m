# StudySync (`okul-yard-m`)

**StudySync**, üniversite öğrencilerinin tablet/PC üzerinde tuttuğu el yazısı ders notlarını (Noteshelf `.nsa`, Goodnotes `.goodnotes`, Samsung Notes, PDF), üniversitelerinin LMS portallarındaki (İKÜ CATS/Sakai, İÜ AKSİS, İTÜ Ninova, ODTÜClass, Boğaziçi/YTÜ Moodle, Canvas) duyuru, slayt, izlence ve çıkmış sorularla otomatik birleştirip; yapay zeka ile **3 cümlede Feynman özeti, tahta hatası denetimi, Sokratik kademeli ödev çözümü, Active Recall (Anki) kartları, tek sayfalık formül kağıdı (Cheat Sheet), Vize/Final karma deneme sınavı ve 3 dakikalık sesli özet (Podcast)** üreten açık kaynak, **Zero-Trust** ve **\$0 maliyet dostu** otonom akademik asistan platformudur.

---

## İçindekiler

1. [Neden StudySync? (Çözülen Problemler)](#1-neden-studysync-çözülen-problemler)
2. [Sistem Mimarisi ve Veri Akışı](#2-sistem-mimarisi-ve-veri-akışı)
3. [Faz 1, Faz 2 ve Faz 3 — Tamamlanan Modüller](#3-faz-1-faz-2-ve-faz-3--tamamlanan-modüller)
4. [4 Renkli HSV Anlamsal Mürekkep Protokolü](#4-4-renkli-hsv-anlamsal-mürekkep-protokolü)
5. [Delta / Kayan İkili Diff & Matematik Doğrulama](#5-delta--kayan-ikili-diff--matematik-doğrulama)
6. [4 Farklı AI & Öğrenci Çalışma Modu](#6-4-farklı-ai--öğrenci-çalışma-modu)
7. [Desteklenen Türkiye Üniversiteleri & Zero-Trust LMS](#7-desteklenen-türkiye-üniversiteleri--zero-trust-lms)
8. [Kurulum ve Tüm CLI Komutları](#8-kurulum-ve-tüm-cli-komutları)
9. [Stateless FastAPI & İnteraktif Web Dashboard](#9-stateless-fastapi--i̇nteraktif-web-dashboard)
10. [Flutter Mobil İstemci & Android Native Köprü (`mobile/`)](#10-flutter-mobil-i̇stemci--android-native-köprü-mobile)
11. [Proje Klasör Yapısı ve Testler](#11-proje-klasör-yapısı-ve-testler)

---

## 1. Neden StudySync? (Çözülen Problemler)

- **Dağınık not + LMS yükü:** Tablet notları bir yerde, hoca slaytları/duyuruları üniversite portalında, teslim tarihleri ayrı yerde kalır. StudySync hepsini tek günlük çalışma paketinde birleştirir.
- **Yüksek API maliyeti sorunu:** 40 sayfalık defteri her gün baştan LLM'e göndermek yerine SHA-256 tabanlı **Kayan İkili Diff Motoru** yalnızca değişen sayfaları ve önceki ders bağlamını seçerek %60–%90 token tasarrufu sağlar.
- **\$0 Öğrenci Gerçeği:** Kredi kartı veya ücretli API anahtarı olmayan öğrenciler için **API-anahtarsız Ücretsiz Öğrenci Gemini Pro paketi**, **resmi Gemini Notebook (NotebookLM) bağlantısı**, **AI Studio Free Tier** ve **yerel Ollama** seçenekleri sunar.
- **Matematiksel Halüsinasyon:** LLM'lerin işaret veya işlem hatalarını yakalamak için her ödev çözümü ve deneme sınavı sorusu **SymPy / güvenli AST sayısal doğrulama katmanından** geçer.
- **Okul Şifresi ve IP Kısıtı (Zero-Trust):** Üniversite portalları (CATS, AKSİS, Ninova) bulut sunucu IP'lerini engelleyebilir ve şifre saklamak risklidir. StudySync LMS çekimini cihaz üzerindeki **WebView CookieJar** üzerinden yapar; çerezler ve anahtarlar yalnızca **Android Keystore (AES-GCM)** içinde tutulur.

---

## 2. Sistem Mimarisi ve Veri Akışı

```mermaid
flowchart TD
    Notes["El Yazısı Notlar (.nsa / .pdf / .goodnotes)"] --> Parser["Evrensel Parser + HSV Renk Kümeleme"]
    LMS["Üniversite LMS (CATS / AKSİS / Ninova / Moodle)"] --> Fetcher["On-Device / Adaptör (Son 48s + Teslimler)"]
    Parser --> Diff["Delta Diff Motoru (Kayan İkili Kuralı)"]
    Diff -->|"Değişen + Önceki Ders"| Mode{"AI / Çalışma Modu"}
    Fetcher --> Mode

    Mode -->|"Ücretsiz Öğrenci (API Key Yok)"| Pack["Student Pack (source_bundle.md + prompt)"]
    Mode -->|"Resmi Public Preview API"| NLM["Gemini Notebook API (notebook.googleapis.com/v1)"]
    Mode -->|"AI Studio Free Tier / BYOK"| Gemini["Gemini Provider (Flash -> Pro Routing)"]
    Mode -->|"$0 Yerel"| Ollama["Ollama (qwen2.5vl vb.)"]

    Pack -->|"Gemini Web/Mobil çıktısı"| Ingest["Ingest Köprüsü"]
    NLM -->|"NotebookLM Study Guide/Chat çıktısı"| Ingest
    Gemini --> Verifier["SymPy / Güvenli AST Matematik Doğrulayıcı"]
    Ollama --> Verifier
    Ingest --> Verifier

    Verifier --> Out["Çıktılar: Sokratik MD + Typst Cheat Sheet + Anki .tsv + Takvim .ics + Podcast"]
    Verifier --> Phase3["Faz 3 Motorları: Ses-Vuruş Eşleştirme, İzlence Boşluk Raporu, Vize/Final Sınav Stüdyosu"]
    Out --> Commit["Diff Checkpoint Commit"]
    Out --> Delivery["Telegram Bot + Google Drive (Archive/Silinecekler) + Flutter Mobil"]
```

---

## 3. Faz 1, Faz 2 ve Faz 3 — Tamamlanan Modüller

| Faz | Bileşen | Durum | Açıklama |
| --- | --- | --- | --- |
| **Faz 1** | Evrensel Not Ayrıştırıcıları (`studysync/parsers/`) | Tamamlandı | `.nsa` (Plist + Templates + RecognitionInfo + SQLite), `.pdf` (`pypdfium2` + stdlib fallback), `.goodnotes` (gömülü PDF + graceful fallback) |
| **Faz 1** | HSV Anlamsal Renk & Kümeleme (`studysync/parsers/base.py`) | Tamamlandı | SQLite 32-bit signed ARGB maskeleme, koyu/açık tema korumalı HSV sınıflandırma, bounding-box birleştirme |
| **Faz 1** | Delta / Kayan İkili Diff (`studysync/engine/diff.py`) | Tamamlandı | SHA-256 sayfa önbelleği, yalnızca değişen + önceki ders bağlamı, yalnız başarıda `commit()` |
| **Faz 1** | Matematik Doğrulama (`studysync/engine/verifier.py`) | Tamamlandı | `sympy` sembolik + sıfır bağımlılıklı güvenli AST sayısal doğrulama (güvensiz kod reddi) |
| **Faz 1** | AI & NotebookLM (`studysync/ai/`) | Tamamlandı | `GeminiProvider` (`Flash -> Pro`), resmi `GeminiNotebookClient`, `StudentGeminiPackProvider`, `OllamaProvider` |
| **Faz 1** | Çıktı Üreticileri (`studysync/outputs/`) | Tamamlandı | Obsidian + Sokratik `<details>` Markdown, Markdown & Typst Cheat Sheet, Anki `.tsv`, RFC 5545 `.ics` |
| **Faz 2** | Bulut, Bildirim & Program (`studysync/integrations/`) | Tamamlandı | Ders programı (`.json`/`.ics`) değerlendirici, Telegram Bot + ek dosya, Google Drive (`Archive/Silinecekler`), `gcalendar`/`.ics` senkronizasyonu |
| **Faz 2** | Flutter Mobil & Android Köprü (`mobile/`) | Tamamlandı | 4 sekmeli Material 3 uygulama, `OnDeviceLmsFetcher` (`401` kurtarma), `OfflineSyncQueue` (exponential backoff), Android `Keystore` AES-GCM, Share Target (`ACTION_SEND`), SAF, WebView Cookie |
| **Faz 3** | Ders Sesi–Vuruş Eşleştirme (`studysync/engine/audio_align.py`) | Tamamlandı | `.srt` zaman damgalarını defter sayfalarına pinler, *"vizede kesin çıkar"* gibi sınav ipuçlarını yakalar |
| **Faz 3** | İzlence & Slayt Boşluk Takibi (`studysync/engine/syllabus.py`) | Tamamlandı | Haftalık izlencede LMS'te slayt olup defterde not olmayan haftaları tespit eder, slayt-sayfa eşleştirir |
| **Faz 3** | Vize/Final Sınav & Notlandırma (`studysync/engine/exam_engine.py`) | Tamamlandı | Kırmızı/sarı/formül/çıkmış soru ağırlıklı deneme üretir; rubrik + `MathVerifier` ile `dogru` / `islem_hatasi` / `kavram_hatasi` / `eksik_adim` sınıflandırır |
| **Faz 3** | 3 Dk Türkçe Podcast (`studysync/outputs/audio_briefing.py`) | Tamamlandı | LaTeX formüllerini akıcı Türkçeye çevirip (`\frac` → `bölü`, `\int` → `integral`) sesli özet senaryosu üretir |
| **Faz 3** | Web Dashboard, 7 TR Üniversitesi & CI | Tamamlandı | Tek dosya interaktif Web Dashboard (`GET /`), 7 Türk üniversitesi JSON şeması, `.github/workflows/ci.yml` |

---

## 4. 4 Renkli HSV Anlamsal Mürekkep Protokolü

StudySync, standart RGB eşikleri yerine **HSV (Hue, Saturation, Value)** uzayını kullanır. Böylece hem beyaz kağıtta siyah kalem hem koyu modda (dark mode) beyaz/gri kalem normal yazı olarak ayrılır (`SemanticRole.NORMAL`):

| Kalem / Vurgu Rengi | HSV Hue Aralığı | Rol (`SemanticRole`) | StudySync Eylemi |
| --- | --- | --- | --- |
| **Yeşil** | `80° – 165°` | `HOMEWORK_TASK` | Sokratik kademeli ipuçları (`İpucu 1` → `İpucu 2` → `Tam Çözüm`) + SymPy/AST doğrulama |
| **Kırmızı / Turuncu** | `0° – 28°`, `340° – 360°` | `CONFUSED_EXPLAIN` | Feynman tekniğiyle sıfırdan, sezgisel anlatım + deneme sınavında öncelikli soru |
| **Sarı Fosforlu** | `35° – 75°` | `EXAM_IMPORTANT` | Zorunlu Anki Active Recall kartı + Sınav Tuzağı uyarısı |
| **Mavi** | `195° – 255°` | `FORMULA_THEOREM` | Dönem sonu tek sayfalık Markdown ve **Typst** formül kağıdı (Cheat Sheet) |
| **Siyah / Beyaz / Gri** | Düşük doygunluk/alfa | `NORMAL` | Açık ve koyu kağıtta normal ders metni/çizim olarak işlenir |

---

## 5. Delta / Kayan İkili Diff & Matematik Doğrulama

- **Kayan İkili Kuralı (`DiffEngine`):** Defterdeki her sayfanın metni, şablon özeti ve anlamsal anotasyonları için SHA-256 hash tutulur. Örneğin 10 sayfalık bir defterde yalnızca son 2 sayfa güncellendiyse; `preview_diff()` sadece **değişen son 2 sayfayı** ve bağlam kopmaması için **önceki ders oturumunun sayfalarını** seçer. Veritabanı checkpoint'i yalnızca sentez başarıyla bittiğinde `commit()` edilir.
- **Matematik Doğrulama (`MathVerifier`):** İfade önce sıkı bir AST beyaz listesinden geçirilir (güvensiz kod çalıştırma girişimleri `unverified` olarak reddedilir). Kuruluysa `sympy.simplify(lhs - rhs) == 0` ile sembolik, kurulu değilse 5 güvenli test noktasında (`0.37, 1.13, 2.41, 3.19, -0.73`) sayısal doğrulama yapılır.

---

## 6. 4 Farklı AI & Öğrenci Çalışma Modu

### Mod A: API Anahtarsız "Ücretsiz Öğrenci Gemini Pro" (`pack` + `ingest`)
Üniversite öğrencilerinin ücretsiz Gemini Pro veya NotebookLM web/mobil aboneliğini kredi kartı/API anahtarı olmadan kullanması için tasarlanmıştır:
```bash
# 1. Değişen + Kayan İkili sayfaları tek pakete çıkart
studysync pack ders_notu.nsa --course "Diferansiyel Denklemler" --out ./cikti

# 2. ./cikti/source_bundle.md ve ./cikti/gemini_prompt.txt içeriğini Gemini'ye yapıştır, yanıtı cevap.txt olarak kaydet
# 3. Yanıtı StudySync paketine (Sokratik MD + Typst Cheat Sheet + Anki .tsv) dönüştür
studysync ingest cevap.txt --course "Diferansiyel Denklemler" --out ./cikti
```

### Mod B: Google Gemini Notebook (eski NotebookLM) Resmi API (`notebook-push`)
Resmi `https://notebook.googleapis.com/v1` REST arayüzünü kullanır (cookie-scraping yapmaz):
- Kişisel Google hesabında ders adına göre notebook bulur veya oluşturur (`POST /v1/notebooks`).
- Değişen ders sayfaları + LMS duyurularını kaynak olarak yükler (`CreateSource` / `UploadSource`) ve `PROCESSING → ACTIVE` durumunu bekler.
- **Önemli Şeffaflık Notu:** Google'ın mevcut Public Preview API'si yalnızca **kişisel Google hesaplarıyla (`@gmail.com`)** çalışır (Google Workspace `@okul.edu.tr` hesaplarında `403 WORKSPACE_ACCOUNT_NOT_SUPPORTED` döner) ve şu an notebook oluşturma + kaynak yükleme işlemlerini destekler; sohbet/sorgu henüz Google yol haritasındadır. Bu yüzden StudySync kaynakları yükleyip doğrudan açılabilir `https://notebook.google/notebook/<id>` linki + hazır prompt verir; NotebookLM'den aldığınız özeti `studysync ingest` ile Anki/Cheat Sheet'e çevirirsiniz.

```bash
export GEMINI_NOTEBOOK_TOKEN="<oauth2-bearer-token>"
export GOOGLE_CLOUD_PROJECT="<gcp-project-id>"
studysync notebook-push ders_notu.nsa --course "Diferansiyel Denklemler"
```

### Mod C: Google AI Studio Free Tier / BYOK (`gemini`)
```bash
export GEMINI_API_KEY="<ai-studio-key>"
studysync run ders_notu.nsa --provider gemini --course "Diferansiyel Denklemler" --out ./cikti
```
`ModelRouter`, hafif görevleri `gemini-2.5-flash`, ödev/ispat ve tahta hatası tespitini `gemini-2.5-pro` modeline yönlendirir ve `TokenUsageStats` raporlar.

### Mod D: Tamamen Yerel & İnternetsiz (`ollama`)
```bash
studysync run ders_notu.nsa --provider ollama --course "Diferansiyel Denklemler" --out ./cikti
```

---

## 7. Desteklenen Türkiye Üniversiteleri & Zero-Trust LMS

Tüm LMS yapılandırmaları [university_configs/tr/](university_configs/tr) klasöründe JSON olarak tutulur ([katkı şeması](university_configs/SCHEMA.md)):

| ID | Üniversite / Sistem | Adaptör | Adres |
| --- | --- | --- | --- |
| `iku_cats` | İstanbul Kültür Üniversitesi (CATS) | `sakai` | `https://cats.iku.edu.tr` |
| `iu_aksis` | İstanbul Üniversitesi (AKSİS) | `generic` | `https://aksis.istanbul.edu.tr` |
| `itu_ninova` | İstanbul Teknik Üniversitesi (Ninova) | `generic` | `https://ninova.itu.edu.tr` |
| `odtu_odtuclass` | Orta Doğu Teknik Üniversitesi (ODTÜClass) | `moodle` | `https://odtuclass.metu.edu.tr` |
| `boun_moodle` | Boğaziçi Üniversitesi (BOUN Moodle) | `moodle` | `https://moodle.boun.edu.tr` |
| `yildiz_online` | Yıldız Teknik Üniversitesi (YTÜ Online) | `moodle` | `https://online.yildiz.edu.tr` |
| `moodle_template` | Genel Moodle Şablonu | `moodle` | `https://lms.example.edu.tr` |

LMS adaptörleri son 24–48 saat içindeki duyuru ve kaynakları filtreler, Türkçe metinlerden ödev/vize/final teslim tarihlerini otomatik ayıklar (`LmsDeadline`) ve `401` / `/portal/login` yönlendirmesinde `LmsAuthExpiredError` fırlatarak mobil uygulamanın WebView giriş ekranını açmasını sağlar.

---

## 8. Kurulum ve Tüm CLI Komutları

### Kurulum (Python 3.11+)
```bash
pip install -e .
# İsteğe bağlı eklentiler (yoksa yerleşik stdlib/REST yedekleri devreye girer):
pip install -e ".[all]"   # google-genai, pypdfium2, sympy
```

### CLI Komut Referansı

| Komut | Açıklama | Örnek Kullanım |
| --- | --- | --- |
| `parse` | Notu ayrıştırır ve 4 renk özetini gösterir | `studysync parse ders.nsa` |
| `diff` | Değişen + Kayan İkili sayfaları ve % tasarrufu hesaplar | `studysync diff ders.nsa --commit` |
| `pack` | API anahtarsız Öğrenci Gemini / NotebookLM paketi üretir | `studysync pack ders.nsa --course "Analiz" --out ./cikti` |
| `ingest` | Gemini/NotebookLM yanıtından MD, Typst ve Anki üretir | `studysync ingest cevap.txt --course "Analiz" --out ./cikti` |
| `notebook-push` | Resmi Gemini Notebook API ile kaynak yükler | `studysync notebook-push ders.nsa --course "Analiz"` |
| `run` | Uçtan uca hattı çalıştırır (`gemini` \| `ollama` \| `pack`) | `studysync run ders.nsa --provider gemini --out ./cikti` |
| `exam-gen` | Kırmızı/sarı/formül ağırlıklı Vize/Final sınavı üretir | `studysync exam-gen study_bundle.json --type midterm --out exam.json` |
| `exam-grade` | Sınavı rubrik + MathVerifier ile notlandırır | `studysync exam-grade exam.json answers.json` |
| `align-audio` | `.srt` ders sesini not sayfalarına pinler, sınav ipucu bulur | `studysync align-audio ders.nsa ders.srt --start 2026-12-07T09:00:00Z` |
| `syllabus-check` | İzlence haftaları ile defter/LMS boşluklarını raporlar | `studysync syllabus-check ders.nsa izlence.json` |
| `podcast` | LaTeX'i Türkçeleştirip 3 dk sesli özet senaryosu yazar | `studysync podcast study_bundle.json --out ./cikti` |
| `schedule-check` | Hedef günde ders varsa otomatik çalışma kararı verir | `studysync schedule-check program.json --date 2026-12-07` |
| `notify-telegram` | Ders özetini ve ek dosyaları Telegram botuna atar | `studysync notify-telegram study_bundle.json --token ... --chat-id ...` |
| `universities` | Kayıtlı tüm üniversite LMS şablonlarını listeler | `studysync universities` |
| `serve` | Stateless FastAPI ve Web Dashboard'u başlatır | `studysync serve --port 8000` |
| `mcp` | Antigravity / IDE istemcileri için stdio JSON-RPC 2.0 MCP sunucusu açar | `studysync mcp` |
| `mcp-config` | Antigravity / Claude Desktop için `mcpServers` JSON şeması basar | `studysync mcp-config` |

---

## 9. Stateless FastAPI & İnteraktif Web Dashboard

`studysync serve` çalıştırıldığında şifre, çerez veya API anahtarı saklamayan stateless sunucu ve gömülü **Web Dashboard** ayağa kalkar:

- `GET /` — İnteraktif **StudySync Web Dashboard** (Not Yükle & HSV, Gemini Ingest, Matematik Doğrulayıcı, Sınav Stüdyosu, Üniversiteler)
- `GET /health` — Sunucu ve Zero-Trust durum kontrolü
- `GET /v1/universities` — Kayıtlı üniversite LMS şablonları
- `POST /v1/parse/noteshelf` — Multipart `.nsa` ayrıştırma
- `POST /v1/verify-math` — SymPy / AST matematiksel eşitlik doğrulama
- `POST /v1/ingest` — Gemini / NotebookLM yanıtını `StudyBundle` + Markdown + Typst + Anki'ye dönüştürme
- `POST /v1/exam/generate` & `POST /v1/exam/grade` — Vize/Final deneme üretimi ve rubrikli notlandırma
- `POST /v1/audio/align` — Ders sesi / `.srt` zaman damgası eşleştirme
- `POST /v1/syllabus/gaps` — İzlence boşluk analizi
- `POST /v1/podcast/script` — 3 dakikalık Türkçe podcast senaryosu

---

## 10. Android Tablet APK Kurulumu (`mobile/`) & Opsiyonel Antigravity MCP

### Android Tablet Standalone `.apk` (Sunucusuz)

Tablet uygulaması hiçbir PC veya arka uç sunucusu olmadan tek başına çalışır:
- **Editorial Academic Paper Tasarımı:** Warm Paper (`#F7F5F0`) / Warm Charcoal (`#141413`) renk paleti, `NavigationRail` + Split-View (`>= 760dp`) okuma kolonu ve 3px sol kenar anlamsal işaretçileri.
- **Doğrudan Tablet İşleme ([NoteParserEngine.kt](mobile/android/app/src/main/kotlin/com/studysync/app/NoteParserEngine.kt)):** `.nsa`, `.pdf` (`PdfRenderer`) ve `.goodnotes` notlarını doğrudan Android içinde ayrıştırır; `AndroidKeyStore` AES-GCM kasası (`com.studysync/keystore`), kalıcı yerel depo (`com.studysync/storage`), Türkçe çevrimdışı sesli okuma (`tr-TR` TTS), zamanlanmış Goodnotes / SAF klasör otomasyonu ([AutomationScheduler.kt](mobile/android/app/src/main/kotlin/com/studysync/app/AutomationScheduler.kt)) ve In-App WebView (`Panoyu Aktar` + 7 Türkiye üniversitesi LMS oturum yenileme) içerir.
- **Otomatik APK İndirme & Release (GitHub Actions):**
  1. [GitHub Releases](https://github.com/jagwey/okul-yard-m/releases) sayfasından en güncel `StudySync-Tablet-v*.apk` dosyasını doğrudan indirip Android tabletinize kurabilirsiniz (veya **Actions → Build StudySync Tablet APK** altındaki `StudySync-Tablet-APK` yapıtını alın).
  2. Noteshelf/Goodnotes'tan *"Paylaş → StudySync"* ile not gönderin ya da **Notlar → Otomasyon** üzerinden *"Her gün 21:00'de Goodnotes'tan Soyut notlarını al"* gibi kurallar tanımlayın.

### Opsiyonel PC Deposu & Antigravity MCP Entegrasyonu

Bilgisayarındaki Antigravity, Claude Desktop veya Cursor ajanı üzerinden yerel notlarınıza (`~/.studysync/workspace.db`) bağlanmak için hazır `mcpServers` yapılandırmasını üretebilirsiniz:

```bash
python3 -m studysync.cli mcp-config
```

Sunulan 8 saf stdlib MCP aracı: `studysync_parse_note`, `studysync_list_notes`, `studysync_build_student_pack`, `studysync_ingest_ai_output`, `studysync_push_notebooklm`, `studysync_verify_math`, `studysync_generate_exam`, `studysync_workspace_stats`.

---

## 11. Proje Klasör Yapısı ve Testler

```text
okul-yard-m/
├── .github/workflows/
│   ├── ci.yml                   # Python + Flutter analiz ve test CI
│   └── build-apk.yml            # Otomatik Android Tablet Release APK derleyici
├── docs/                        # ARCHITECTURE.md ve STUDYSYNC_PROMPT_V2.md
├── mobile/                      # Sunucusuz Android Tablet Flutter + Kotlin uygulaması
├── studysync/
│   ├── ai/                      # Gemini, Gemini Notebook API, Student Pack, Ollama
│   ├── api/                     # Stateless FastAPI + gömülü Web Dashboard
│   ├── engine/                  # DiffEngine, MathVerifier, AudioAlign, Syllabus, Exam, Pipeline
│   ├── integrations/            # Schedule, Telegram, Google Drive (Archive), Calendar Sync
│   ├── lms_adapters/            # Sakai/CATS, Moodle, Canvas, Generic HTML
│   ├── outputs/                 # Markdown/Typst, Anki TSV, ICS, Türkçe Podcast
│   ├── parsers/                 # Noteshelf (.nsa), PDF, Goodnotes + HSV renk motoru
│   ├── storage/                 # SQLite ~/.studysync/workspace.db + 0600 secrets.json
│   ├── mcp_server.py            # Saf stdlib stdio JSON-RPC 2.0 MCP sunucusu
│   ├── cli.py                   # Click CLI
│   ├── config.py                # HSV renk kuralları & ayarlar
│   └── models.py                # Pydantic v2 veri modelleri
├── tests/                       # Kapsamlı Python unittest paketi
└── university_configs/tr/       # 7 Türkiye üniversitesi LMS JSON şeması
```

### Doğrulama Komutları

```bash
python3 -m unittest discover -s tests -v
python3 -m compileall -q studysync tests
PYTHONPATH=. python3 -m studysync.cli universities
PYTHONPATH=. python3 -m studysync.cli mcp-config
cd mobile && flutter pub get && flutter analyze && flutter test
```

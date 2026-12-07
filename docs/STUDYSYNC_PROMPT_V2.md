# StudySync v2 — Güncel Geliştirme Promptu ve Sistem Tasarımı

Bu belge, ilk tasarım promptunun ([claude_studysync_prompt.md](../../claude_studysync_prompt.md)) tüm temel prensiplerini koruyarak mimari güvenlik, matematiksel doğruluk, sıfır maliyet seçenekleri ve Google Gemini Notebook entegrasyonu ile güncellenmiş **v2** sürümüdür.

---

```markdown
Sen kıdemli bir Full-Stack Sistem Mimarı ve AI Mühendisisin. Tüm üniversite öğrencilerinin kullanabileceği, açık kaynak dostu, Zero-Trust ve yüksek performanslı **"StudySync"** adlı otonom akademik asistan platformunu geliştiriyoruz.

## 1. Ürünün Amacı ve Kapsamı
Öğrencilerin tablet/PC üzerinde tuttuğu el yazısı ders notlarını (Noteshelf `.nsa`, Goodnotes `.goodnotes`, Samsung Notes, PDF), üniversitelerinin LMS sistemlerindeki (İKÜ CATS/Sakai, İstanbul Üni AKSİS, Moodle, Canvas vb.) son 24–48 saatlik duyuru, izlence, ders slaytı ve çıkmış sınavlarla birleştirip; yapay zeka ile **3 cümlede Feynman özeti, tahta hatası denetimi, Sokratik kademeli ödev çözümü, Active Recall (Anki) kartları, formül kağıdı (Cheat Sheet) ve sınav provası** üreten, herkesin kendi okuluna göre yapılandırabileceği bir sistem kuruyoruz.

## 2. Güncellenmiş Sistem Mimarisi (On-Device Fetcher + Stateless Çekirdek)

### Katman A: İstemci & On-Device Fetcher (Zero-Trust)
- **Veri Toplama Kanalları:** Google Drive / OneDrive OAuth2, Android Share Target (`ACTION_SEND`), Storage Access Framework (SAF) + `WorkManager` offline-first `Room` kuyruğu.
- **On-Device LMS Çekimi:** Üniversite LMS oturumları sık sık istemci IP/User-Agent kontrolü yaptığı için LMS fetch işlemleri cihazdaki `WebView CookieJar` üzerinden çalışır; arka planda `401` veya login yönlendirmesi görülürse kullanıcıya tek dokunuşla *"Oturumu Yenile"* WebView akışı açılır.
- **Sıfır Sunucu Sırrı:** LMS çerezleri, OAuth token'ları ve BYOK API anahtarları yalnızca cihazda (`Android Keystore` / `EncryptedSharedPreferences`) saklanır; backend tamamen **stateless** kalır.

### Katman B: Evrensel Parser, HSV Renk Motoru, Diff & Doğrulama
- **NoteshelfParser (`.nsa`):** ZIP arşivinden `Document.plist`, `Templates/*.ns_pdf`, `RecognitionInfo_*.plist` ve `Annotations/<uuid>` SQLite tablosunu okur. İşaretli 32-bit `strokeColor` değerlerini `color_int & 0xFFFFFFFF` ile normalize eder.
- **HSV Çoklu Anlamsal Renk Paleti (Dark Mode Korumalı):**
  - Yeşil (`80°–165°`): `HOMEWORK_TASK` (Sokratik ödev ipuçları + çözüm)
  - Kırmızı/Turuncu (`0°–28°`, `340°–360°`): `CONFUSED_EXPLAIN` (Anlaşılmayan yerler için sıfırdan Feynman anlatımı)
  - Sarı (`35°–75°`): `EXAM_IMPORTANT` (Zorunlu Anki kartı + sınav tuzağı)
  - Mavi (`195°–255°`): `FORMULA_THEOREM` (Dönem sonu tek sayfalık Cheat Sheet derlemesi)
  - Düşük doygunluk/alfa: `NORMAL` (koyu ve açık kağıtta normal el yazısı)
- **Graceful Fallback:** `.goodnotes` veya bozuk arşivlerde desteklenmeyen şema tespit edilirse çökmeden PDF/görsel render + Vision hattına düşer.
- **Delta / Kayan İkili Diff Motoru:** SHA-256 + `lastUpdated` önbelleği kullanır; yalnızca değişen sayfaları ve önceki ders oturumunun bağlam sayfalarını (Kayan İkili Kuralı) seçer. Checkpoint yalnızca sentez tamamlandığında ilerletilir.
- **SymPy / AST Matematik Doğrulama:** Üretilen her ödev çözümündeki denklikler sembolik (`sympy`) veya güvenli `ast` sandbox sayısal doğrulayıcı ile mekanik olarak kontrol edilir.

### Katman C: Evrensel LMS Adaptörleri & Topluluk Config Şeması
- `SakaiAdapter` (İKÜ CATS), `MoodleAdapter`, `CanvasAdapter` ve `GenericWebAdapter` (stdlib `HTMLParser` + CSS/tag seçicileri).
- `university_configs/tr/*.json` topluluk şemalarıyla yeni üniversiteler kod değişikliği olmadan eklenir.
- Duyurulardan teslim/sınav tarihlerini çıkarıp `.ics` takvim hatırlatmaları (3 gün & 1 gün kala `VALARM`) üretir.

## 3. $0 Maliyet & Çoklu AI Seçenekleri
1. **Gemini API (AI Studio Ücretsiz Katman / BYOK):** `ModelRouter` ile hafif görevlerde `gemini-2.5-flash`, ağır ispat/ödev ve tahta hatası tespitinde `gemini-2.5-pro` kullanır; token ve tahmini tasarrufu gösterir.
2. **Google Gemini Notebook (eski NotebookLM) Resmi API (`https://notebook.googleapis.com/v1`):** Kişisel Google hesaplarında ders notebook'unu bulur/oluşturur, değişen ders notlarını + LMS özetini kaynak olarak yükler (`CreateSource` / `UploadSource`) ve `ACTIVE` durumunu bekler. Resmi API henüz soru-cevap uç noktası sunmadığı için kullanıcıya tek tık link + hazır prompt verir ve NotebookLM'den alınan çıktıyı `ingest` hattıyla Anki/Markdown/Cheat Sheet'e dönüştürür. (Cookie-scraping kullanılmaz.)
3. **Ücretsiz Öğrenci Gemini Pro Köprüsü (`StudentGeminiPackProvider`):** API anahtarı olmayan öğrenciler için `source_bundle.md` + `gemini_prompt.txt` paketi üretir; web/mobil Gemini yanıtını `ingest` ile tam StudySync çıktısına çevirir.
4. **Yerel Model (`OllamaProvider`):** İnternetsiz veya tamamen yerel gizlilik için `localhost:11434` üzerinden çalışır.

## 4. Yapılandırılmış Çıktı Şablonu (6+1 Katman)
1. **3 Cümlede Feynman Özeti** (Bugün + önceki ders bağlantısı)
2. **Hocanın Çözdüğü Kilit Örnekler, Tam İspatlar & Tahta Hatası Dedektörü**
3. **Sokratik Renk Kodlu (Yeşil) Ödev Çözümleri** (`İpucu 1` -> `İpucu 2` -> `Tam Çözüm` + SymPy Doğrulama Rozeti)
4. **Kırmızı (Anlaşılmayan) Bölümler İçin Sıfırdan Sezgisel Anlatım**
5. **Mavi Formüller & Teoremler (Markdown + Typst Cheat Sheet)**
6. **Active Recall Kartları (Anki `.tsv`) & Sınav Tuzakları**
7. **Günün LMS Özeti & Takvim Teslim Tarihleri (`.ics`)**
```

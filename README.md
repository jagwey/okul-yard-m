# StudySync (`okul-yard-m`)

Üniversite öğrencilerinin tablet/PC el yazısı notlarını (`.nsa`, `.pdf`, `.goodnotes`), üniversite LMS duyuru/materyalleriyle (İKÜ CATS/Sakai, İÜ AKSİS, Moodle, Canvas) birleştirip yapay zeka ile **Feynman özeti, tahta hatası denetimi, Sokratik kademeli ödev çözümü, Anki kartları, tek sayfalık formül kağıdı (Cheat Sheet) ve takvim hatırlatıcıları** üreten açık kaynak akademik asistan çekirdeği.

---

## Öne Çıkan Özellikler (Faz 1)

| Modül | Özellik | Açıklama |
| --- | --- | --- |
| **Parser & HSV Motoru** | `.nsa`, `.pdf`, `.goodnotes` | Noteshelf `Document.plist`, `RecognitionInfo`, SQLite `Annotations` ve koyu/açık kağıt uyumlu HSV renk kümeleme |
| **4 Anlamsal Renk** | Yeşil / Kırmızı / Sarı / Mavi | Ödev (Sokratik), Anlaşılmayan Yer (Feynman), Sınavda Çıkar (Anki), Formül (Cheat Sheet) |
| **Delta Diff Motoru** | Kayan İkili Kuralı | SHA-256 önbelleğiyle yalnızca değişen sayfalar + önceki ders oturumunun bağlamı; yalnızca başarıda `commit()` |
| **Matematik Doğrulama** | `MathVerifier` | `sympy` sembolik + sıfır bağımlılıklı güvenli `ast` sayısal doğrulama (halüsinasyon koruması) |
| **LMS Adaptörleri** | Sakai / Moodle / Canvas / Generic | `university_configs/tr/*.json` topluluk şemaları, son 48 saat filtresi, `401` oturum düşmesi kurtarma hatası |
| **Gemini Notebook API** | `notebook.googleapis.com/v1` | Resmi OAuth 2.0 API ile ders notebook'una kaynak yükleme + çıktı `ingest` köprüsü |
| **Öğrenci Gemini (Ücretsiz)** | API Key veya API-Anahtarsız | Ücretsiz AI Studio API (`Flash -> Pro`) veya API anahtarı olmadan `pack` + `ingest` çalışma akışı |
| **Çıktılar** | MD / Typst / Anki / ICS | Sokratik `<details>` Markdown, Obsidian frontmatter, Typst Cheat Sheet, Anki `.tsv`, `.ics` takvim |

---

## Kurulum

Python 3.11+ gerektirir. Temel çalışma için repo içindeki bağımlılıklar yeterlidir:

```bash
pip install -e .
```

İsteğe bağlı eklentiler (kurulu değilse StudySync yerleşik stdlib/REST yedekleriyle çalışmaya devam eder):

```bash
pip install -e ".[all]"   # google-genai, pypdfium2, sympy
```

---

## Hızlı Başlangıç (CLI)

### 1. Notu ayrıştır ve renk kodlu görevleri gör
```bash
studysync parse ders_notu.nsa
```

### 2. Değişen sayfaları ve % token tasarrufunu hesapla
```bash
studysync diff ders_notu.nsa
```

### 3. API Anahtarı Olmadan "Ücretsiz Öğrenci Gemini" veya "NotebookLM" ile Çalış
Bir API anahtarına veya kredi kartına ihtiyacın yok:
```bash
# Adım A: Değişen sayfaları tek pakete dönüştür (source_bundle.md + gemini_prompt.txt)
studysync pack ders_notu.nsa --course "Lineer Cebir" --out ./cikti

# Adım B: source_bundle.md + gemini_prompt.txt içeriğini ücretsiz Öğrenci Gemini Pro'ya veya NotebookLM'e ver, yanıtı cevap.txt olarak kaydet
# Adım C: Gelen yanıtı StudySync çıktısına (Markdown + Cheat Sheet + Anki .tsv) dönüştür
studysync ingest cevap.txt --course "Lineer Cebir" --out ./cikti
```

### 4. Google Gemini Notebook (NotebookLM) Resmi API ile Doğrudan Kaynak Gönderme
> **Önemli Not:** Google'ın resmi `notebook.googleapis.com/v1` Public Preview API'si yalnızca **kişisel Google hesaplarıyla (`@gmail.com`)** çalışır (Google Workspace `@okul.edu.tr` hesaplarında `403` döner) ve şu an notebook oluşturma + kaynak yükleme (`CreateSource` / `UploadSource`) işlemlerini destekler; doğrudan sohbet/sorgu API'si Google yol haritasındadır. Bu yüzden StudySync kaynakları otomatik yükler, size hazır prompt + notebook linkini verir ve NotebookLM'den aldığınız özeti `studysync ingest` ile Anki/Markdown'a çevirir.

```bash
export GEMINI_NOTEBOOK_TOKEN="<oauth2-bearer-token>"
export GOOGLE_CLOUD_PROJECT="<gcp-project-id>"   # opsiyonel quota header
studysync notebook-push ders_notu.nsa --course "Diferansiyel Denklemler"
```

### 5. Google AI Studio (Ücretsiz API Katmanı) veya Yerel Ollama ile Tek Komutta Çalıştır
```bash
export GEMINI_API_KEY="<ai-studio-key>"
studysync run ders_notu.nsa --provider gemini --course "Diferansiyel Denklemler" --out ./cikti

# veya tamamen yerel ($0, internetsiz)
studysync run ders_notu.nsa --provider ollama --course "Diferansiyel Denklemler" --out ./cikti
```

### 6. Hazır Üniversite LMS Şablonlarını Listele ve Stateless API'yi Başlat
```bash
studysync universities
studysync serve --port 8000
```

---

## Testleri Çalıştırma

```bash
python3 -m unittest discover -s tests -v
```

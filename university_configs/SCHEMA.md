# Topluluk Üniversite LMS Şeması & Katkı Rehberi

StudySync, kod değiştirmeden yeni üniversiteleri desteklemek için `university_configs/<ülke>/<okul>.json` dosyalarını okur. Kendi üniversitenizi eklemek için aşağıdaki şemayı kullanıp Pull Request gönderebilirsiniz.

## JSON Şeması (`LmsConfig`)

```json
{
  "university_id": "okul_kisa_ad",
  "university_name": "Üniversite Adı (LMS Platformu)",
  "adapter": "sakai | moodle | canvas | generic",
  "base_url": "https://lms.okul.edu.tr",
  "auth_mode": "webview_cookie | token | none",
  "lookback_hours": 48,
  "endpoints": {
    "announcements": "/duyurular",
    "resources": "/kaynaklar",
    "login": "/login"
  },
  "selectors": {
    "announcement_class": "announcement-item",
    "announcement_title_tag": "h3",
    "resource_extensions": ".pdf,.pptx,.docx,.zip"
  }
}
```

## Doğrulama Kontrolü

Yeni JSON dosyasını ekledikten sonra şemanın geçerli olduğunu doğrulayın:

```bash
python3 -m unittest discover -s tests -v
PYTHONPATH=. python3 -m studysync.cli universities
```

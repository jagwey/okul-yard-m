"""Sıfır dış bağımlılıklı StudySync İnteraktif Web Dashboard HTML arayüzü."""

DASHBOARD_HTML = """<!DOCTYPE html>
<html lang="tr">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>StudySync — Akademik Asistan Paneli</title>
  <style>
    :root {
      --bg: #0b1220;
      --card: #121b2e;
      --border: #22304d;
      --text: #e2e8f0;
      --muted: #94a3b8;
      --accent: #3b82f6;
      --green: #22c55e;
      --red: #ef4444;
      --yellow: #eab308;
      --blue: #38bdf8;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0; font-family: system-ui, -apple-system, sans-serif;
      background: var(--bg); color: var(--text); line-height: 1.5;
    }
    header {
      padding: 18px 24px; border-bottom: 1px solid var(--border);
      display: flex; justify-content: space-between; align-items: center;
      background: rgba(18, 27, 46, 0.9);
    }
    .brand { font-size: 1.25rem; font-weight: 700; display: flex; gap: 10px; align-items: center; }
    .badge {
      font-size: 0.75rem; padding: 3px 10px; border-radius: 999px;
      background: rgba(59, 130, 246, 0.2); color: #93c5fd; border: 1px solid rgba(59, 130, 246, 0.4);
    }
    .container { max-width: 1080px; margin: 24px auto; padding: 0 16px; }
    .tabs { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 18px; }
    .tab-btn {
      padding: 9px 15px; border-radius: 10px; border: 1px solid var(--border);
      background: var(--card); color: var(--muted); cursor: pointer; font-weight: 600;
    }
    .tab-btn.active { background: var(--accent); color: #fff; border-color: var(--accent); }
    .panel { display: none; background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 20px; }
    .panel.active { display: block; }
    label { display: block; font-size: 0.88rem; color: var(--muted); margin: 10px 0 5px; }
    input, textarea, select {
      width: 100%; padding: 10px 12px; border-radius: 8px;
      border: 1px solid var(--border); background: #0d1526; color: var(--text); font-family: inherit;
    }
    button.primary {
      margin-top: 12px; padding: 10px 18px; border-radius: 8px; border: none;
      background: var(--accent); color: #fff; font-weight: 600; cursor: pointer;
    }
    pre {
      margin-top: 14px; padding: 14px; border-radius: 10px; background: #090f1c;
      border: 1px solid var(--border); overflow-x: auto; font-size: 0.85rem; white-space: pre-wrap;
    }
    .legend { display: flex; flex-wrap: wrap; gap: 10px; margin: 10px 0 16px; }
    .pill { padding: 4px 10px; border-radius: 999px; font-size: 0.8rem; border: 1px solid var(--border); }
    .pill.g { color: var(--green); } .pill.r { color: var(--red); }
    .pill.y { color: var(--yellow); } .pill.b { color: var(--blue); }
  </style>
</head>
<body>
  <header>
    <div class="brand">StudySync <span class="badge">Zero-Trust • Stateless Core</span></div>
    <span class="badge">Faz 1 + Faz 2 + Faz 3</span>
  </header>
  <div class="container">
    <div class="legend">
      <span class="pill g">● Yeşil: Sokratik Ödev</span>
      <span class="pill r">● Kırmızı: Anlaşılmayan Yer</span>
      <span class="pill y">● Sarı: Sınavda Çıkar</span>
      <span class="pill b">● Mavi: Formül / Teorem</span>
    </div>
    <div class="tabs">
      <button class="tab-btn active" onclick="openTab('tab-parse', this)">Not Yükle &amp; HSV Analiz</button>
      <button class="tab-btn" onclick="openTab('tab-ingest', this)">Gemini / NotebookLM Ingest</button>
      <button class="tab-btn" onclick="openTab('tab-math', this)">Matematik Doğrulayıcı</button>
      <button class="tab-btn" onclick="openTab('tab-exam', this)">Vize / Final Sınav Stüdyosu</button>
      <button class="tab-btn" onclick="openTab('tab-unis', this); loadUnis();">Üniversiteler</button>
    </div>

    <div id="tab-parse" class="panel active">
      <h3>Noteshelf (.nsa) Analizi</h3>
      <input type="file" id="nsaFile" accept=".nsa" />
      <button class="primary" onclick="uploadNsa()">Dosyayı Ayrıştır</button>
      <pre id="parseOut">Bir .nsa dosyası seçip analiz edin...</pre>
    </div>

    <div id="tab-ingest" class="panel">
      <h3>Ücretsiz Öğrenci Gemini / NotebookLM Çıktısı Dönüştürücü</h3>
      <label>Ders Adı</label>
      <input id="ingestCourse" value="Diferansiyel Denklemler" />
      <label>Gemini / NotebookLM Yanıtı (JSON veya Markdown)</label>
      <textarea id="ingestText" rows="6"># Feynman Özeti&#10;- İntegral çarpanı 1. mertebe lineer denklemleri tam diferansiyele çevirir.&#10;# Active Recall&#10;- İntegral çarpanı formülü? :: exp(integral P(x)dx)</textarea>
      <button class="primary" onclick="runIngest()">StudyBundle + Anki + Typst Üret</button>
      <pre id="ingestOut">Çıktı burada görünecek...</pre>
    </div>

    <div id="tab-math" class="panel">
      <h3>SymPy / Güvenli AST Matematik Doğrulayıcı</h3>
      <label>Sol İfade (LHS)</label>
      <input id="mathLhs" value="(x-1)*(x+1)" />
      <label>Sağ İfade (RHS)</label>
      <input id="mathRhs" value="x**2 - 1" />
      <button class="primary" onclick="verifyMath()">Eşitliği Doğrula</button>
      <pre id="mathOut">Sonuç bekleniyor...</pre>
    </div>

    <div id="tab-exam" class="panel">
      <h3>Vize / Final Karma Deneme Sınavı</h3>
      <label>Ders Adı</label>
      <input id="examCourse" value="Lineer Cebir" />
      <label>Sınav Türü</label>
      <select id="examType">
        <option value="midterm">Vize (Midterm)</option>
        <option value="final">Final</option>
        <option value="quiz">Quiz</option>
      </select>
      <button class="primary" onclick="genMockExam()">Deneme Sınavı Oluştur</button>
      <pre id="examOut">Örnek sorular oluşturulacak...</pre>
    </div>

    <div id="tab-unis" class="panel">
      <h3>Desteklenen Türkiye Üniversiteleri (Topluluk LMS Şemaları)</h3>
      <pre id="unisOut">Yükleniyor...</pre>
    </div>
  </div>

  <script>
    function openTab(id, btn) {
      document.querySelectorAll('.panel').forEach(p => p.classList.remove('active'));
      document.querySelectorAll('.tab-btn').forEach(b => b.classList.remove('active'));
      document.getElementById(id).classList.add('active');
      btn.classList.add('active');
    }
    async function uploadNsa() {
      const f = document.getElementById('nsaFile').files[0];
      if (!f) { document.getElementById('parseOut').textContent = 'Lütfen .nsa dosyası seçin.'; return; }
      const fd = new FormData();
      fd.append('file', f);
      const r = await fetch('/v1/parse/noteshelf', { method: 'POST', body: fd });
      document.getElementById('parseOut').textContent = JSON.stringify(await r.json(), null, 2);
    }
    async function runIngest() {
      const r = await fetch('/v1/ingest', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          course_name: document.getElementById('ingestCourse').value,
          response_text: document.getElementById('ingestText').value,
          socratic: true
        })
      });
      document.getElementById('ingestOut').textContent = JSON.stringify(await r.json(), null, 2);
    }
    async function verifyMath() {
      const r = await fetch('/v1/verify-math', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          lhs: document.getElementById('mathLhs').value,
          rhs: document.getElementById('mathRhs').value
        })
      });
      document.getElementById('mathOut').textContent = JSON.stringify(await r.json(), null, 2);
    }
    async function genMockExam() {
      const course = document.getElementById('examCourse').value;
      const examType = document.getElementById('examType').value;
      const r = await fetch('/v1/exam/generate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          exam_type: examType,
          bundle: {
            course_name: course,
            feynman_summary: ['Özdeğer ve özvektör kavramı doğrusal dönüşümlerin temelidir.'],
            confused_explanations: ['det(A - lambda*I) = 0 karakteristik denklem türetimi'],
            exam_traps: ['Sıfır vektörü özvektör kabul edilmez.'],
            formulas_and_theorems: ['Av = lambda * v']
          }
        })
      });
      document.getElementById('examOut').textContent = JSON.stringify(await r.json(), null, 2);
    }
    async function loadUnis() {
      const r = await fetch('/v1/universities');
      document.getElementById('unisOut').textContent = JSON.stringify(await r.json(), null, 2);
    }
  </script>
</body>
</html>
"""

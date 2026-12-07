import 'dart:convert';

import '../models/studysync_models.dart';
import 'local_math_verifier.dart';

/// Sunucusuz (on-tablet) prompt üretici, JSON/Markdown yanıt ayrıştırıcı ve çıktı dönüştürücü.
class LocalBundleParser {
  static final RegExp _codeFenceRe = RegExp(
    r'```(?:json)?\s*([\s\S]*?)```',
    caseSensitive: false,
  );

  static String buildContextMarkdown(
    ParsedNotebook notebook,
    List<ParsedPage> selectedPages,
    List<LmsAnnouncement> announcements,
  ) {
    final buf = StringBuffer()
      ..writeln('# StudySync Ders Bağlamı: ${notebook.effectiveCourseName}')
      ..writeln('- Defter: ${notebook.title} (${notebook.sourceFormat})')
      ..writeln(
        '- Toplam sayfa: ${notebook.pages.length} | Seçilen: ${selectedPages.length}',
      )
      ..writeln();

    for (final ParsedPage p in selectedPages) {
      final datePart = p.sessionDate != null ? ' | Tarih: ${p.sessionDate}' : '';
      buf.writeln('## Sayfa ${p.pageIndex}$datePart');
      if (p.textContent.trim().isNotEmpty) {
        buf.writeln(p.textContent.trim());
      }
      if (p.annotations.isNotEmpty) {
        buf.writeln('Anlamsal İşaretler:');
        for (final SemanticAnnotation ann in p.annotations) {
          final hint = ann.textHint != null ? ' — ${ann.textHint}' : '';
          buf.writeln(
            '- [${ann.role.turkishLabel}] (vuruş=${ann.strokeCount})$hint',
          );
        }
      }
      buf.writeln();
    }

    if (announcements.isNotEmpty) {
      buf.writeln('## Son LMS Duyuruları');
      for (final LmsAnnouncement ann in announcements.take(8)) {
        buf.writeln('- **${ann.title}** (${ann.course}): ${ann.body}');
      }
      buf.writeln();
    }

    return buf.toString().trim();
  }

  static String buildSynthesisPrompt(
    ParsedNotebook notebook,
    List<ParsedPage> selectedPages,
    List<LmsAnnouncement> announcements, {
    bool socratic = true,
  }) {
    final context = buildContextMarkdown(notebook, selectedPages, announcements);
    final socraticNote = socratic
        ? 'Yeşil ödevler için doğrudan çözümden önce hint_1_method ve hint_2_first_step ipuçlarını doldur.'
        : 'Yeşil ödevler için adım adım tam çözüm üret.';

    return '''Sen uzman bir üniversite akademik asistanısın. Aşağıdaki ders notu sayfalarını ve LMS duyurularını analiz et.
$socraticNote
Tahtadan kopyalarken yapılmış olası işaret/sınır hatalarını board_error_flags içinde belirt ve her ödev için verification_check ({"lhs": "...", "rhs": "...", "variable": "x"}) alanını ekle.

Yalnızca aşağıdaki şemaya uygun geçerli JSON döndür:
{
  "feynman_summary": ["Cümle 1", "Cümle 2", "Cümle 3"],
  "key_examples_and_proofs": ["Örnek veya ispat..."],
  "board_error_flags": [{"page_index": 1, "student_wrote": "...", "likely_intended": "...", "explanation": "..."}],
  "socratic_homeworks": [{"source_page": 1, "problem_summary": "...", "hint_1_method": "...", "hint_2_first_step": "...", "full_solution_latex": "...", "verification_check": {"lhs": "(x-1)*(x+1)", "rhs": "x^2 - 1", "variable": "x"}}],
  "confused_explanations": ["Kırmızı işaretli kısımlar için sıfırdan anlatım"],
  "formulas_and_theorems": ["Mavi formül/teoremler"],
  "matched_past_questions": ["Konuyla eşleşen çıkmış soru"],
  "active_recall_cards": [{"front": "Soru", "back": "Cevap", "tags": ["konu"], "exam_trap_warning": "Varsa tuzak"}],
  "exam_traps": ["Sınav tuzakları"],
  "lms_briefing": ["Günün LMS özeti"]
}

--- DERS VERİSİ ---
$context''';
  }

  static StudyBundle parseBundleFromText(
    String rawText, {
    required String courseName,
    String? noteId,
    String provider = 'student_pack',
    String? notebookLmUrl,
    double diffSavingsPercent = 0.0,
  }) {
    final jsonMap = _tryExtractJsonMap(rawText);
    if (jsonMap != null) {
      return _bundleFromJsonMap(
        jsonMap,
        courseName: courseName,
        noteId: noteId,
        provider: provider,
        notebookLmUrl: notebookLmUrl,
        diffSavingsPercent: diffSavingsPercent,
      );
    }

    // Düz Markdown (NotebookLM Study Guide / Gemini Web kopyası) ayrıştırıcı
    final buckets = <String, List<String>>{
      'feynman': <String>[],
      'examples': <String>[],
      'homework': <String>[],
      'confused': <String>[],
      'formulas': <String>[],
      'past': <String>[],
      'cards': <String>[],
      'traps': <String>[],
      'lms': <String>[],
    };

    var current = 'feynman';
    for (final String line in rawText.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      if (trimmed.startsWith('#')) {
        if (lower.contains('feynman') || lower.contains('özet') || lower.contains('ozet')) {
          current = 'feynman';
        } else if (lower.contains('örnek') || lower.contains('ornek') || lower.contains('ispat')) {
          current = 'examples';
        } else if (lower.contains('ödev') || lower.contains('odev') || lower.contains('yeşil')) {
          current = 'homework';
        } else if (lower.contains('anlaşıl') || lower.contains('kırmızı')) {
          current = 'confused';
        } else if (lower.contains('formül') || lower.contains('formul') || lower.contains('teorem') || lower.contains('mavi')) {
          current = 'formulas';
        } else if (lower.contains('çıkmış') || lower.contains('cikmis')) {
          current = 'past';
        } else if (lower.contains('recall') || lower.contains('anki') || lower.contains('kart')) {
          current = 'cards';
        } else if (lower.contains('tuzak')) {
          current = 'traps';
        } else if (lower.contains('lms') || lower.contains('duyuru')) {
          current = 'lms';
        }
        continue;
      }

      final cleanItem = trimmed.replaceFirst(RegExp(r'^[-*•]\s+'), '').trim();
      if (cleanItem.isNotEmpty) {
        buckets[current]!.add(cleanItem);
      }
    }

    final cards = <ActiveRecallCard>[];
    for (final String item in buckets['cards']!) {
      if (item.contains('::')) {
        final parts = item.split('::');
        cards.add(
          ActiveRecallCard(
            front: parts.first.trim(),
            back: parts.sublist(1).join('::').trim(),
          ),
        );
      } else if (item.contains('->')) {
        final parts = item.split('->');
        cards.add(
          ActiveRecallCard(
            front: parts.first.trim(),
            back: parts.sublist(1).join('->').trim(),
          ),
        );
      } else {
        cards.add(
          ActiveRecallCard(front: item, back: 'Ders notundan gözden geçir.'),
        );
      }
    }

    final homeworks = <SocraticHomework>[];
    for (var i = 0; i < buckets['homework']!.length; i++) {
      final text = buckets['homework']![i];
      homeworks.add(
        SocraticHomework(
          sourcePage: i + 1,
          problemSummary: text,
          hint1Method: 'İlgili konu teoremini belirleyin.',
          hint2FirstStep: 'Verilen koşulları denklemde yerine koyun.',
          fullSolutionLatex: text,
        ),
      );
    }

    final now = DateTime.now().toUtc();
    return StudyBundle(
      id: 'bundle_${now.millisecondsSinceEpoch}',
      noteId: noteId,
      provider: provider,
      courseName: courseName,
      generatedAt: now,
      feynmanSummary: buckets['feynman']!.isNotEmpty
          ? buckets['feynman']!.take(3).toList()
          : <String>['Aktarılan çalışma metni özetlendi.'],
      keyExamplesAndProofs: buckets['examples']!,
      socraticHomeworks: homeworks,
      confusedExplanations: buckets['confused']!,
      formulasAndTheorems: buckets['formulas']!,
      matchedPastQuestions: buckets['past']!,
      activeRecallCards: cards,
      examTraps: buckets['traps']!,
      lmsBriefing: buckets['lms']!,
      notebookLmUrl: notebookLmUrl,
      diffSavingsPercent: diffSavingsPercent,
    );
  }

  static Map<String, dynamic>? _tryExtractJsonMap(String rawText) {
    final trimmed = rawText.trim();
    final match = _codeFenceRe.firstMatch(trimmed);
    if (match != null) {
      final inside = match.group(1)?.trim() ?? '';
      try {
        final decoded = jsonDecode(inside);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        // devam et
      }
    }
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(trimmed.substring(start, end + 1));
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  static StudyBundle _bundleFromJsonMap(
    Map<String, dynamic> data, {
    required String courseName,
    String? noteId,
    required String provider,
    String? notebookLmUrl,
    required double diffSavingsPercent,
  }) {
    List<String> strList(String key) =>
        (data[key] as List<dynamic>? ?? const <dynamic>[])
            .map((dynamic e) => e.toString().trim())
            .where((String s) => s.isNotEmpty)
            .toList();

    final homeworks = <SocraticHomework>[];
    for (final dynamic rawHw
        in (data['socratic_homeworks'] as List<dynamic>? ?? const <dynamic>[])) {
      if (rawHw is! Map<String, dynamic>) continue;
      VerificationResult? ver;
      final check = rawHw['verification_check'];
      if (check is Map<String, dynamic>) {
        final lhs = check['lhs']?.toString().trim() ?? '';
        final rhs = check['rhs']?.toString().trim() ?? '';
        final variable = check['variable']?.toString().trim() ?? 'x';
        if (lhs.isNotEmpty && rhs.isNotEmpty) {
          ver = LocalMathVerifier.verifyEquivalence(
            lhs,
            rhs,
            variable: variable.isEmpty ? 'x' : variable,
          );
        }
      }
      homeworks.add(
        SocraticHomework(
          sourcePage: (rawHw['source_page'] as num?)?.toInt() ?? 1,
          problemSummary: rawHw['problem_summary']?.toString() ?? '',
          hint1Method: rawHw['hint_1_method']?.toString() ?? '',
          hint2FirstStep: rawHw['hint_2_first_step']?.toString() ?? '',
          fullSolutionLatex: rawHw['full_solution_latex']?.toString() ?? '',
          verification: ver,
        ),
      );
    }

    final now = DateTime.now().toUtc();
    return StudyBundle(
      id: 'bundle_${now.millisecondsSinceEpoch}',
      noteId: noteId,
      provider: provider,
      courseName: data['course_name']?.toString().trim().isNotEmpty == true
          ? data['course_name'].toString()
          : courseName,
      generatedAt: now,
      feynmanSummary: strList('feynman_summary'),
      keyExamplesAndProofs: strList('key_examples_and_proofs'),
      boardErrorFlags: (data['board_error_flags'] as List<dynamic>? ??
              const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(BoardErrorFlag.fromJson)
          .toList(),
      socraticHomeworks: homeworks,
      confusedExplanations: strList('confused_explanations'),
      formulasAndTheorems: strList('formulas_and_theorems'),
      matchedPastQuestions: strList('matched_past_questions'),
      activeRecallCards: (data['active_recall_cards'] as List<dynamic>? ??
              const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(ActiveRecallCard.fromJson)
          .toList(),
      examTraps: strList('exam_traps'),
      lmsBriefing: strList('lms_briefing'),
      notebookLmUrl: notebookLmUrl ?? data['notebooklm_url']?.toString(),
      diffSavingsPercent: diffSavingsPercent,
    );
  }

  static String latexToTurkishSpeech(String text) {
    var out = text.replaceAll(r'$$', '').replaceAll(r'$', '');
    out = out.replaceAllMapped(
      RegExp(r'\\frac\{([^}]+)\}\{([^}]+)\}'),
      (Match m) => '${m[1]} bölü ${m[2]}',
    );
    out = out.replaceAllMapped(
      RegExp(r'\\sqrt\{([^}]+)\}'),
      (Match m) => 'karekök ${m[1]}',
    );
    const map = <String, String>{
      r'\int': 'integral ',
      r'\sum': 'toplam ',
      r'\lim': 'limit ',
      r'\infty': 'sonsuz ',
      r'\lambda': 'lambda ',
      r'\alpha': 'alfa ',
      r'\beta': 'beta ',
      r'\theta': 'teta ',
      r'\Delta': 'delta ',
      r'\pi': 'pi ',
      r'\cdot': ' çarpı ',
      r'\times': ' çarpı ',
      '^2': ' kare',
      '^3': ' küp',
    };
    map.forEach((String k, String v) => out = out.replaceAll(k, v));
    out = out.replaceAll(RegExp(r'\\[a-zA-Z]+'), '');
    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String buildPodcastScript(StudyBundle bundle) {
    final parts = <String>[
      'StudySync sesli özetine hoş geldin. Dersimiz: ${bundle.courseName}.',
    ];
    if (bundle.feynman_summary_nonempty) {
      parts.add('Üç cümlede dersin özü:');
      for (var i = 0; i < bundle.feynmanSummary.take(3).length; i++) {
        parts.add('${i + 1}. ${latexToTurkishSpeech(bundle.feynmanSummary[i])}');
      }
    }
    if (bundle.formulasAndTheorems.isNotEmpty) {
      parts.add('Günün temel formülleri:');
      for (final String f in bundle.formulasAndTheorems.take(3)) {
        parts.add(latexToTurkishSpeech(f));
      }
    }
    if (bundle.socraticHomeworks.isNotEmpty) {
      parts.add(
        'Bugün yeşil işaretli ${bundle.socraticHomeworks.length} ödev var. '
        'İlk ipucu: ${latexToTurkishSpeech(bundle.socraticHomeworks.first.hint1Method)}',
      );
    }
    if (bundle.examTraps.isNotEmpty) {
      parts.add('Sınav tuzağı uyarısı: ${latexToTurkishSpeech(bundle.examTraps.first)}');
    }
    parts.add('İyi çalışmalar!');
    return parts.join('\n\n');
  }

  static String formatAnkiTsv(List<ActiveRecallCard> cards) {
    final buf = StringBuffer()
      ..writeln('#separator:tab')
      ..writeln('#html:true')
      ..writeln('#tags column:3');
    for (final ActiveRecallCard c in cards) {
      final f = c.front.replaceAll('\t', ' ').replaceAll('\n', '<br>').trim();
      final backRaw = c.examTrapWarning != null
          ? '${c.back}<br><b>Sınav Tuzağı:</b> ${c.examTrapWarning}'
          : c.back;
      final b = backRaw.replaceAll('\t', ' ').replaceAll('\n', '<br>').trim();
      final tags = c.tags.map((String t) => t.replaceAll(' ', '_')).join(' ');
      buf.writeln('$f\t$b\t$tags');
    }
    return buf.toString();
  }

  static String formatStudyMarkdown(StudyBundle bundle) {
    final buf = StringBuffer()
      ..writeln('# ${bundle.courseName} — StudySync Özeti')
      ..writeln();
    if (bundle.feynmanSummary.isNotEmpty) {
      buf.writeln('## Feynman Özeti');
      for (final String s in bundle.feynmanSummary) {
        buf.writeln('- $s');
      }
      buf.writeln();
    }
    if (bundle.socraticHomeworks.isNotEmpty) {
      buf.writeln('## Yeşil Ödevler');
      for (final SocraticHomework hw in bundle.socraticHomeworks) {
        buf.writeln('### Sayfa ${hw.sourcePage}: ${hw.problemSummary}');
        buf.writeln('- İpucu 1: ${hw.hint1Method}');
        buf.writeln('- İpucu 2: ${hw.hint2FirstStep}');
        buf.writeln('- Çözüm: ${hw.fullSolutionLatex}');
        buf.writeln();
      }
    }
    if (bundle.formulasAndTheorems.isNotEmpty) {
      buf.writeln('## Formüller ve Teoremler');
      for (final String f in bundle.formulasAndTheorems) {
        buf.writeln('- $f');
      }
    }
    return buf.toString().trim();
  }
}

extension _BundleHelpers on StudyBundle {
  bool get feynman_summary_nonempty => feynmanSummary.isNotEmpty;
}

import 'dart:convert';

import '../models/studysync_models.dart';
import 'local_bundle_parser.dart';
import 'on_device_lms_fetcher.dart';

class DirectGeminiException implements Exception {
  const DirectGeminiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Tabletten doğrudan Google AI Studio (Ücretsiz Gemini API) çağrısı yapar.
class DirectGeminiClient {
  DirectGeminiClient({HttpExecutor? executor})
      : _executor = executor ?? defaultDartIoHttpExecutor;

  final HttpExecutor _executor;

  String selectModel(List<ParsedPage> selectedPages) {
    final hasHeavy = selectedPages.any(
      (ParsedPage p) =>
          p.imageBytesB64 != null ||
          p.annotations.any(
            (SemanticAnnotation a) =>
                a.role == SemanticRole.homeworkTask ||
                a.role == SemanticRole.confusedExplain ||
                a.role == SemanticRole.formulaTheorem,
          ),
    );
    return hasHeavy || selectedPages.length >= 3
        ? 'gemini-2.5-pro'
        : 'gemini-2.5-flash';
  }

  Future<StudyBundle> synthesize({
    required String apiKey,
    required ParsedNotebook notebook,
    required List<ParsedPage> selectedPages,
    List<LmsAnnouncement> announcements = const <LmsAnnouncement>[],
    double diffSavingsPercent = 0.0,
    bool socratic = true,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const DirectGeminiException(
        'Gemini API anahtarı ayarlı değil. Ayarlar sekmesinden ücretsiz AI Studio anahtarı girebilirsiniz.',
      );
    }

    final model = selectModel(selectedPages);
    final prompt = LocalBundleParser.buildSynthesisPrompt(
      notebook,
      selectedPages,
      announcements,
      socratic: socratic,
    );

    final parts = <Map<String, dynamic>>[
      <String, dynamic>{'text': prompt},
    ];
    for (final ParsedPage p in selectedPages) {
      if (p.imageBytesB64 != null && p.imageBytesB64!.isNotEmpty) {
        parts.add(<String, dynamic>{
          'inlineData': <String, dynamic>{
            'mimeType': 'image/jpeg',
            'data': p.imageBytesB64,
          },
        });
      }
    }

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${apiKey.trim()}',
    );
    final payload = jsonEncode(<String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{'parts': parts},
      ],
      'generationConfig': <String, dynamic>{
        'responseMimeType': 'application/json',
      },
    });

    final resp = await _executor(
      'POST',
      uri,
      const <String, String>{'Content-Type': 'application/json'},
      payload,
    );
    if (resp.statusCode >= 400) {
      throw DirectGeminiException(
        'Gemini API hatası (HTTP ${resp.statusCode}): ${resp.body}',
      );
    }

    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final candidates =
        decoded['candidates'] as List<dynamic>? ?? const <dynamic>[];
    if (candidates.isEmpty) {
      throw const DirectGeminiException('Gemini boş yanıt döndürdü.');
    }
    final first = candidates.first as Map<String, dynamic>;
    final content = first['content'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final respParts = content['parts'] as List<dynamic>? ?? const <dynamic>[];
    final text = respParts
        .whereType<Map<String, dynamic>>()
        .map((Map<String, dynamic> p) => p['text']?.toString() ?? '')
        .join('\n')
        .trim();

    return LocalBundleParser.parseBundleFromText(
      text,
      courseName: notebook.effectiveCourseName,
      noteId: notebook.notebookId,
      provider: 'gemini_api ($model)',
      diffSavingsPercent: diffSavingsPercent,
    );
  }
}

import 'dart:async';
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
        ? 'gemini-3.6-flash'
        : 'gemini-3.5-flash-lite';
  }

  List<String> _fallbackChain(String primaryModel) {
    if (primaryModel == 'gemini-3.6-flash') {
      return const <String>[
        'gemini-3.6-flash',
        'gemini-3.5-flash',
        'gemini-3.5-flash-lite',
        'gemini-flash-lite-latest',
      ];
    }
    return const <String>[
      'gemini-3.5-flash-lite',
      'gemini-3.5-flash',
      'gemini-flash-lite-latest',
    ];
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

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'x-goog-api-key': apiKey.trim(),
    };
    final payload = jsonEncode(<String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{'parts': parts},
      ],
      'generationConfig': <String, dynamic>{
        'responseMimeType': 'application/json',
      },
    });

    Future<HttpResponseData> sendForModel(String modelName) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$modelName:generateContent',
      );
      return _executor('POST', uri, headers, payload);
    }

    final candidatesToTry = _fallbackChain(selectModel(selectedPages));
    var activeModel = candidatesToTry.first;
    HttpResponseData resp = const HttpResponseData(statusCode: 0, body: '');
    for (final String modelCandidate in candidatesToTry) {
      activeModel = modelCandidate;
      try {
        resp = await sendForModel(modelCandidate);
      } on TimeoutException {
        if (modelCandidate == candidatesToTry.last) rethrow;
        continue;
      }
      if (resp.statusCode < 400) break;
      if (resp.statusCode != 404 &&
          resp.statusCode != 429 &&
          resp.statusCode != 503) {
        break;
      }
    }
    if (resp.statusCode >= 400) {
      throw DirectGeminiException(
        'Gemini API hatası (HTTP ${resp.statusCode}): ${resp.body}',
      );
    }

    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final promptFeedback = decoded['promptFeedback'];
    if (promptFeedback is Map<String, dynamic>) {
      final blockReason =
          promptFeedback['blockReason']?.toString().trim() ?? '';
      if (blockReason.isNotEmpty) {
        throw DirectGeminiException(
          'Gemini isteği güvenlik filtresi nedeniyle engellendi ($blockReason).',
        );
      }
    }

    final candidates =
        decoded['candidates'] as List<dynamic>? ?? const <dynamic>[];
    if (candidates.isEmpty) {
      throw const DirectGeminiException('Gemini boş yanıt döndürdü.');
    }
    final first = candidates.first as Map<String, dynamic>;
    final finishReason =
        first['finishReason']?.toString().trim().toUpperCase() ?? '';
    const blockedFinishReasons = <String>{
      'SAFETY',
      'RECITATION',
      'PROHIBITED_CONTENT',
      'BLOCKLIST',
      'SPII',
    };
    if (blockedFinishReasons.contains(finishReason)) {
      throw DirectGeminiException(
        'Gemini yanıtı güvenlik/politika nedeniyle durduruldu ($finishReason).',
      );
    }

    final content =
        first['content'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final respParts = (content['parts'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .toList();
    final filteredTexts = respParts
        .where((Map<String, dynamic> p) => p['thought'] != true)
        .map((Map<String, dynamic> p) => p['text']?.toString() ?? '')
        .where((String t) => t.trim().isNotEmpty)
        .toList();
    final effectiveTexts = filteredTexts.isNotEmpty
        ? filteredTexts
        : respParts
            .map((Map<String, dynamic> p) => p['text']?.toString() ?? '')
            .where((String t) => t.trim().isNotEmpty)
            .toList();
    final text = effectiveTexts.join('\n').trim();
    if (text.isEmpty) {
      throw const DirectGeminiException(
        'Gemini geçerli metin yanıtı döndürmedi.',
      );
    }

    return LocalBundleParser.parseBundleFromText(
      text,
      courseName: notebook.effectiveCourseName,
      noteId: notebook.notebookId,
      provider: 'gemini_api ($activeModel)',
      diffSavingsPercent: diffSavingsPercent,
    );
  }
}

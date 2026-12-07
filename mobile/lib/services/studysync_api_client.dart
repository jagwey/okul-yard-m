import 'dart:convert';

import '../models/studysync_models.dart';
import 'on_device_lms_fetcher.dart';

/// Stateless StudySync FastAPI arka ucuyla haberleşen istemci.
class StudySyncApiClient {
  StudySyncApiClient({
    required this.baseUrl,
    HttpExecutor? executor,
  }) : _executor = executor ?? defaultDartIoHttpExecutor;

  final String baseUrl;
  final HttpExecutor _executor;

  Uri _uri(String path) {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$cleanBase$path');
  }

  Future<bool> checkHealth() async {
    final resp = await _executor('GET', _uri('/health'), const <String, String>{}, null);
    if (resp.statusCode != 200) return false;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return data['status'] == 'ok';
  }

  Future<List<UniversityConfig>> fetchUniversities() async {
    final resp = await _executor(
      'GET',
      _uri('/v1/universities'),
      const <String, String>{},
      null,
    );
    if (resp.statusCode >= 400) {
      throw Exception('Üniversiteler alınamadı (HTTP ${resp.statusCode})');
    }
    final list = jsonDecode(resp.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(UniversityConfig.fromJson)
        .toList();
  }

  Future<VerificationResult> verifyMath({
    required String lhs,
    required String rhs,
    String variable = 'x',
  }) async {
    final resp = await _executor(
      'POST',
      _uri('/v1/verify-math'),
      const <String, String>{'Content-Type': 'application/json'},
      jsonEncode(<String, String>{'lhs': lhs, 'rhs': rhs, 'variable': variable}),
    );
    return VerificationResult.fromJson(
      jsonDecode(resp.body) as Map<String, dynamic>,
    );
  }

  Future<StudyBundle> ingestResponse({
    required String responseText,
    required String courseName,
    String? notebookLmUrl,
    bool socratic = true,
  }) async {
    final resp = await _executor(
      'POST',
      _uri('/v1/ingest'),
      const <String, String>{'Content-Type': 'application/json'},
      jsonEncode(<String, dynamic>{
        'response_text': responseText,
        'course_name': courseName,
        'socratic': socratic,
        if (notebookLmUrl != null) 'notebooklm_url': notebookLmUrl,
      }),
    );
    if (resp.statusCode >= 400) {
      throw Exception('Ingest başarısız (HTTP ${resp.statusCode})');
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    return StudyBundle.fromJson(decoded['bundle'] as Map<String, dynamic>);
  }
}

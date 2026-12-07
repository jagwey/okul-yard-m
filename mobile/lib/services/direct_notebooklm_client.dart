import 'dart:convert';

import '../models/studysync_models.dart';
import 'local_bundle_parser.dart';
import 'on_device_lms_fetcher.dart';

class NotebookLmException implements Exception {
  const NotebookLmException(this.message, {this.statusCode = 0});
  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

class NotebookPushResult {
  const NotebookPushResult({
    required this.notebookName,
    required this.notebookId,
    required this.notebookUrl,
    required this.sourceState,
    required this.recommendedPrompt,
  });

  final String notebookName;
  final String notebookId;
  final String notebookUrl;
  final String sourceState;
  final String recommendedPrompt;
}

/// Resmi Google Gemini Notebook API (`notebook.googleapis.com/v1`) istemcisi.
class DirectNotebookLmClient {
  DirectNotebookLmClient({
    HttpExecutor? executor,
    Future<void> Function(Duration)? sleepFn,
  })  : _executor = executor ?? defaultDartIoHttpExecutor,
        _sleep = sleepFn ?? Future<void>.delayed;

  final HttpExecutor _executor;
  final Future<void> Function(Duration) _sleep;

  static const String _apiRoot = 'https://notebook.googleapis.com/v1';

  Map<String, String> _headers(String token, String? projectId) {
    return <String, String>{
      'Authorization': 'Bearer ${token.trim()}',
      'Content-Type': 'application/json',
      if (projectId != null && projectId.trim().isNotEmpty)
        'x-goog-user-project': projectId.trim(),
    };
  }

  NotebookLmException _translateError(int status, String body) {
    if (status == 403 && body.contains('WORKSPACE_ACCOUNT_NOT_SUPPORTED')) {
      return const NotebookLmException(
        'Resmi Gemini Notebook API şu an @okul.edu.tr Google Workspace hesaplarını desteklemiyor. '
        'Lütfen kişisel @gmail.com hesabınızın OAuth tokenını kullanın.',
        statusCode: 403,
      );
    }
    if (status == 404 && body.contains('Account not found')) {
      return const NotebookLmException(
        'Bu Google hesabı henüz notebook.google adresine giriş yapmamış. '
        'Tarayıcıdan notebook.google sayfasını bir kez açıp tekrar deneyin.',
        statusCode: 404,
      );
    }
    if (status == 401 || status == 403) {
      return NotebookLmException(
        'OAuth2 yetkilendirme hatası (HTTP $status). Token süresi dolmuş olabilir.',
        statusCode: status,
      );
    }
    return NotebookLmException(
      'Gemini Notebook API hatası (HTTP $status): $body',
      statusCode: status,
    );
  }

  Future<List<Map<String, dynamic>>> listNotebooks({
    required String accessToken,
    String? projectId,
  }) async {
    final resp = await _executor(
      'GET',
      Uri.parse('$_apiRoot/notebooks?pageSize=50'),
      _headers(accessToken, projectId),
      null,
    );
    if (resp.statusCode >= 400) {
      throw _translateError(resp.statusCode, resp.body);
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final raw = decoded['notebooks'] as List<dynamic>? ?? const <dynamic>[];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  Future<Map<String, dynamic>> findOrCreateNotebook({
    required String accessToken,
    required String displayName,
    String? projectId,
  }) async {
    final existing = await listNotebooks(
      accessToken: accessToken,
      projectId: projectId,
    );
    final targetLower = displayName.trim().toLowerCase();
    for (final Map<String, dynamic> nb in existing) {
      final name =
          (nb['displayName'] ?? nb['display_name'] ?? '').toString().trim();
      if (name.toLowerCase() == targetLower) {
        return nb;
      }
    }

    final resp = await _executor(
      'POST',
      Uri.parse('$_apiRoot/notebooks'),
      _headers(accessToken, projectId),
      jsonEncode(<String, String>{'display_name': displayName.trim()}),
    );
    if (resp.statusCode >= 400) {
      throw _translateError(resp.statusCode, resp.body);
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<NotebookPushResult> pushNote({
    required String accessToken,
    String? projectId,
    required ParsedNotebook notebook,
    required List<ParsedPage> selectedPages,
    List<LmsAnnouncement> announcements = const <LmsAnnouncement>[],
    Future<String?> Function()? onRefreshToken,
  }) async {
    var currentToken = accessToken.trim();
    if (currentToken.isEmpty && onRefreshToken != null) {
      currentToken = (await onRefreshToken())?.trim() ?? '';
    }
    if (currentToken.isEmpty) {
      throw const NotebookLmException(
        'Gemini Notebook OAuth tokenı girilmedi. Ayarlar sekmesinden ekleyebilirsiniz.',
      );
    }

    var refreshedOnce = false;

    Future<HttpResponseData> executeAuth(
      String method,
      Uri uri,
      String? body,
    ) async {
      var resp = await _executor(
        method,
        uri,
        _headers(currentToken, projectId),
        body,
      );
      final canRetryAuth = !refreshedOnce &&
          onRefreshToken != null &&
          (resp.statusCode == 401 ||
              (resp.statusCode == 403 &&
                  !resp.body.contains('WORKSPACE_ACCOUNT_NOT_SUPPORTED')));
      if (canRetryAuth) {
        refreshedOnce = true;
        final nextToken = (await onRefreshToken())?.trim() ?? '';
        if (nextToken.isNotEmpty) {
          currentToken = nextToken;
          resp = await _executor(
            method,
            uri,
            _headers(currentToken, projectId),
            body,
          );
        }
      }
      return resp;
    }

    final course = notebook.effectiveCourseName;
    final listResp = await executeAuth(
      'GET',
      Uri.parse('$_apiRoot/notebooks?pageSize=50'),
      null,
    );
    if (listResp.statusCode >= 400) {
      throw _translateError(listResp.statusCode, listResp.body);
    }
    final listDecoded = jsonDecode(listResp.body) as Map<String, dynamic>;
    final existing =
        (listDecoded['notebooks'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();

    Map<String, dynamic>? nb;
    final targetLower = course.trim().toLowerCase();
    for (final Map<String, dynamic> item in existing) {
      final name =
          (item['displayName'] ?? item['display_name'] ?? '').toString().trim();
      if (name.toLowerCase() == targetLower) {
        nb = item;
        break;
      }
    }
    if (nb == null) {
      final createNbResp = await executeAuth(
        'POST',
        Uri.parse('$_apiRoot/notebooks'),
        jsonEncode(<String, String>{'display_name': course.trim()}),
      );
      if (createNbResp.statusCode >= 400) {
        throw _translateError(createNbResp.statusCode, createNbResp.body);
      }
      nb = jsonDecode(createNbResp.body) as Map<String, dynamic>;
    }

    final nbName = nb['name']?.toString() ?? '';
    final nbId = nbName.contains('/') ? nbName.split('/').last : nbName;

    final markdown = LocalBundleParser.buildContextMarkdown(
      notebook,
      selectedPages,
      announcements,
    );
    final createResp = await executeAuth(
      'POST',
      Uri.parse('$_apiRoot/${nbName.replaceFirst(RegExp(r"^/"), "")}/sources'),
      jsonEncode(<String, dynamic>{
        'display_name': '$course — StudySync Notları',
        'mime_type': 'text/markdown',
        'text_content': <String, String>{'content': markdown},
      }),
    );
    if (createResp.statusCode >= 400) {
      throw _translateError(createResp.statusCode, createResp.body);
    }

    final createdSrc = jsonDecode(createResp.body) as Map<String, dynamic>;
    final srcName = createdSrc['name']?.toString() ?? '';
    var finalState = createdSrc['state']?.toString() ?? 'PROCESSING';

    if (srcName.isNotEmpty && finalState != 'ACTIVE') {
      for (var attempt = 0; attempt < 8; attempt++) {
        await _sleep(const Duration(seconds: 1));
        final pollResp = await executeAuth(
          'GET',
          Uri.parse('$_apiRoot/${srcName.replaceFirst(RegExp(r"^/"), "")}'),
          null,
        );
        if (pollResp.statusCode >= 400) break;
        final polled = jsonDecode(pollResp.body) as Map<String, dynamic>;
        finalState = polled['state']?.toString().toUpperCase() ?? finalState;
        if (finalState == 'ACTIVE' || finalState == 'FAILED') break;
      }
    }

    final prompt = LocalBundleParser.buildSynthesisPrompt(
      notebook,
      selectedPages,
      announcements,
    );
    final rawUrl =
        (nb['webUri'] ?? nb['notebookUrl'] ?? nb['url'])?.toString().trim() ??
            '';
    final notebookUrl = rawUrl.isNotEmpty
        ? rawUrl
        : 'https://notebook.google/notebook/$nbId';

    return NotebookPushResult(
      notebookName: nbName,
      notebookId: nbId,
      notebookUrl: notebookUrl,
      sourceState: finalState,
      recommendedPrompt: prompt,
    );
  }
}

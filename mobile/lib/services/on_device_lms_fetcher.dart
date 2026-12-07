import 'dart:convert';
import 'dart:io';

import '../models/studysync_models.dart';

class HttpResponseData {
  const HttpResponseData({
    required this.statusCode,
    this.headers = const <String, String>{},
    required this.body,
  });

  final int statusCode;
  final Map<String, String> headers;
  final String body;
}

typedef HttpExecutor = Future<HttpResponseData> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
);

class LmsSessionExpiredException implements Exception {
  const LmsSessionExpiredException({
    required this.loginUrl,
    required this.universityId,
    required this.message,
  });

  final String loginUrl;
  final String universityId;
  final String message;

  @override
  String toString() => 'LmsSessionExpiredException($universityId): $message';
}

class OnDeviceLmsSnapshot {
  const OnDeviceLmsSnapshot({
    required this.universityId,
    required this.announcements,
    required this.deadlines,
    required this.fetchedAt,
  });

  final String universityId;
  final List<LmsAnnouncement> announcements;
  final List<LmsDeadline> deadlines;
  final DateTime fetchedAt;
}

Future<HttpResponseData> defaultDartIoHttpExecutor(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20);
  try {
    final req = await client.openUrl(method, uri);
    req.followRedirects = false;
    headers.forEach((String k, String v) => req.headers.set(k, v));
    if (body != null) {
      final bodyBytes = utf8.encode(body);
      req.headers.contentLength = bodyBytes.length;
      req.add(bodyBytes);
    }
    final resp = await req.close().timeout(const Duration(seconds: 90));
    final respBody = await const Utf8Decoder(allowMalformed: true)
        .bind(resp)
        .join()
        .timeout(const Duration(seconds: 90));
    final outHeaders = <String, String>{};
    resp.headers.forEach((String name, List<String> values) {
      outHeaders[name.toLowerCase()] = values.join(', ');
    });
    return HttpResponseData(
      statusCode: resp.statusCode,
      headers: outHeaders,
      body: respBody,
    );
  } finally {
    client.close();
  }
}

/// Okul LMS verisini doğrudan öğrenci cihazının IP'si ve WebView çerezleriyle çeker.
class OnDeviceLmsFetcher {
  OnDeviceLmsFetcher({HttpExecutor? executor})
      : _executor = executor ?? defaultDartIoHttpExecutor;

  final HttpExecutor _executor;

  static final RegExp _trDeadlineRe = RegExp(
    r'(\d{1,2})[./-](\d{1,2})[./-](20\d{2})(?:\s*(?:saat\s*)?(\d{1,2})[:.](\d{2}))?',
  );

  static List<LmsDeadline> extractDeadlines(
    String title,
    String body, {
    String course = '',
    String? url,
  }) {
    final combined = '$title\n$body';
    final lower = combined.toLowerCase();
    final kind = lower.contains('vize')
        ? 'midterm'
        : (lower.contains('final')
            ? 'final'
            : (lower.contains('quiz')
                ? 'quiz'
                : (lower.contains('ödev') ||
                        lower.contains('odev') ||
                        lower.contains('teslim')
                    ? 'homework'
                    : 'other')));

    final out = <LmsDeadline>[];
    for (final RegExpMatch m in _trDeadlineRe.allMatches(combined)) {
      final day = int.tryParse(m.group(1) ?? '');
      final month = int.tryParse(m.group(2) ?? '');
      final year = int.tryParse(m.group(3) ?? '');
      final hour = int.tryParse(m.group(4) ?? '23') ?? 23;
      final minute = int.tryParse(m.group(5) ?? '59') ?? 59;
      if (day == null || month == null || year == null) continue;
      if (month < 1 || month > 12 || day < 1 || day > 31) continue;
      out.add(
        LmsDeadline(
          title: title,
          course: course,
          dueAt: DateTime.utc(year, month, day, hour, minute),
          kind: kind,
          url: url,
        ),
      );
    }
    return out;
  }

  static bool _isSessionExpiredResponse(HttpResponseData resp) {
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      return true;
    }
    final location = (resp.headers['location'] ?? '').toLowerCase();
    if (resp.statusCode >= 300 &&
        resp.statusCode < 400 &&
        (location.contains('login') ||
            location.contains('cas') ||
            location.contains('shibboleth') ||
            location.contains('giris'))) {
      return true;
    }
    final bodyLower = resp.body.toLowerCase();
    if (bodyLower.contains('<html') &&
        (bodyLower.contains('type="password"') ||
            bodyLower.contains("type='password'") ||
            bodyLower.contains('/portal/login'))) {
      return true;
    }
    return false;
  }

  Future<OnDeviceLmsSnapshot> fetchRecent({
    required UniversityConfig config,
    required String cookieHeader,
    DateTime? now,
  }) async {
    final refNow = (now ?? DateTime.now()).toUtc();
    final cutoff = refNow.subtract(Duration(hours: config.lookbackHours));
    final headers = <String, String>{
      'Accept': 'application/json, text/html;q=0.9',
      if (cookieHeader.trim().isNotEmpty) 'Cookie': cookieHeader.trim(),
    };

    if (config.adapter == 'sakai') {
      final annPath =
          config.endpoints['announcements'] ?? '/direct/announcement/user.json';
      final annUri = Uri.parse(_joinUrl(config.baseUrl, annPath));
      final resp = await _executor('GET', annUri, headers, null);

      if (_isSessionExpiredResponse(resp)) {
        throw LmsSessionExpiredException(
          loginUrl: config.loginUrl,
          universityId: config.universityId,
          message:
              '${config.universityName} oturumu düştü (HTTP ${resp.statusCode}).',
        );
      }
      if (resp.statusCode >= 400) {
        throw HttpException('LMS isteği başarısız: HTTP ${resp.statusCode}');
      }

      final dynamic decoded;
      try {
        decoded = jsonDecode(resp.body);
      } on FormatException {
        throw LmsSessionExpiredException(
          loginUrl: config.loginUrl,
          universityId: config.universityId,
          message: 'JSON yerine login sayfası alındı; yeniden giriş gerekli.',
        );
      }

      final rawList = (decoded is Map<String, dynamic>)
          ? (decoded['announcement_collection'] as List<dynamic>? ??
              const <dynamic>[])
          : const <dynamic>[];

      final announcements = <LmsAnnouncement>[];
      final deadlines = <LmsDeadline>[];
      for (final dynamic item in rawList) {
        if (item is! Map<String, dynamic>) continue;
        final createdRaw = item['createdOn'];
        DateTime published = refNow;
        if (createdRaw is num) {
          final ms = createdRaw > 1e12
              ? createdRaw.toInt()
              : (createdRaw.toInt() * 1000);
          published = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
        } else if (createdRaw is String) {
          published = DateTime.tryParse(createdRaw)?.toUtc() ?? refNow;
        }
        if (published.isBefore(cutoff)) continue;

        final title = item['title']?.toString() ?? 'Duyuru';
        final body = item['body']?.toString() ?? '';
        final course = item['siteTitle']?.toString() ??
            item['siteId']?.toString() ??
            '';
        final url = item['entityURL']?.toString();

        announcements.add(
          LmsAnnouncement(
            announcementId: item['id']?.toString() ?? '',
            title: title,
            body: body,
            course: course,
            publishedAt: published,
            url: url,
          ),
        );
        deadlines.addAll(
          extractDeadlines(title, body, course: course, url: url),
        );
      }

      return OnDeviceLmsSnapshot(
        universityId: config.universityId,
        announcements: announcements,
        deadlines: deadlines,
        fetchedAt: refNow,
      );
    }

    // Generic / Moodle portalları için oturum kontrolü & duyuru başlık çıkarımı
    final path = config.endpoints['announcements'] ?? '/';
    final resp = await _executor(
      'GET',
      Uri.parse(_joinUrl(config.baseUrl, path)),
      headers,
      null,
    );
    if (_isSessionExpiredResponse(resp)) {
      throw LmsSessionExpiredException(
        loginUrl: config.loginUrl,
        universityId: config.universityId,
        message: '${config.universityName} oturumu yenilenmeli.',
      );
    }

    final announcements = <LmsAnnouncement>[];
    final deadlines = <LmsDeadline>[];
    final headingMatches = RegExp(
      r'<h[23][^>]*>(.*?)</h[23]>',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(resp.body);
    var idx = 0;
    for (final RegExpMatch m in headingMatches) {
      final cleanTitle =
          (m.group(1) ?? '').replaceAll(RegExp(r'<[^>]+>'), '').trim();
      if (cleanTitle.isEmpty) continue;
      idx++;
      announcements.add(
        LmsAnnouncement(
          announcementId: 'html-$idx',
          title: cleanTitle,
          course: config.universityName,
          publishedAt: refNow,
        ),
      );
      deadlines.addAll(
        extractDeadlines(cleanTitle, '', course: config.universityName),
      );
    }

    return OnDeviceLmsSnapshot(
      universityId: config.universityId,
      announcements: announcements,
      deadlines: deadlines,
      fetchedAt: refNow,
    );
  }

  static String _joinUrl(String baseUrl, String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return '$cleanBase$cleanPath';
  }
}

import 'dart:convert';

import 'on_device_lms_fetcher.dart';
import 'secure_vault.dart';

class GoogleOAuthException implements Exception {
  const GoogleOAuthException(this.message, {this.statusCode = 0});

  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

/// Google OAuth2 (ADC / Authorized User Refresh JSON) erişim jetonu yenileyicisi.
class GoogleOAuthTokenManager {
  GoogleOAuthTokenManager({
    required this.vault,
    HttpExecutor? executor,
    DateTime Function()? nowFn,
  })  : _executor = executor ?? defaultDartIoHttpExecutor,
        _nowFn = nowFn ?? (() => DateTime.now().toUtc());

  final SecureVault vault;
  final HttpExecutor _executor;
  final DateTime Function() _nowFn;

  static const String refreshTokenKey = 'google_oauth_refresh_token';
  static const String clientIdKey = 'google_oauth_client_id';
  static const String clientSecretKey = 'google_oauth_client_secret';
  static const String accessTokenExpiryKey = 'google_oauth_access_token_expiry';
  static const String notebookTokenKey = 'gemini_notebook_token';
  static const String driveTokenKey = 'google_drive_token';
  static const String gcpProjectIdKey = 'gcp_project_id';

  static const String _tokenEndpoint = 'https://oauth2.googleapis.com/token';

  Future<bool> hasRefreshCredentials() async {
    final refreshToken = (await vault.getSecret(refreshTokenKey))?.trim() ?? '';
    final clientId = (await vault.getSecret(clientIdKey))?.trim() ?? '';
    return refreshToken.isNotEmpty && clientId.isNotEmpty;
  }

  Future<String?> getValidAccessToken({
    required String fallbackTokenKey,
    bool forceRefresh = false,
  }) async {
    final refreshToken = (await vault.getSecret(refreshTokenKey))?.trim() ?? '';
    final clientId = (await vault.getSecret(clientIdKey))?.trim() ?? '';
    if (refreshToken.isEmpty || clientId.isEmpty) {
      return vault.getSecret(fallbackTokenKey);
    }

    if (!forceRefresh) {
      final existing = (await vault.getSecret(fallbackTokenKey))?.trim() ?? '';
      final expiryRaw =
          (await vault.getSecret(accessTokenExpiryKey))?.trim() ?? '';
      final expiry = DateTime.tryParse(expiryRaw)?.toUtc();
      final threshold = _nowFn().toUtc().add(const Duration(minutes: 2));
      if (existing.isNotEmpty && expiry != null && expiry.isAfter(threshold)) {
        return existing;
      }
    }

    final clientSecret = (await vault.getSecret(clientSecretKey))?.trim() ?? '';
    final params = <String, String>{
      'grant_type': 'refresh_token',
      'client_id': clientId,
      if (clientSecret.isNotEmpty) 'client_secret': clientSecret,
      'refresh_token': refreshToken,
    };

    final resp = await _executor(
      'POST',
      Uri.parse(_tokenEndpoint),
      const <String, String>{
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json',
      },
      Uri(queryParameters: params).query,
    );

    if (resp.statusCode >= 400) {
      throw GoogleOAuthException(
        'Google OAuth2 erişim jetonu yenilenemedi (HTTP ${resp.statusCode}): ${resp.body}',
        statusCode: resp.statusCode,
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(resp.body);
    } on FormatException {
      throw const GoogleOAuthException(
        'Google OAuth2 sunucusundan geçersiz JSON yanıtı alındı.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const GoogleOAuthException(
        'Google OAuth2 yanıtı beklenen biçimde değil.',
      );
    }

    final accessToken = decoded['access_token']?.toString().trim() ?? '';
    if (accessToken.isEmpty) {
      throw const GoogleOAuthException(
        'Google OAuth2 yanıtında access_token bulunamadı.',
      );
    }

    final expiresIn = (decoded['expires_in'] as num?)?.toInt() ?? 3600;
    final expiry = _nowFn().toUtc().add(Duration(seconds: expiresIn));

    await vault.putSecret(notebookTokenKey, accessToken);
    await vault.putSecret(driveTokenKey, accessToken);
    if (fallbackTokenKey != notebookTokenKey &&
        fallbackTokenKey != driveTokenKey) {
      await vault.putSecret(fallbackTokenKey, accessToken);
    }
    await vault.putSecret(accessTokenExpiryKey, expiry.toIso8601String());

    return accessToken;
  }

  Future<bool> importAuthorizedUserJson(String rawJson) async {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) return false;

    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      return false;
    }
    if (decoded is! Map<String, dynamic>) return false;

    final refreshToken = decoded['refresh_token']?.toString().trim() ?? '';
    final clientId = decoded['client_id']?.toString().trim() ?? '';
    final clientSecret = decoded['client_secret']?.toString().trim() ?? '';
    final quotaProjectId = decoded['quota_project_id']?.toString().trim() ?? '';

    if (refreshToken.isEmpty || clientId.isEmpty) {
      return false;
    }

    await vault.putSecret(refreshTokenKey, refreshToken);
    await vault.putSecret(clientIdKey, clientId);
    if (clientSecret.isNotEmpty) {
      await vault.putSecret(clientSecretKey, clientSecret);
    } else {
      await vault.deleteSecret(clientSecretKey);
    }

    if (quotaProjectId.isNotEmpty) {
      final existingProject =
          (await vault.getSecret(gcpProjectIdKey))?.trim() ?? '';
      if (existingProject.isEmpty) {
        await vault.putSecret(gcpProjectIdKey, quotaProjectId);
      }
    }

    final token = await getValidAccessToken(
      fallbackTokenKey: notebookTokenKey,
      forceRefresh: true,
    );
    return token != null && token.trim().isNotEmpty;
  }
}

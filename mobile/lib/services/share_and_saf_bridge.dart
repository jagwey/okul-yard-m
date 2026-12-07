import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/studysync_models.dart';

class SafScannedFile {
  const SafScannedFile({
    required this.path,
    required this.relativePath,
    required this.displayName,
  });

  final String path;
  final String relativePath;
  final String displayName;
}

/// Android Share Target, Dosya/SAF Seçici, Native Parser, WebView ve Otomasyon köprüsü.
class ShareAndSafBridge {
  ShareAndSafBridge({
    MethodChannel? filesChannel,
    MethodChannel? webViewChannel,
    MethodChannel? automationChannel,
  })  : _filesChannel =
            filesChannel ?? const MethodChannel('com.studysync/files'),
        _webViewChannel =
            webViewChannel ?? const MethodChannel('com.studysync/lms_webview'),
        _automationChannel =
            automationChannel ?? const MethodChannel('com.studysync/automation');

  final MethodChannel _filesChannel;
  final MethodChannel _webViewChannel;
  final MethodChannel _automationChannel;

  Future<List<String>> consumeSharedFiles() async {
    try {
      final result =
          await _filesChannel.invokeMethod<List<dynamic>>('consumeSharedFiles');
      return (result ?? const <dynamic>[])
          .map((dynamic e) => e.toString())
          .toList();
    } on MissingPluginException {
      return const <String>[];
    }
  }

  Future<String?> pickNoteFile() async {
    try {
      return await _filesChannel.invokeMethod<String>('pickNoteFile');
    } on MissingPluginException {
      return null;
    }
  }

  Future<String?> pickSafDirectory() async {
    try {
      return await _filesChannel.invokeMethod<String>('pickSafDirectory');
    } on MissingPluginException {
      return null;
    }
  }

  Future<List<String>> scanSafDirectory(
    String treeUri, {
    String? keyword,
  }) async {
    try {
      final res = await _filesChannel.invokeMethod<List<dynamic>>(
        'scanSafDirectory',
        <String, String>{
          'treeUri': treeUri,
          'keyword': keyword ?? '',
        },
      );
      return (res ?? const <dynamic>[])
          .map((dynamic e) => e.toString())
          .toList();
    } on MissingPluginException {
      return const <String>[];
    }
  }

  Future<List<SafScannedFile>> scanSafDirectoryEntries(
    String treeUri, {
    String? keyword,
  }) async {
    try {
      final res = await _filesChannel.invokeMethod<List<dynamic>>(
        'scanSafDirectoryEntries',
        <String, String>{
          'treeUri': treeUri,
          'keyword': keyword ?? '',
        },
      );
      if (res != null) {
        final entries = <SafScannedFile>[];
        for (final dynamic item in res) {
          if (item is Map) {
            final path = item['path']?.toString() ?? '';
            if (path.isEmpty) continue;
            final rel = item['relativePath']?.toString() ?? path;
            final disp = item['displayName']?.toString() ??
                path.split(RegExp(r'[/\\]')).last;
            entries.add(
              SafScannedFile(
                path: path,
                relativePath: rel,
                displayName: disp,
              ),
            );
          } else if (item is String && item.isNotEmpty) {
            entries.add(
              SafScannedFile(
                path: item,
                relativePath: item,
                displayName: item.split(RegExp(r'[/\\]')).last,
              ),
            );
          }
        }
        return entries;
      }
    } on MissingPluginException {
      // Fallback to scanSafDirectory below
    } on FlutterError {
      // Unit testlerde binding baslatilmamissa scanSafDirectory yedeğine dus
    }
    final paths = await scanSafDirectory(treeUri, keyword: keyword);
    return paths
        .map(
          (String p) => SafScannedFile(
            path: p,
            relativePath: p,
            displayName: p.split(RegExp(r'[/\\]')).last,
          ),
        )
        .toList();
  }

  Future<String?> saveTempFile(String filename, String bytesBase64) async {
    try {
      return await _filesChannel.invokeMethod<String>(
        'saveTempFile',
        <String, String>{
          'filename': filename,
          'bytesBase64': bytesBase64,
        },
      );
    } on MissingPluginException {
      return null;
    }
  }

  Future<ParsedNotebook?> parseNoteFile(
    String filePath, {
    String? overrideTitle,
    String? stableKey,
  }) async {
    try {
      final args = <String, String>{
        'filePath': filePath,
        if (overrideTitle != null) 'overrideTitle': overrideTitle,
        if (stableKey != null) 'stableKey': stableKey,
      };
      final rawJson = await _filesChannel.invokeMethod<String>(
        'parseNoteFile',
        args,
      );
      if (rawJson == null || rawJson.trim().isEmpty) return null;
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      return ParsedNotebook.fromJson(decoded);
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> syncNativeAutomations(List<NoteAutomationRule> rules) async {
    try {
      final encoded = jsonEncode(
        rules.map((NoteAutomationRule r) => r.toJson()).toList(),
      );
      await _automationChannel.invokeMethod<bool>(
        'syncRules',
        <String, String>{'rulesJson': encoded},
      );
    } on MissingPluginException {
      // Masaüstü veya widget test ortamı
    }
  }

  Future<bool> requestNotificationPermission() async {
    try {
      final granted = await _automationChannel
          .invokeMethod<bool>('requestNotificationPermission');
      return granted ?? true;
    } on MissingPluginException {
      return true;
    } on FlutterError {
      return true;
    }
  }

  Future<bool> canScheduleExactAlarms() async {
    try {
      final allowed = await _automationChannel
          .invokeMethod<bool>('canScheduleExactAlarms');
      return allowed ?? true;
    } on MissingPluginException {
      return true;
    } on FlutterError {
      return true;
    }
  }

  Future<void> openExactAlarmSettings() async {
    try {
      await _automationChannel.invokeMethod<bool>('openExactAlarmSettings');
    } on MissingPluginException {
      // Masaüstü veya widget test ortamı
    } on FlutterError {
      // Test ortamı
    }
  }

  void setOnWorkspaceUpdatedFromBackground(VoidCallback? listener) {
    try {
      if (listener == null) {
        _automationChannel.setMethodCallHandler(null);
        return;
      }
      _automationChannel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'onWorkspaceUpdated') {
          listener();
        }
      });
    } on FlutterError {
      // Test ortamı
    }
  }

  Future<void> shareText(String text, {String subject = 'StudySync'}) async {
    try {
      await _filesChannel.invokeMethod<bool>(
        'shareText',
        <String, String>{'text': text, 'subject': subject},
      );
    } on MissingPluginException {
      // Masaüstü/test ortamı
    }
  }

  Future<String> openLmsLoginWebView({
    required String loginUrl,
    required String baseUrl,
  }) async {
    try {
      final cookies = await _webViewChannel.invokeMethod<String>(
        'openLoginWebView',
        <String, String>{'loginUrl': loginUrl, 'baseUrl': baseUrl},
      );
      return cookies ?? '';
    } on MissingPluginException {
      return '';
    }
  }

  Future<String> openWebWorkspace({
    required String url,
    String title = 'Gemini / NotebookLM',
  }) async {
    try {
      final clip = await _webViewChannel.invokeMethod<String>(
        'openWebWorkspace',
        <String, String>{'url': url, 'title': title},
      );
      return clip ?? '';
    } on MissingPluginException {
      return '';
    }
  }

  Future<String> getCookiesForUrl(String url) async {
    try {
      final cookies = await _webViewChannel.invokeMethod<String>(
        'getCookiesForUrl',
        <String, String>{'url': url},
      );
      return cookies ?? '';
    } on MissingPluginException {
      return '';
    }
  }
}

import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/studysync_models.dart';

/// Android Share Target, Dosya/SAF Seçici, Native Parser ve WebView köprüsü.
class ShareAndSafBridge {
  ShareAndSafBridge({
    MethodChannel? filesChannel,
    MethodChannel? webViewChannel,
  })  : _filesChannel =
            filesChannel ?? const MethodChannel('com.studysync/files'),
        _webViewChannel =
            webViewChannel ?? const MethodChannel('com.studysync/lms_webview');

  final MethodChannel _filesChannel;
  final MethodChannel _webViewChannel;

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

  Future<List<String>> scanSafDirectory(String treeUri) async {
    try {
      final res = await _filesChannel.invokeMethod<List<dynamic>>(
        'scanSafDirectory',
        <String, String>{'treeUri': treeUri},
      );
      return (res ?? const <dynamic>[])
          .map((dynamic e) => e.toString())
          .toList();
    } on MissingPluginException {
      return const <String>[];
    }
  }

  Future<ParsedNotebook?> parseNoteFile(String filePath) async {
    try {
      final rawJson = await _filesChannel.invokeMethod<String>(
        'parseNoteFile',
        <String, String>{'filePath': filePath},
      );
      if (rawJson == null || rawJson.trim().isEmpty) return null;
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      return ParsedNotebook.fromJson(decoded);
    } on MissingPluginException {
      return null;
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

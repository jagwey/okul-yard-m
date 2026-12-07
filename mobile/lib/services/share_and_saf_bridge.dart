import 'package:flutter/services.dart';

/// Android Share Target (`ACTION_SEND`), SAF Klasör Seçici ve WebView oturum köprüsü.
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

  Future<String?> pickSafDirectory() async {
    try {
      return await _filesChannel.invokeMethod<String>('pickSafDirectory');
    } on MissingPluginException {
      return null;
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

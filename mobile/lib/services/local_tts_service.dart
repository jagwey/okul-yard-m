import 'package:flutter/services.dart';

/// Android yerleşik Türkçe `TextToSpeech` motoru köprüsü.
class LocalTtsService {
  LocalTtsService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.studysync/tts');

  final MethodChannel _channel;

  Future<void> speak(String text) async {
    try {
      await _channel.invokeMethod<bool>(
        'speak',
        <String, String>{'text': text},
      );
    } on MissingPluginException {
      // Test veya masaüstü ortamı
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } on MissingPluginException {
      // Test veya masaüstü ortamı
    }
  }
}

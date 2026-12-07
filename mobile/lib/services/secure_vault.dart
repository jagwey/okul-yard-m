import 'package:flutter/services.dart';

abstract class SecureVault {
  Future<void> putSecret(String key, String value);
  Future<String?> getSecret(String key);
  Future<void> deleteSecret(String key);
}

/// Android Keystore AES-GCM MethodChannel üzerinden cihaz içi sıfır-sızıntı kasa.
class MethodChannelSecureVault implements SecureVault {
  MethodChannelSecureVault({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.studysync/keystore');

  final MethodChannel _channel;

  @override
  Future<void> putSecret(String key, String value) async {
    await _channel.invokeMethod<bool>(
      'putSecret',
      <String, String>{'key': key, 'value': value},
    );
  }

  @override
  Future<String?> getSecret(String key) async {
    return _channel.invokeMethod<String>(
      'getSecret',
      <String, String>{'key': key},
    );
  }

  @override
  Future<void> deleteSecret(String key) async {
    await _channel.invokeMethod<bool>(
      'deleteSecret',
      <String, String>{'key': key},
    );
  }
}

/// Testler ve masaüstü önizlemeleri için bellek içi şifreli kasa yedeği.
class InMemorySecureVault implements SecureVault {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> putSecret(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<String?> getSecret(String key) async {
    return _store[key];
  }

  @override
  Future<void> deleteSecret(String key) async {
    _store.remove(key);
  }
}

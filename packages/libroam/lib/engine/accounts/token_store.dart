import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the access token.
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> delete();
}

/// Encrypts it with a key in Android Keystore.
final class SecureTokenStore implements TokenStore {
  const SecureTokenStore();

  static const _key = 'access_token';
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String token) => _storage.write(key: _key, value: token);

  @override
  Future<void> delete() => _storage.delete(key: _key);
}

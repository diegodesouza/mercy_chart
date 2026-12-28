import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Validates, hashes (salted SHA-256), and verifies 4-digit parental PINs.
class PinService {
  const PinService();

  static const int pinLength = 4;
  static const String defaultPin = '1234';
  static final RegExp _fourDigitsPattern = RegExp(r'^\d{4}$');
  static final Random _random = Random.secure();

  /// Returns whether [pin] consists of exactly 4 numeric digits.
  bool isValidPin(String pin) => _fourDigitsPattern.hasMatch(pin);

  /// Generates a salted SHA-256 hash encoded as `<saltHex>:<sha256Hex>`.
  ///
  /// Throws an [ArgumentError] if [pin] is not a 4-digit numeric string.
  String hashPin(String pin, {String? salt}) {
    if (!isValidPin(pin)) {
      throw ArgumentError.value(pin, 'pin', 'PIN must be exactly 4 digits.');
    }
    final resolvedSalt = salt ?? _generateSaltHex();
    final digest = _sha256Hex('$resolvedSalt:$pin');
    return '$resolvedSalt:$digest';
  }

  /// Verifies [pin] against a stored salted (`<salt>:<hash>`) or plain SHA-256
  /// hex digest using constant-time comparison.
  bool verifyPin(String pin, String? storedHash) {
    if (!isValidPin(pin) || storedHash == null || storedHash.isEmpty) {
      return false;
    }

    final separatorIndex = storedHash.indexOf(':');
    if (separatorIndex > 0) {
      final salt = storedHash.substring(0, separatorIndex);
      final expectedDigest = storedHash.substring(separatorIndex + 1);
      final actualDigest = _sha256Hex('$salt:$pin');
      return _constantTimeEquals(actualDigest, expectedDigest);
    }

    final actualDigest = _sha256Hex(pin);
    return _constantTimeEquals(actualDigest, storedHash);
  }

  static String _sha256Hex(String input) {
    return sha256.convert(utf8.encode(input)).toString();
  }

  static String _generateSaltHex() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

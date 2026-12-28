import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Signs and verifies HS256 JSON Web Tokens for parent authentication.
class JwtService {
  const JwtService({this.secret = defaultSecret});

  static const String defaultSecret =
      'mercy-chart-local-jwt-secret-change-in-production';
  static const int tokenLifetimeDays = 30;
  static const Duration tokenLifetime = Duration(days: tokenLifetimeDays);

  final String secret;

  /// Issues a JWT valid for [tokenLifetimeDays] (30 days) from [issuedAt].
  String issueToken({
    required String userId,
    required String email,
    required String familyId,
    required DateTime issuedAt,
  }) {
    final issuedSeconds = issuedAt.toUtc().millisecondsSinceEpoch ~/ 1000;
    final expiresSeconds =
        issuedSeconds + const Duration(days: tokenLifetimeDays).inSeconds;
    final header = {'alg': 'HS256', 'typ': 'JWT'};
    final payload = {
      'sub': userId,
      'email': email,
      'familyId': familyId,
      'iat': issuedSeconds,
      'exp': expiresSeconds,
    };
    final encodedHeader = _base64UrlEncode(jsonEncode(header));
    final encodedPayload = _base64UrlEncode(jsonEncode(payload));
    final signingInput = '$encodedHeader.$encodedPayload';
    final signature = _base64UrlEncodeBytes(
      Hmac(
        sha256,
        utf8.encode(secret),
      ).convert(utf8.encode(signingInput)).bytes,
    );
    return '$signingInput.$signature';
  }

  /// Decodes and verifies [token]. Returns `null` when malformed, tampered
  /// with, or expired at [now].
  Map<String, dynamic>? verifyToken(String token, {DateTime? now}) {
    final parts = token.split('.');
    if (parts.length != 3) {
      return null;
    }
    final signingInput = '${parts[0]}.${parts[1]}';
    final expectedSignature = _base64UrlEncodeBytes(
      Hmac(
        sha256,
        utf8.encode(secret),
      ).convert(utf8.encode(signingInput)).bytes,
    );
    if (!_constantTimeEquals(expectedSignature, parts[2])) {
      return null;
    }

    try {
      final decoded = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final exp = decoded['exp'];
      if (exp is! num) {
        return null;
      }
      final reference = (now ?? DateTime.now()).toUtc();
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(
        exp.toInt() * 1000,
        isUtc: true,
      );
      if (!reference.isBefore(expiresAt)) {
        return null;
      }
      return decoded;
    } on Object {
      return null;
    }
  }

  /// Returns the token expiry when [token] is structurally valid, even if
  /// expired, or `null` when malformed.
  DateTime? expiresAtOf(String token) {
    final parts = token.split('.');
    if (parts.length != 3) {
      return null;
    }
    try {
      final decoded = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final exp = decoded['exp'];
      if (exp is! num) {
        return null;
      }
      return DateTime.fromMillisecondsSinceEpoch(
        exp.toInt() * 1000,
        isUtc: true,
      );
    } on Object {
      return null;
    }
  }

  static String _base64UrlEncode(String value) =>
      _base64UrlEncodeBytes(utf8.encode(value));

  static String _base64UrlEncodeBytes(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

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

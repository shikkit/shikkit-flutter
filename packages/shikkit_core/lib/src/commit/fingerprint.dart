import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Lowercase SHA-256 hex digest of [fingerprint]'s UTF-8 bytes.
///
/// Ledgers store this hash. They never store the raw fingerprint.
String canonicalFingerprintHash(String fingerprint) {
  return sha256.convert(utf8.encode(fingerprint)).toString();
}

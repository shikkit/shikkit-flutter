import 'dart:io';

/// Platform value of a report's client block on a platform with `dart:io`.
///
/// The five native values of the relay protocol; any other operating system
/// gives null, and the field is left out of the report.
String? reportPlatform() => switch (Platform.operatingSystem) {
  'android' => 'android',
  'ios' => 'ios',
  'macos' => 'macos',
  'windows' => 'windows',
  'linux' => 'linux',
  _ => null,
};

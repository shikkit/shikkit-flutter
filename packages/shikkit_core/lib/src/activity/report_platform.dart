/// Platform value of a report's client block where `dart:io` is absent.
///
/// The `dart.library.io` variant of this file answers the native platforms;
/// this one is compiled on the web.
String? reportPlatform() => 'web';

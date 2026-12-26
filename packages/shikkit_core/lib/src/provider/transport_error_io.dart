import 'dart:io';

/// Whether [error] is a low-level transport failure from `dart:io`.
///
/// `package:http`'s `IOClient` wraps `SocketException` and `HttpException` in
/// `ClientException`, but other I/O failures such as `HandshakeException` pass
/// through unwrapped.
bool isPlatformTransportError(Object error) => error is IOException;

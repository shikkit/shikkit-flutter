import 'dart:convert';
import 'dart:io';

import 'jwt_fixtures.dart';

/// How a [SilentKeyServer] answers one fetch of its key set.
enum SilentKeyServerMode {
  /// The whole key set, written and closed.
  answer,

  /// Nothing at all: the request is read and the socket stays open.
  silent,

  /// A `200` status and the opening of the key set, then nothing more.
  stalledBody,
}

/// A key server that publishes one RSA public key and can stop answering.
///
/// Unlike [JwksServer] it never ends a fetch with an error: [mode] decides
/// whether a fetch gets the key set, no answer, or an answer that never
/// finishes. [requestCount] counts every fetch that reached the handler.
final class SilentKeyServer {
  SilentKeyServer._(this._server, this._key);

  /// Binds an ephemeral port and publishes a generated `kid-1`, or [key].
  static Future<SilentKeyServer> start({Rs256KeyPair? key}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final result = SilentKeyServer._(
      server,
      key ?? Rs256KeyPair.generate(kid: 'kid-1'),
    );
    server.listen(result._handle);
    return result;
  }

  final HttpServer _server;
  final Rs256KeyPair _key;

  /// How the next fetch is answered. Starts as [SilentKeyServerMode.answer].
  SilentKeyServerMode mode = SilentKeyServerMode.answer;

  /// The key pair behind the published key.
  Rs256KeyPair get key => _key;

  /// Where a fetch of the key set is sent.
  Uri get url =>
      Uri.http('127.0.0.1:${_server.port}', '/.well-known/jwks.json');

  /// Fetches that reached the server since [start], whatever their mode.
  int requestCount = 0;

  /// Mints an RS256 token signed by [key], or by another [Rs256KeyPair].
  String mint({Rs256KeyPair? key}) => (key ?? _key).mint();

  /// Stops the server and destroys every open connection. Safe to repeat.
  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    requestCount++;
    try {
      await request.drain<void>();
    } catch (_) {
      return;
    }
    final response = request.response;
    try {
      switch (mode) {
        case SilentKeyServerMode.answer:
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'keys': [_key.publicJwk],
            }),
          );
          await response.close();
        case SilentKeyServerMode.silent:
          // Left open: the caller waits until it gives up.
          break;
        case SilentKeyServerMode.stalledBody:
          response.bufferOutput = false;
          response.write('{"keys":[');
          await response.flush();
      }
    } catch (_) {
      // The caller gave up first.
    }
  }
}

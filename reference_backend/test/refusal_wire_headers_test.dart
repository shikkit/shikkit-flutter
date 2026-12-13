import 'dart:convert';

import 'package:shelf/shelf.dart' show Response;
import 'package:test/test.dart';

import 'support/body_probe.dart';

/// CR-0006 story 6: every refusal keeps its wire shape.
///
/// `refuse_before_read_test.dart` case (i) proves it for the unauthenticated
/// refusal only. This file covers the other refusals around the body read:
/// `413` from a declared size over the limit, `413` from the capped read,
/// `503` from the kill switch, `503` from the allow-list and `400` for a body
/// that is not valid UTF-8. Each answer keeps its request id header, the
/// browser headers for an allowed origin, and exactly one log line that
/// carries the same request id, the status and the kind.
///
/// The behavior was built in CR-0005. These tests are guards: they pass
/// before any change of this story.
void main() {
  const allowedOrigin = 'https://app.example';

  Future<HandlerRig> start() =>
      HandlerRig.start(maxRequestBytes: 32, corsAllowedOrigins: allowedOrigin);

  group('a refusal keeps its request id, CORS headers and one log line', () {
    test('(1) declared size over the limit: 413 request_too_large', () async {
      final rig = await start();
      try {
        final response = await rig.send(
          'POST',
          headers: const {'content-length': '33', 'origin': allowedOrigin},
          probe: BodyProbe([List.filled(33, 97)]),
        );

        await _expectWireShape(
          rig,
          response,
          status: 413,
          code: 'request_too_large',
          kind: 'too_large',
        );
      } finally {
        await rig.close();
      }
    });

    test('(2) capped read over the limit: 413 request_too_large', () async {
      final rig = await start();
      try {
        // No declared size; the chunks total 100 bytes against a limit of 32.
        final response = await rig.send(
          'POST',
          headers: const {
            'authorization': 'Bearer good',
            'content-type': 'application/json',
            'origin': allowedOrigin,
          },
          probe: BodyProbe(List.filled(10, List.filled(10, 97))),
        );

        await _expectWireShape(
          rig,
          response,
          status: 413,
          code: 'request_too_large',
          kind: 'too_large',
        );
      } finally {
        await rig.close();
      }
    });

    test('(3) kill switch active: 503 assistant_disabled', () async {
      final rig = await start();
      try {
        rig.killSwitch.active = true;
        final response = await rig.send(
          'POST',
          headers: const {'content-length': '4', 'origin': allowedOrigin},
          probe: BodyProbe([List.filled(4, 97)]),
        );

        await _expectWireShape(
          rig,
          response,
          status: 503,
          code: 'assistant_disabled',
          kind: 'disabled',
        );
      } finally {
        await rig.close();
      }
    });

    test('(4) user outside the allow-list: 503 assistant_disabled', () async {
      final rig = await start();
      try {
        rig.allowlist.refused.add('user-a');
        final response = await rig.send(
          'POST',
          headers: const {
            'content-length': '4',
            'authorization': 'Bearer good',
            'origin': allowedOrigin,
          },
          probe: BodyProbe([List.filled(4, 97)]),
        );

        await _expectWireShape(
          rig,
          response,
          status: 503,
          code: 'assistant_disabled',
          kind: 'disabled',
        );
      } finally {
        await rig.close();
      }
    });

    test('(5) body that is not valid UTF-8: 400 invalid_request', () async {
      final rig = await start();
      try {
        final response = await rig.send(
          'POST',
          headers: const {
            'content-length': '3',
            'authorization': 'Bearer good',
            'origin': allowedOrigin,
          },
          probe: BodyProbe([
            [0xff, 0xfe, 0xfd],
          ]),
        );

        await _expectWireShape(
          rig,
          response,
          status: 400,
          code: 'invalid_request',
          kind: 'invalid_request',
        );
      } finally {
        await rig.close();
      }
    });

    test('(guard) without an allowed origin: request id and log line, no CORS '
        'header', () async {
      for (final (name, headers) in [
        ('no Origin header', const <String, String>{}),
        ('another origin', const {'origin': 'https://other.example'}),
      ]) {
        final rig = await start();
        try {
          final response = await rig.send(
            'POST',
            headers: {'content-length': '33', ...headers},
            probe: BodyProbe([List.filled(33, 97)]),
          );

          expect(response.statusCode, 413, reason: name);
          expect(await _errorCode(response), 'request_too_large');
          expect(
            response.headers.keys.where(
              (header) => header.startsWith('access-control-'),
            ),
            isEmpty,
            reason: name,
          );
          expect(rig.logs, hasLength(1), reason: name);
          final outcome = jsonDecode(rig.logs.single) as Map<String, Object?>;
          expect(
            outcome['requestId'],
            response.headers['x-shikkit-request-id'],
            reason: name,
          );
        } finally {
          await rig.close();
        }
      }
    });
  });
}

/// Asserts the wire shape of a refusal sent from [allowedOrigin]: the
/// [status] and error [code], the request id header, the browser headers of
/// an allowed origin, and one log line with the same request id, [status]
/// and [kind].
Future<void> _expectWireShape(
  HandlerRig rig,
  Response response, {
  required int status,
  required String code,
  required String kind,
}) async {
  const allowedOrigin = 'https://app.example';

  expect(response.statusCode, status);
  expect(await _errorCode(response), code);

  final requestId = response.headers['x-shikkit-request-id'];
  expect(requestId, isNotNull, reason: 'no x-shikkit-request-id: $status');

  expect(response.headers['access-control-allow-origin'], allowedOrigin);
  expect(
    response.headers['access-control-expose-headers'],
    'X-ShikKit-Request-Id, Retry-After',
  );

  expect(rig.logs, hasLength(1));
  final outcome = jsonDecode(rig.logs.single) as Map<String, Object?>;
  expect(outcome['requestId'], requestId);
  expect(outcome['status'], status);
  expect(outcome['kind'], kind);
}

/// Decodes a JSON error response and returns `error.code`.
Future<String> _errorCode(Response response) async {
  final bytes = <int>[];
  await for (final chunk in response.read()) {
    bytes.addAll(chunk);
  }
  final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
  return (decoded['error'] as Map<String, Object?>)['code']! as String;
}

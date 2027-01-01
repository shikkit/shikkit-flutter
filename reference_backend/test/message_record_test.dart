// The relay can write the text of a message and its reply to the log, one
// line per chat request, when the relay setting is on and the app allows it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart' hide StaticTokenVerifier;

const _recordHeader = 'x-shikkit-record-messages';
const _conversationHeader = 'x-shikkit-conversation-id';
const _allowedHeaders = {_conversationHeader: 'c1', _recordHeader: 'true'};

Future<RelaySession> _session({
  List<UpstreamBehavior> script = const [],
  Map<String, String> extraEnv = const {},
  int maxRequestBytes = 262144,
}) async {
  final session = await RelaySession.start(
    script: script,
    extraEnv: {'LOG_MESSAGES': 'on', ...extraEnv},
    maxRequestBytes: maxRequestBytes,
  );
  addTearDown(session.close);
  return session;
}

String _body({
  List<Map<String, Object?>>? messages,
  String content = 'Hello',
  bool stream = false,
  List<String> toolNames = const [],
}) {
  return jsonEncode({
    'model': 'client-model',
    'messages':
        messages ??
        [
          {'role': 'user', 'content': content},
        ],
    if (toolNames.isNotEmpty)
      'tools': [
        for (final name in toolNames)
          {
            'type': 'function',
            'function': {
              'name': name,
              'parameters': {'type': 'object'},
            },
          },
      ],
    if (stream) 'stream': true,
  });
}

Future<http.Response> _ask(
  RelaySession session,
  String body, {
  Map<String, String> headers = _allowedHeaders,
  bool stream = false,
}) {
  return session.post(
    '/chat/completions',
    body: body,
    headers: headers,
    token: 'good',
  );
}

List<Map<String, Object?>> _lines(RelaySession session) => [
  for (final line in session.logs)
    Map<String, Object?>.from(jsonDecode(line) as Map),
];

Map<String, Object?> _requestLine(RelaySession session, String requestId) =>
    _lines(session).singleWhere(
      (line) => line['requestId'] == requestId && !line.containsKey('record'),
    );

List<Map<String, Object?>> _messageLines(RelaySession session) =>
    _lines(session).where((line) => line['record'] == 'messages').toList();

Future<Map<String, Object?>> _messageLineFor(
  RelaySession session,
  String requestId,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (true) {
    final matches = _messageLines(
      session,
    ).where((line) => line['requestId'] == requestId).toList();
    if (matches.length > 1) {
      fail('${matches.length} message lines for request id $requestId');
    }
    if (matches.length == 1) return matches.single;
    if (DateTime.now().isAfter(deadline)) {
      fail('no message line for request id $requestId; logs: ${session.logs}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

String _requestIdOf(http.Response response) =>
    response.headers['x-shikkit-request-id']!;

Map<String, Object?> _upstreamReply({
  String? content,
  Map<String, Object?> extra = const {},
  String finishReason = 'stop',
}) {
  return {
    'id': 'chatcmpl-fake',
    'object': 'chat.completion',
    'choices': [
      {
        'index': 0,
        'finish_reason': finishReason,
        'message': {'content': content, ...extra},
      },
    ],
    'usage': {'prompt_tokens': 5, 'completion_tokens': 3},
  };
}

void main() {
  group('message text with both permissions', () {
    test('a non-streamed reply gives one line with the ordered keys', () async {
      final session = await _session(
        script: [
          UpstreamBehavior.json(
            text: 'The answer.',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );

      final response = await _ask(
        session,
        _body(content: 'What is the answer?'),
      );
      expect(response.statusCode, 200);

      final id = _requestIdOf(response);
      final line = await _messageLineFor(session, id);
      final requestLine = _requestLine(session, id);

      expect(_messageLines(session), hasLength(1));
      expect(line.keys.toList(), [
        'record',
        'requestId',
        'time',
        'userId',
        'conversationId',
        'userText',
        'replyText',
      ]);
      expect(line['record'], 'messages');
      expect(line['requestId'], id);
      expect(line['requestId'], requestLine['requestId']);
      expect(line['time'], requestLine['time']);
      expect(DateTime.parse(line['time']! as String).isUtc, isTrue);
      expect(line['userId'], 'user-a');
      expect(line['conversationId'], 'c1');
      expect(line['userText'], 'What is the answer?');
      expect(line['replyText'], 'The answer.');
    });

    test('a streamed reply gives one line with the text', () async {
      final session = await _session(
        script: [
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'Hel'},
                  },
                ],
              }),
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'lo'},
                    'finish_reason': 'stop',
                  },
                ],
              }),
            ],
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );

      final response = await _ask(
        session,
        _body(content: 'Say hello', stream: true),
        stream: true,
      );
      expect(response.statusCode, 200);

      final id = _requestIdOf(response);
      final line = await _messageLineFor(session, id);
      expect(_messageLines(session), hasLength(1));
      expect(line['userText'], 'Say hello');
      expect(line['replyText'], 'Hello');
    });

    test('a second message logs only itself and its reply', () async {
      final session = await _session(
        script: [
          UpstreamBehavior.json(
            text: 'SECOND_REPLY_MARKER',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );

      final response = await _ask(
        session,
        _body(
          messages: [
            {'role': 'system', 'content': 'SYSTEM_MARKER'},
            {'role': 'user', 'content': 'FIRST_USER_MARKER'},
            {'role': 'assistant', 'content': 'FIRST_ASSISTANT_MARKER'},
            {
              'role': 'tool',
              'tool_call_id': 'call_1',
              'content': 'TOOL_RESULT_MARKER',
            },
            {'role': 'system', 'content': 'APP_STATE_MARKER_ONE'},
            {'role': 'system', 'content': 'APP_STATE_MARKER_TWO'},
            {'role': 'user', 'content': 'SECOND_USER_MARKER'},
          ],
          toolNames: const ['TOOL_DEF_MARKER'],
        ),
      );
      expect(response.statusCode, 200);

      final line = await _messageLineFor(session, _requestIdOf(response));
      expect(line['userText'], 'SECOND_USER_MARKER');
      expect(line['replyText'], 'SECOND_REPLY_MARKER');
      final joined = session.logs.join('\n');
      for (final secret in [
        'SYSTEM_MARKER',
        'FIRST_USER_MARKER',
        'FIRST_ASSISTANT_MARKER',
        'TOOL_RESULT_MARKER',
        'APP_STATE_MARKER_ONE',
        'APP_STATE_MARKER_TWO',
        'TOOL_DEF_MARKER',
      ]) {
        expect(joined.contains(secret), isFalse, reason: secret);
      }
    });

    test(
      'a follow-up after a tool result has a reply and no user text',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.json(
              text: 'After the action.',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );

        final response = await _ask(
          session,
          _body(
            messages: [
              {'role': 'user', 'content': 'Do it'},
              {'role': 'assistant', 'content': null},
              {
                'role': 'tool',
                'tool_call_id': 'call_1',
                'content': 'SECRET_TOOL_RESULT',
              },
            ],
          ),
        );
        expect(response.statusCode, 200);

        final line = await _messageLineFor(session, _requestIdOf(response));
        expect(line.keys.toList(), [
          'record',
          'requestId',
          'time',
          'userId',
          'conversationId',
          'replyText',
        ]);
        expect(line.containsKey('userText'), isFalse);
        expect(line.containsKey('textCut'), isFalse);
        expect(line['replyText'], 'After the action.');
        expect(session.logs.join('\n').contains('SECRET_TOOL_RESULT'), isFalse);
      },
    );

    test(
      'a reply that only asks for an action after a tool result gives no line',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.json(
              toolCalls: const [
                {
                  'id': 'call_2',
                  'type': 'function',
                  'function': {'name': 'lookup', 'arguments': '{"id":"7"}'},
                },
              ],
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );

        final response = await _ask(
          session,
          _body(
            messages: [
              {'role': 'user', 'content': 'Do it'},
              {'role': 'tool', 'tool_call_id': 'call_1', 'content': 'ok'},
            ],
            toolNames: const ['lookup'],
          ),
        );
        expect(response.statusCode, 200);

        final requestId = _requestIdOf(response);
        _requestLine(session, requestId);
        expect(_messageLines(session), isEmpty);
      },
    );

    test(
      'a provider that fails before any reply logs the user text only',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.error(
              500,
              body: '{"error":{"message":"PROVIDER_ERROR_SECRET"}}',
            ),
          ],
        );

        final response = await _ask(session, _body(content: 'USER_TEXT'));
        expect(response.statusCode, 503);

        final line = await _messageLineFor(session, _requestIdOf(response));
        expect(line['userText'], 'USER_TEXT');
        expect(line.containsKey('replyText'), isFalse);
        expect(line.keys.toList(), [
          'record',
          'requestId',
          'time',
          'userId',
          'conversationId',
          'userText',
        ]);
        expect(
          session.logs.join('\n').contains('PROVIDER_ERROR_SECRET'),
          isFalse,
        );
      },
    );

    final broken = <String, String>{
      'no usage': jsonEncode({
        'choices': [
          {
            'message': {'content': 'SECRET_BROKEN_REPLY'},
          },
        ],
      }),
      'an error field': jsonEncode({
        'error': {'message': 'PROVIDER_ERROR_SECRET'},
        'choices': [
          {
            'message': {'content': 'SECRET_BROKEN_REPLY'},
          },
        ],
        'usage': {'prompt_tokens': 1, 'completion_tokens': 1},
      }),
      'unreadable': 'not-json SECRET_BROKEN_REPLY',
    };
    for (final entry in broken.entries) {
      test(
        'a non-streamed 2xx body with ${entry.key} gives no reply text',
        () async {
          final session = await _session(
            script: [UpstreamBehavior.error(200, body: entry.value)],
          );

          final response = await _ask(session, _body(content: 'USER_TEXT'));
          expect(response.statusCode, 503);

          final line = await _messageLineFor(session, _requestIdOf(response));
          expect(line['userText'], 'USER_TEXT');
          expect(line.containsKey('replyText'), isFalse);
          final joined = session.logs.join('\n');
          expect(joined.contains('SECRET_BROKEN_REPLY'), isFalse);
          expect(joined.contains('PROVIDER_ERROR_SECRET'), isFalse);
        },
      );
    }

    test('a reply the client cancelled keeps the text so far', () async {
      final session = await _session(
        script: [
          HoldUpstream(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'Stopped text'},
                  },
                ],
              }),
            ],
          ),
        ],
        extraEnv: const {'STREAM_IDLE_TIMEOUT_SECONDS': '1'},
      );
      final body = _body(content: 'STOP_QUESTION', stream: true);
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        session.server.baseUrl.port,
      );
      addTearDown(socket.destroy);
      final received = <int>[];
      final got = Completer<void>();
      socket.listen((chunk) {
        received.addAll(chunk);
        if (!got.isCompleted &&
            utf8
                .decode(received, allowMalformed: true)
                .contains('Stopped text')) {
          got.complete();
        }
      });
      socket.write(
        'POST /chat/completions HTTP/1.1\r\n'
        'host: relay.test\r\n'
        'content-type: application/json\r\n'
        'authorization: Bearer good\r\n'
        'x-shikkit-conversation-id: c1\r\n'
        'x-shikkit-record-messages: true\r\n'
        'content-length: ${utf8.encode(body).length}\r\n'
        '\r\n'
        '$body',
      );
      await socket.flush();
      await got.future.timeout(const Duration(seconds: 3));
      socket.destroy();

      final head = utf8.decode(received, allowMalformed: true);
      final requestId = RegExp(
        r'x-shikkit-request-id: ([0-9a-f]+)',
        caseSensitive: false,
      ).firstMatch(head)!.group(1)!;

      final line = await _messageLineFor(session, requestId);
      expect(line['userText'], 'STOP_QUESTION');
      expect(line['replyText'], 'Stopped text');
    });

    test('a stream that broke off keeps the text so far', () async {
      final session = await _session(
        script: [
          DropUpstream(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'Partial reply'},
                  },
                ],
              }),
            ],
          ),
        ],
      );

      final response = await _ask(
        session,
        _body(content: 'QUESTION', stream: true),
      );
      expect(response.statusCode, 200);
      expect(response.body, contains('upstream_unavailable'));

      final line = await _messageLineFor(session, _requestIdOf(response));
      expect(line['userText'], 'QUESTION');
      expect(line['replyText'], 'Partial reply');
    });

    test(
      'reasoning, reasoning content and refusal fields are not logged',
      () async {
        const secrets = [
          'REASONING_SECRET',
          'REASONING_CONTENT_SECRET',
          'REFUSAL_SECRET',
        ];
        final streamed = await _session(
          script: [
            UpstreamBehavior.sse(
              frames: [
                UpstreamFrame({
                  'choices': [
                    {
                      'delta': {
                        'content': 'Visible answer',
                        'reasoning': 'REASONING_SECRET',
                        'reasoning_content': 'REASONING_CONTENT_SECRET',
                        'refusal': 'REFUSAL_SECRET',
                      },
                      'finish_reason': 'stop',
                    },
                  ],
                }),
              ],
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );
        final streamedResponse = await _ask(
          streamed,
          _body(content: 'Question', stream: true),
        );
        final streamedLine = await _messageLineFor(
          streamed,
          _requestIdOf(streamedResponse),
        );
        expect(streamedLine['replyText'], 'Visible answer');
        for (final secret in secrets) {
          expect(streamed.logs.join('\n').contains(secret), isFalse);
        }

        final nonStreamed = await _session(
          script: [
            UpstreamBehavior.error(
              200,
              body: jsonEncode(
                _upstreamReply(
                  content: 'Visible answer',
                  extra: {
                    'reasoning': 'REASONING_SECRET',
                    'reasoning_content': 'REASONING_CONTENT_SECRET',
                    'refusal': 'REFUSAL_SECRET',
                  },
                ),
              ),
            ),
          ],
        );
        final nonStreamedResponse = await _ask(
          nonStreamed,
          _body(content: 'Question'),
        );
        final nonStreamedLine = await _messageLineFor(
          nonStreamed,
          _requestIdOf(nonStreamedResponse),
        );
        expect(nonStreamedLine['replyText'], 'Visible answer');
        for (final secret in secrets) {
          expect(nonStreamed.logs.join('\n').contains(secret), isFalse);
        }
      },
    );

    test(
      'content as a list of parts logs only the text parts joined',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.json(
              text: 'ok',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );

        final response = await _ask(
          session,
          _body(
            messages: [
              {
                'role': 'user',
                'content': [
                  {'type': 'text', 'text': 'First part'},
                  {
                    'type': 'image_url',
                    'image_url': {'url': 'https://secret.example/image.png'},
                  },
                  {'type': 'text', 'text': 'Second part'},
                  {'type': 'text', 'text': 42},
                ],
              },
            ],
          ),
        );
        expect(response.statusCode, 200);

        final line = await _messageLineFor(session, _requestIdOf(response));
        expect(line['userText'], 'First part\nSecond part');
        expect(session.logs.join('\n').contains('secret.example'), isFalse);
      },
    );

    test(
      'no conversation id header gives a line without conversationId',
      () async {
        final session = await _session();

        final response = await _ask(
          session,
          _body(content: 'Hello'),
          headers: const {_recordHeader: 'true'},
        );
        expect(response.statusCode, 200);

        final line = await _messageLineFor(session, _requestIdOf(response));
        expect(line.containsKey('conversationId'), isFalse);
        expect(line.keys.toList(), [
          'record',
          'requestId',
          'time',
          'userId',
          'userText',
          'replyText',
        ]);
        expect(line['userText'], 'Hello');
        expect(line['replyText'], 'ok');
      },
    );

    test('texts over 8000 units are cut with textCut true', () async {
      // User text: 7999 characters, then a surrogate pair across the limit.
      final session = await _session(
        script: [
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );
      final response = await _ask(
        session,
        _body(content: '${'a' * 7999}\u{1F600}'),
      );
      final line = await _messageLineFor(session, _requestIdOf(response));
      expect(line.keys.toList(), [
        'record',
        'requestId',
        'time',
        'userId',
        'conversationId',
        'userText',
        'replyText',
        'textCut',
      ]);
      expect(line['userText'], 'a' * 7999);
      expect(line['replyText'], 'ok');
      expect(line['textCut'], isTrue);

      // Reply split over frames, the pair across the limit.
      final replySession = await _session(
        script: [
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'b' * 7999},
                  },
                ],
              }),
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': '\u{1F600}'},
                    'finish_reason': 'stop',
                  },
                ],
              }),
            ],
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );
      final replyResponse = await _ask(
        replySession,
        _body(content: 'Question', stream: true),
      );
      final replyLine = await _messageLineFor(
        replySession,
        _requestIdOf(replyResponse),
      );
      expect(replyLine['replyText'], 'b' * 7999);
      expect(replyLine['textCut'], isTrue);
    });

    test(
      'a stream that stops between the halves of a pair drops the half',
      () async {
        final session = await _session(
          script: [
            DropUpstream(
              frames: [
                UpstreamFrame(
                  '{"choices":[{"delta":{"content":"${'c' * 7999}\\uD83D"}}]}',
                ),
              ],
            ),
          ],
        );

        final response = await _ask(
          session,
          _body(content: 'Question', stream: true),
        );
        final line = await _messageLineFor(session, _requestIdOf(response));
        expect(line['replyText'], 'c' * 7999);
        expect(line.containsKey('textCut'), isFalse);
      },
    );

    test('exactly 8000 units are kept without a cut', () async {
      final session = await _session();
      final response = await _ask(session, _body(content: 'a' * 8000));
      final line = await _messageLineFor(session, _requestIdOf(response));
      expect(line['userText'], 'a' * 8000);
      expect(line.containsKey('textCut'), isFalse);
    });

    test(
      'line breakers and a fake record stay in one line and decode as sent',
      () async {
        final session = await _session();
        const text =
            'line1\rline2\nline3\u0085line4\u2028line5\u2029'
            ' {"record":"messages","userText":"fake"}';

        final response = await _ask(session, _body(content: text));
        expect(response.statusCode, 200);

        final raw = session.logs.singleWhere(
          (line) => (jsonDecode(line) as Map)['record'] == 'messages',
        );
        expect(raw.contains('\n'), isFalse);
        expect(raw.contains('\r'), isFalse);
        expect(raw.contains('\u0085'), isFalse);
        expect(raw.contains('\u2028'), isFalse);
        expect(raw.contains('\u2029'), isFalse);
        expect(raw.contains('\\u0085'), isTrue);
        expect(raw.contains('\\u2028'), isTrue);
        expect(raw.contains('\\u2029'), isTrue);

        final decoded = Map<String, Object?>.from(jsonDecode(raw) as Map);
        expect(decoded['userText'], text);
        expect(decoded['replyText'], 'ok');
        expect(_messageLines(session), hasLength(1));
      },
    );

    test(
      'a logger that throws on the message line leaves the answer and request line unchanged',
      () async {
        final normal = await _session(
          script: [
            UpstreamBehavior.json(
              text: 'Answer text',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );
        final normalResponse = await _ask(normal, _body(content: 'Question'));
        final normalLine = _requestLine(normal, _requestIdOf(normalResponse));

        final logs = <String>[];
        final upstream = await FakeUpstream.start(
          script: [
            UpstreamBehavior.json(
              text: 'Answer text',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );
        addTearDown(upstream.close);
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = socket.port;
        await socket.close();
        final config = BackendConfig.fromEnvironment({
          'PROVIDER_API_KEY': 'sk-relay-session-test',
          'UPSTREAM_BASE_URL': upstream.baseUrl,
          'MODEL': 'server-model',
          'AUTH_MODE': 'static',
          'ENVIRONMENT': 'development',
          'LIMIT_TOKENS': '100000',
          'MAX_CONCURRENT_PER_USER': '2',
          'MAX_REQUEST_BYTES': '262144',
          'MAX_OUTPUT_TOKENS': '64',
          'UPSTREAM_TIMEOUT_SECONDS': '3',
          'STREAM_IDLE_TIMEOUT_SECONDS': '3',
          'PORT': '$port',
          'LOG_MESSAGES': 'on',
        });
        final server = await startServer(
          config,
          verifier: StaticTokenVerifier(
            tokens: const {'good': 'user-a'},
            environment: 'development',
          ),
          store: MemoryUsageStore(),
          logger: (line) {
            if (line.contains('"record":"messages"')) {
              throw StateError('logger is down');
            }
            logs.add(line);
          },
        );
        addTearDown(server.close);
        final client = http.Client();
        addTearDown(client.close);

        final response = await client
            .post(
              server.baseUrl.replace(path: '/chat/completions'),
              headers: {
                'content-type': 'application/json',
                'authorization': 'Bearer good',
                ..._allowedHeaders,
              },
              body: _body(content: 'Question'),
            )
            .timeout(const Duration(seconds: 3));

        expect(response.statusCode, normalResponse.statusCode);
        expect(response.body, normalResponse.body);

        final requestId = response.headers['x-shikkit-request-id']!;
        final requestLine = logs
            .map((line) => Map<String, Object?>.from(jsonDecode(line) as Map))
            .singleWhere((line) => line['requestId'] == requestId);
        expect(requestLine.keys.toSet(), normalLine.keys.toSet());
        for (final key in const [
          'status',
          'outcome',
          'request',
          'model',
          'ending',
          'promptTokens',
          'completionTokens',
          'estimated',
          'userId',
          'conversationId',
        ]) {
          expect(requestLine[key], normalLine[key], reason: key);
        }
        expect(
          logs.any((line) => line.contains('"record":"messages"')),
          isFalse,
        );
      },
    );
  });

  group('nothing is logged without both permissions', () {
    String joined(RelaySession session) => session.logs.join('\n');

    test(
      'header absent with the setting on gives no line and no text',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.json(
              text: 'NO_HEADER_REPLY_SECRET',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );

        final response = await _ask(
          session,
          _body(content: 'NO_HEADER_USER_SECRET'),
          headers: const {_conversationHeader: 'c1'},
        );
        expect(response.statusCode, 200);
        expect(_messageLines(session), isEmpty);
        expect(joined(session).contains('NO_HEADER_USER_SECRET'), isFalse);
        expect(joined(session).contains('NO_HEADER_REPLY_SECRET'), isFalse);
      },
    );

    test(
      'header present with the setting off gives no line and no text',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.json(
              text: 'OFF_REPLY_SECRET',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
          extraEnv: const {'LOG_MESSAGES': 'off'},
        );

        final response = await _ask(session, _body(content: 'OFF_USER_SECRET'));
        expect(response.statusCode, 200);
        expect(_messageLines(session), isEmpty);
        expect(joined(session).contains('OFF_USER_SECRET'), isFalse);
        expect(joined(session).contains('OFF_REPLY_SECRET'), isFalse);
      },
    );

    test(
      'header present with the setting unset gives no line and no text',
      () async {
        final session = await RelaySession.start(
          script: [
            UpstreamBehavior.json(
              text: 'UNSET_REPLY_SECRET',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );
        addTearDown(session.close);

        final response = await _ask(
          session,
          _body(content: 'UNSET_USER_SECRET'),
        );
        expect(response.statusCode, 200);
        expect(_messageLines(session), isEmpty);
        expect(joined(session).contains('UNSET_USER_SECRET'), isFalse);
        expect(joined(session).contains('UNSET_REPLY_SECRET'), isFalse);
      },
    );

    test('header values other than exact true are no permission', () async {
      final session = await _session(
        script: [
          for (var i = 0; i < 5; i++)
            UpstreamBehavior.json(
              text: 'ok',
              promptTokens: 5,
              completionTokens: 3,
            ),
        ],
      );
      for (final value in const ['True', '1', 'yes', 'false', '']) {
        session.logs.clear();
        final response = await _ask(
          session,
          _body(content: 'VALUE_USER_SECRET'),
          headers: {_conversationHeader: 'c1', _recordHeader: value},
        );
        expect(response.statusCode, 200, reason: value);
        expect(_messageLines(session), isEmpty, reason: value);
        expect(joined(session).contains('VALUE_USER_SECRET'), isFalse);
      }
    });

    test('a refused request gives no line and no text', () async {
      // 401: no token.
      final unauthorized = await _session(
        script: [
          UpstreamBehavior.json(
            text: 'NEVER_REPLY',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );
      final unauthorizedResponse = await unauthorized.post(
        '/chat/completions',
        body: _body(content: 'REFUSED_USER_SECRET'),
        headers: _allowedHeaders,
      );
      expect(unauthorizedResponse.statusCode, 401);
      expect(_messageLines(unauthorized), isEmpty);
      expect(joined(unauthorized).contains('REFUSED_USER_SECRET'), isFalse);
      expect(joined(unauthorized).contains('NEVER_REPLY'), isFalse);

      // 429: usage limit reached.
      final limited = await RelaySession.start(
        limitTokens: 1,
        script: [
          UpstreamBehavior.json(
            text: 'First reply',
            promptTokens: 5,
            completionTokens: 3,
          ),
          UpstreamBehavior.json(
            text: 'NEVER_REPLY',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
        extraEnv: const {'LOG_MESSAGES': 'on'},
      );
      addTearDown(limited.close);
      final warmup = await _ask(
        limited,
        _body(content: 'warmup'),
        headers: const {_conversationHeader: 'c1'},
      );
      expect(warmup.statusCode, 200);
      final limitedResponse = await _ask(
        limited,
        _body(content: 'REFUSED_USER_SECRET'),
      );
      expect(limitedResponse.statusCode, 429);
      expect(_messageLines(limited), isEmpty);
      expect(joined(limited).contains('REFUSED_USER_SECRET'), isFalse);
      expect(joined(limited).contains('NEVER_REPLY'), isFalse);

      // Kill switch.
      final killed = await _session();
      killed.killSwitch.active = true;
      final killedResponse = await _ask(
        killed,
        _body(content: 'REFUSED_USER_SECRET'),
      );
      expect(killedResponse.statusCode, 503);
      expect(_messageLines(killed), isEmpty);
      expect(joined(killed).contains('REFUSED_USER_SECRET'), isFalse);

      // Allow list.
      final blocked = await RelaySession.start(
        script: [
          UpstreamBehavior.json(
            text: 'NEVER_REPLY',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
        extraEnv: const {'LOG_MESSAGES': 'on', 'ALLOWLIST': 'someone-else'},
      );
      addTearDown(blocked.close);
      final blockedResponse = await _ask(
        blocked,
        _body(content: 'REFUSED_USER_SECRET'),
      );
      expect(blockedResponse.statusCode, 503);
      expect(_messageLines(blocked), isEmpty);
      expect(joined(blocked).contains('REFUSED_USER_SECRET'), isFalse);
      expect(joined(blocked).contains('NEVER_REPLY'), isFalse);

      // 413: body over the configured limit.
      final large = await _session(maxRequestBytes: 100);
      final largeResponse = await _ask(
        large,
        _body(content: 'REFUSED_USER_SECRET${'x' * 200}'),
      );
      expect(largeResponse.statusCode, 413);
      expect(_messageLines(large), isEmpty);
      expect(joined(large).contains('REFUSED_USER_SECRET'), isFalse);

      // 400: body is not a chat request.
      final invalid = await _session();
      final invalidResponse = await _ask(invalid, 'not json');
      expect(invalidResponse.statusCode, 400);
      expect(_messageLines(invalid), isEmpty);
      expect(joined(invalid).contains('REFUSED_USER_SECRET'), isFalse);
    });

    test('a summary request gives no line and no text', () async {
      final session = await _session(
        script: [
          UpstreamBehavior.json(
            text: 'SUMMARY_REPLY_SECRET',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );

      final response = await _ask(
        session,
        _body(
          messages: [
            {'role': 'system', 'content': 'SUMMARY_SYSTEM_SECRET'},
            {
              'role': 'tool',
              'tool_call_id': 'earlier_conversation',
              'content': 'SUMMARY_TOOL_SECRET',
            },
          ],
        ),
      );
      expect(response.statusCode, 200);
      expect(_messageLines(session), isEmpty);
      for (final secret in const [
        'SUMMARY_SYSTEM_SECRET',
        'SUMMARY_TOOL_SECRET',
        'SUMMARY_REPLY_SECRET',
      ]) {
        expect(joined(session).contains(secret), isFalse, reason: secret);
      }
    });

    test(
      'history sent later with permission does not log earlier messages',
      () async {
        final session = await _session(
          script: [
            UpstreamBehavior.json(
              text: 'FIRST_REPLY_SECRET',
              promptTokens: 5,
              completionTokens: 3,
            ),
            UpstreamBehavior.json(
              text: 'SECOND_REPLY_SECRET',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );

        final first = await _ask(
          session,
          _body(
            messages: [
              {'role': 'user', 'content': 'EARLIER_USER_SECRET'},
            ],
          ),
          headers: const {_conversationHeader: 'c1'},
        );
        expect(first.statusCode, 200);

        final second = await _ask(
          session,
          _body(
            messages: [
              {'role': 'user', 'content': 'EARLIER_USER_SECRET'},
              {'role': 'assistant', 'content': 'FIRST_REPLY_SECRET'},
              {'role': 'user', 'content': 'LATER_USER'},
            ],
          ),
        );
        expect(second.statusCode, 200);

        final line = await _messageLineFor(session, _requestIdOf(second));
        expect(line['userText'], 'LATER_USER');
        expect(line['replyText'], 'SECOND_REPLY_SECRET');
        expect(joined(session).contains('EARLIER_USER_SECRET'), isFalse);
        expect(joined(session).contains('FIRST_REPLY_SECRET'), isFalse);
      },
    );

    test(
      'no line holds the token, the provider key or a provider error',
      () async {
        final session = await RelaySession.start(
          script: [
            UpstreamBehavior.error(
              500,
              body: '{"error":{"message":"PROVIDER_ERROR_SECRET"}}',
            ),
          ],
          verifier: StaticTokenVerifier(
            tokens: const {'BEARER_SECRET_TOKEN': 'user-a'},
            environment: 'development',
          ),
          extraEnv: const {'LOG_MESSAGES': 'on'},
        );
        addTearDown(session.close);

        final response = await session.post(
          '/chat/completions',
          body: _body(content: 'USER_TEXT'),
          headers: _allowedHeaders,
          token: 'BEARER_SECRET_TOKEN',
        );
        expect(response.statusCode, 503);

        final line = await _messageLineFor(session, _requestIdOf(response));
        expect(line['userText'], 'USER_TEXT');
        expect(line.containsKey('replyText'), isFalse);
        for (final secret in const [
          'BEARER_SECRET_TOKEN',
          'sk-relay-session-test',
          'PROVIDER_ERROR_SECRET',
        ]) {
          expect(joined(session).contains(secret), isFalse, reason: secret);
        }
      },
    );

    test('the header is not in the upstream request', () async {
      final session = await _session();
      final response = await _ask(session, _body(content: 'Hello'));
      expect(response.statusCode, 200);

      final upstream = session.upstream.requests.single;
      expect(
        upstream.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains(_recordHeader)),
      );
      expect(upstream.headers.toString(), isNot(contains('record-messages')));
    });

    test('a preflight from an allowed origin allows the header', () async {
      final session = await _session(
        extraEnv: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
      );
      final response = await session.options(
        '/chat/completions',
        origin: 'https://app.example',
        headers: const {
          'access-control-request-headers':
              'authorization, x-shikkit-record-messages',
        },
      );
      expect(response.statusCode, 204);
      expect(
        response.headers['access-control-allow-headers'],
        'authorization, x-shikkit-record-messages',
      );
    });

    test(
      'the answer is equal with logging on and off, streamed and not',
      () async {
        Future<http.Response> pair({
          required bool streamed,
          required bool loggingOn,
        }) async {
          final script = streamed
              ? [
                  UpstreamBehavior.sse(
                    frames: [
                      UpstreamFrame({
                        'choices': [
                          {
                            'delta': {'content': 'Hel'},
                          },
                        ],
                      }),
                      UpstreamFrame({
                        'choices': [
                          {
                            'delta': {'content': 'lo'},
                            'finish_reason': 'stop',
                          },
                        ],
                      }),
                    ],
                    promptTokens: 5,
                    completionTokens: 3,
                  ),
                ]
              : [
                  UpstreamBehavior.json(
                    text: 'The answer.',
                    promptTokens: 5,
                    completionTokens: 3,
                  ),
                ];
          final session = await RelaySession.start(
            script: script,
            extraEnv: loggingOn ? const {'LOG_MESSAGES': 'on'} : const {},
          );
          addTearDown(session.close);
          return _ask(
            session,
            _body(content: 'Question', stream: streamed),
            headers: loggingOn
                ? _allowedHeaders
                : const {_conversationHeader: 'c1'},
          );
        }

        for (final streamed in [false, true]) {
          final on = await pair(streamed: streamed, loggingOn: true);
          final off = await pair(streamed: streamed, loggingOn: false);
          expect(on.statusCode, off.statusCode, reason: 'streamed=$streamed');
          expect(on.body, off.body, reason: 'streamed=$streamed');
          Map<String, String> withoutVolatileHeaders(
            Map<String, String> headers,
          ) => Map<String, String>.of(headers)
            ..remove('x-shikkit-request-id')
            ..remove('date');
          expect(
            withoutVolatileHeaders(on.headers),
            withoutVolatileHeaders(off.headers),
            reason: 'streamed=$streamed',
          );
        }
      },
    );

    test(
      'with the settings off the request line has the same keys as before',
      () async {
        final session = await RelaySession.start(
          script: [
            UpstreamBehavior.json(
              text: 'Answer.',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );
        addTearDown(session.close);

        final response = await _ask(session, _body(content: 'Question'));
        expect(response.statusCode, 200);
        final requestLine = _requestLine(session, _requestIdOf(response));
        expect(requestLine.keys.toSet(), {
          'requestId',
          'time',
          'userId',
          'request',
          'model',
          'status',
          'outcome',
          'promptTokens',
          'completionTokens',
          'estimated',
          'ending',
          'firstMs',
          'conversationId',
          'latencyMs',
        });
        expect(_messageLines(session), isEmpty);
      },
    );
  });
}

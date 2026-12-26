import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shikkit_reference_backend/src/upstream/upstream_client.dart';
import 'package:shikkit_reference_backend/src/wire/request_record.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';

const _apiKey = 'sk-upstream-SECRET';
const _userToken = 'user-bearer-DO-NOT-FORWARD';

void main() {
  test(
    'a non-streaming call sends the provider key and returns usage',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.json(
            text: 'hello',
            promptTokens: 11,
            completionTokens: 4,
          ),
        ]);

        final completion = await client.complete(
          _body(),
          callerHeaders: const {'authorization': 'Bearer $_userToken'},
        );

        expect(completion.usage.promptTokens, 11);
        expect(completion.usage.completionTokens, 4);
        expect(completion.usage.estimated, isFalse);
        expect(completion.body, contains('"prompt_tokens":11'));
        expect(completion.body, contains('hello'));
        _expectProviderKeyOnly(upstream);
      });
    },
  );

  test(
    'upstream 500 is UpstreamUnavailable and hides the upstream body',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.error(
            500,
            body: '{"error":{"message":"SECRET_UPSTREAM_BODY"}}',
          ),
        ]);

        await _expectUnavailable(() => client.complete(_body()));
      });
    },
  );

  test('upstream 429 is UpstreamUnavailable and is not passed through', () async {
    await _run((upstream, client) async {
      upstream.setScript([
        UpstreamBehavior.error(
          429,
          body:
              '{"error":{"message":"SECRET_UPSTREAM_BODY","code":"rate_limit"}}',
        ),
      ]);

      await _expectUnavailable(() => client.complete(_body()));
    });
  });

  test('a timeout is UpstreamUnavailable', () async {
    await _run((upstream, client) async {
      upstream.setScript([UpstreamBehavior.stall(const Duration(hours: 1))]);

      await expectLater(
        client.complete(_body()).timeout(const Duration(seconds: 2)),
        throwsA(isA<UpstreamUnavailable>()),
      );
    }, timeout: const Duration(milliseconds: 200));
  });

  test(
    'the first stream frame is relayed before the upstream finishes',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'Hi'},
                  },
                ],
              }),
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': ' there'},
                  },
                ],
              }, delayBefore: const Duration(milliseconds: 500)),
            ],
            promptTokens: 3,
            completionTokens: 2,
          ),
        ]);

        final relay = client.relay(
          _body(stream: true),
          callerHeaders: const {'authorization': 'Bearer $_userToken'},
        );
        final capture = _Capture.start(relay);
        final started = DateTime.now();
        await _until(() => capture.frames.isNotEmpty);
        expect(
          DateTime.now().difference(started),
          lessThan(const Duration(milliseconds: 300)),
        );
        expect(capture.frames.first, contains('Hi'));

        await capture.done.timeout(const Duration(seconds: 2));
        final usage = await capture.usage.timeout(const Duration(seconds: 2));
        expect(usage.estimated, isFalse);
        expect(usage.promptTokens, 3);
        expect(usage.completionTokens, 2);
        expect(capture.frames.join(), contains('[DONE]'));
        _expectProviderKeyOnly(upstream);
      });
    },
  );

  test('cancelling the caller aborts the upstream request', () async {
    await _run((upstream, client) async {
      upstream.setScript([
        UpstreamBehavior.sse(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'later'},
                },
              ],
            }, delayBefore: const Duration(seconds: 5)),
          ],
        ),
      ]);

      final relay = client.relay(_body(stream: true));
      final capture = _Capture.start(relay);
      await _until(() => capture.frames.isNotEmpty);
      await capture.subscription.cancel();

      final usage = await capture.usage.timeout(const Duration(seconds: 2));
      expect(usage.estimated, isTrue);
      expect(
        usage.promptTokens + usage.completionTokens,
        _estimate(upstream.requests.single.body, capture.frames),
      );
      // The Dart HTTP server cannot observe a client socket close during an
      // idle streamed response: FakeUpstream.clientCloses stays 0 until the
      // next scripted frame write fails seconds later, even after a raw
      // Socket.destroy(). The abort is therefore asserted by its observable
      // effect: the relay ends promptly (usage resolved inside the 2s timeout
      // above, well before the frame scheduled five seconds out) and the
      // cancelled subscription never relays that later frame.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(capture.frames, hasLength(1));
      _expectProviderKeyOnly(upstream);
    });
  });

  test('a gap longer than the idle timeout aborts and estimates', () async {
    await _run((upstream, client) async {
      upstream.setScript([
        UpstreamBehavior.sse(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'too late'},
                },
              ],
            }, delayBefore: const Duration(seconds: 2)),
          ],
        ),
      ]);

      final relay = client.relay(_body(stream: true));
      final capture = _Capture.start(relay);
      final started = DateTime.now();
      final usage = await capture.usage.timeout(const Duration(seconds: 2));
      expect(
        DateTime.now().difference(started),
        lessThan(const Duration(seconds: 1)),
      );
      expect(usage.estimated, isTrue);
      expect(capture.frames.join().contains('[DONE]'), isFalse);
      expect(
        usage.promptTokens + usage.completionTokens,
        _estimate(upstream.requests.single.body, capture.frames),
      );
    }, idleTimeout: const Duration(milliseconds: 150));
  });

  test('a drop after output relays an error frame and no DONE', () async {
    await _run((upstream, client) async {
      upstream.setScript([
        const DropUpstream(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
          ],
        ),
      ]);

      final relay = client.relay(_body(stream: true));
      final capture = _Capture.start(relay);
      await capture.done.timeout(const Duration(seconds: 2));
      final usage = await capture.usage.timeout(const Duration(seconds: 2));

      expect(capture.frames.where(_isUnavailableFrame), isNotEmpty);
      expect(capture.frames.join().contains('[DONE]'), isFalse);
      expect(usage.estimated, isTrue);
      expect(
        usage.promptTokens + usage.completionTokens,
        _estimate(upstream.requests.single.body, capture.frames),
      );
      _expectProviderKeyOnly(upstream);
    });
  });

  // CR-0006: a stream that delivered content, a finish reason and the usage
  // chunk is finished. When the provider then closes without its end marker
  // the relay ends it with `[DONE]` and adds no error frame.

  test(
    'a finished stream closed without DONE is ended with one DONE',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.sse(
            frames: _finishedStream,
            promptTokens: 7,
            completionTokens: 3,
            done: false,
          ),
        ]);

        final capture = _Capture.start(client.relay(_body(stream: true)));
        await capture.done.timeout(const Duration(seconds: 2));
        final usage = await capture.usage.timeout(const Duration(seconds: 2));

        expect(capture.frames, isNotEmpty);
        expect(capture.frames.last, 'data: [DONE]\n\n');
        expect(
          capture.frames.where((frame) => frame.contains('[DONE]')),
          hasLength(1),
        );
        expect(capture.frames.where(_isUnavailableFrame), isEmpty);
        expect(usage.promptTokens, 7);
        expect(usage.completionTokens, 3);
        expect(usage.estimated, isFalse);
      });
    },
  );

  test(
    'a finished stream closed with its own DONE keeps exactly that one DONE',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.sse(
            frames: _finishedStream,
            promptTokens: 7,
            completionTokens: 3,
          ),
        ]);

        final capture = _Capture.start(client.relay(_body(stream: true)));
        await capture.done.timeout(const Duration(seconds: 2));
        final usage = await capture.usage.timeout(const Duration(seconds: 2));

        expect(capture.frames.last, 'data: [DONE]\n\n');
        expect(
          capture.frames.where((frame) => frame.contains('[DONE]')),
          hasLength(1),
        );
        expect(capture.frames.where(_isUnavailableFrame), isEmpty);
        expect(usage.promptTokens, 7);
        expect(usage.completionTokens, 3);
        expect(usage.estimated, isFalse);
      });
    },
  );

  // A provider that fails inside its stream describes the failure in its
  // own words. The caller gets the relay's error and nothing of that.

  group('a provider error inside the stream', () {
    test('after text, the text is relayed and usage is estimated', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(frames: [_text, _errorEvent], done: false),
        );

        expect(frames.first, contains('Hi'));
        _expectRelayError(frames, usage, relayed: true);
        expect(usage.estimated, isTrue);
        expect(
          usage.promptTokens + usage.completionTokens,
          _estimate(upstream.requests.single.body, frames),
        );
      });
    });

    test('as the first event relays nothing', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(frames: [_errorEvent], done: false),
        );

        _expectRelayError(frames, usage, relayed: false);
        expect(usage.estimated, isTrue);
        expect(frames, hasLength(1));
      });
    });

    test('after a keep-alive line relays no data', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [_raw(': ping\n\n'), _errorEvent],
            done: false,
          ),
        );

        expect(frames.first, ': ping\n\n');
        _expectRelayError(frames, usage, relayed: false);
      });
    });

    test('behind an event name line is still an error', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [_raw('event: error\n$_errorWire')],
            done: false,
          ),
        );

        _expectRelayError(frames, usage, relayed: false);
      });
    });

    test('with the code of the usage limit is not passed on', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [
              _raw(
                'data: {"error":{"message":"over the quota",'
                '"code":"usage_limit_reached"}}\n\n',
              ),
            ],
            done: false,
          ),
        );

        _expectRelayError(frames, usage, relayed: false);
        expect(frames.join().contains('usage_limit_reached'), isFalse);
        expect(frames.join().contains('over the quota'), isFalse);
      });
    });

    test('that also carries content and usage drops the whole event', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [
              _raw(
                'data: {"error":{"message":"SECRET_PROVIDER_TEXT",'
                '"code":"secret_code"},'
                '"choices":[{"delta":{"content":"leaked"}}],'
                '"usage":{"prompt_tokens":900,"completion_tokens":800}}\n\n',
              ),
            ],
            done: false,
          ),
        );

        _expectRelayError(frames, usage, relayed: false);
        expect(frames.join().contains('leaked'), isFalse);
        expect(usage.estimated, isTrue);
        expect(usage.promptTokens + usage.completionTokens, lessThan(1700));
      });
    });

    test('after the usage chunk keeps the provider token counts', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [
              const UpstreamFrame({
                'id': 'chatcmpl-fake',
                'object': 'chat.completion.chunk',
                'choices': <Object?>[],
                'usage': {'prompt_tokens': 12, 'completion_tokens': 5},
              }),
              _errorEvent,
            ],
            done: false,
          ),
        );

        _expectRelayError(frames, usage, relayed: true);
        expect(usage.estimated, isFalse);
        expect(usage.promptTokens, 12);
        expect(usage.completionTokens, 5);
      });
    });

    test('hides the events after it, in the same chunk and later', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [
              _raw('$_errorWire${_textWire}data: [DONE]\n\n'),
              _text,
              _raw('data: [DONE]\n\n'),
            ],
            done: false,
          ),
        );

        _expectRelayError(frames, usage, relayed: false);
        expect(frames, hasLength(1));
      });
    });

    test(
      'closes the provider request without waiting for the idle limit',
      () async {
        await _run((upstream, client) async {
          upstream.setScript([
            HoldUpstream(frames: [_errorEvent]),
          ]);
          final capture = _Capture.start(client.relay(_body(stream: true)));
          final stopwatch = Stopwatch()..start();
          await capture.done.timeout(const Duration(seconds: 1));

          expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
          final usage = await capture.usage.timeout(const Duration(seconds: 2));
          _expectRelayError(capture.frames, usage, relayed: false);
          await _until(() => upstream.clientCloses == 1);
        });
      },
    );

    test('is not a chunk whose error field is null', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: [
              const UpstreamFrame({
                'id': 'chatcmpl-fake',
                'object': 'chat.completion.chunk',
                'error': null,
                'choices': [
                  {
                    'delta': {'content': 'Hi'},
                  },
                ],
              }),
            ],
            promptTokens: 3,
            completionTokens: 2,
          ),
        );

        expect(frames.first, contains('"error":null'));
        expect(frames.first, contains('Hi'));
        expect(frames.where(_isUnavailableFrame), isEmpty);
        expect(frames.last, 'data: [DONE]\n\n');
        expect(usage.failed, isFalse);
        expect(usage.estimated, isFalse);
        expect(usage.relayed, isTrue);
      });
    });
  });

  // A reply the provider accepted but could not finish: the caller gets
  // one relay error, also when nothing was sent before.

  group('a reply that cannot finish', () {
    test('a drop before any frame ends with one relay error', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          const DropUpstream(frames: []),
        );

        expect(frames, hasLength(1));
        _expectRelayError(frames, usage, relayed: false);
      });
    });

    test('a clean close before any frame ends with one relay error', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(frames: [], done: false),
        );

        expect(frames, hasLength(1));
        _expectRelayError(frames, usage, relayed: false);
      });
    });

    test('silence past the idle limit ends with one relay error', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          const HoldUpstream(frames: []),
        );

        expect(frames, hasLength(1));
        _expectRelayError(frames, usage, relayed: false);
      }, idleTimeout: const Duration(milliseconds: 150));
    });

    test(
      'only a keep-alive line, then a drop, is a reply with no data',
      () async {
        await _run((upstream, client) async {
          final (frames, usage) = await _read(
            upstream,
            client,
            DropUpstream(frames: [_raw(': ping\n\n')]),
          );

          expect(frames.first, ': ping\n\n');
          _expectRelayError(frames, usage, relayed: false);
        });
      },
    );

    test(
      'bytes that are not UTF-8 end the reply with no unhandled error',
      () async {
        // `data: ` then one byte that is not UTF-8, and a blank line.
        final notUtf8 = UpstreamFrame(
          RawEvent.bytes([
            0x64,
            0x61,
            0x74,
            0x61,
            0x3a,
            0x20,
            0xff,
            0x0a,
            0x0a,
          ]),
        );
        final zoneErrors = <Object>[];
        List<String> frames = const [];
        UpstreamUsage? usage;
        await runZonedGuarded(() async {
          await _run((upstream, client) async {
            final read = await _read(
              upstream,
              client,
              DropUpstream(frames: [notUtf8]),
            );
            frames = read.$1;
            usage = read.$2;
          });
        }, (Object error, StackTrace stack) => zoneErrors.add(error));

        expect(zoneErrors, isEmpty, reason: 'unhandled errors: $zoneErrors');
        expect(frames, hasLength(1));
        _expectRelayError(frames, usage!, relayed: false);
      },
    );

    test('a caller cancel before any frame adds nothing', () async {
      await _run((upstream, client) async {
        upstream.setScript([const HoldUpstream(frames: [])]);
        final relay = client.relay(_body(stream: true));
        final capture = _Capture.start(relay);
        expect(await relay.established, isTrue);

        await capture.subscription.cancel();

        final usage = await capture.usage.timeout(const Duration(seconds: 2));
        expect(capture.frames, isEmpty);
        expect(usage.failed, isFalse);
        expect(usage.relayed, isFalse);
      });
    });

    test('a usage chunk followed by a drop still ends with one DONE', () async {
      await _run((upstream, client) async {
        final (frames, usage) = await _read(
          upstream,
          client,
          DropUpstream(frames: [_usageChunk]),
        );

        _expectFinishedWithUsage(frames, usage);
      });
    });

    test(
      'a usage chunk followed by silence still ends with one DONE',
      () async {
        await _run((upstream, client) async {
          final (frames, usage) = await _read(
            upstream,
            client,
            HoldUpstream(frames: [_usageChunk]),
          );

          _expectFinishedWithUsage(frames, usage);
        }, idleTimeout: const Duration(milliseconds: 150));
      },
    );
  });

  test(
    'a non-streaming reply that carries an error is UpstreamUnavailable',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          ErrorUpstream(
            200,
            body:
                '{"error":{"message":"SECRET_PROVIDER_TEXT"},'
                '"usage":{"prompt_tokens":1,"completion_tokens":1}}',
          ),
        ]);

        Object? error;
        try {
          await client.complete(_body()).timeout(const Duration(seconds: 2));
        } catch (caught) {
          error = caught;
        }
        expect(error, isA<UpstreamUnavailable>());
        expect('$error'.contains('SECRET_PROVIDER_TEXT'), isFalse);
      });
    },
  );

  _failureReasons();
  _streamEndings();
  _estimateOfReplyWithoutUsage();
  _cancelledUnansweredCalls();
  _timeLimitedErrorAnswers();
  _crlfLineEnds();
}

// CR-0039: why a provider call failed. The reason is fixed from the status
// before the error body is touched, and no provider text is in it.
void _failureReasons() {
  const secret = '{"error":{"message":"SECRET_UPSTREAM_BODY"}}';

  group('why the provider refused the call', () {
    const byStatus = <(int, FailureReason)>[
      (401, FailureReason.providerKey),
      (403, FailureReason.providerKey),
      (402, FailureReason.providerQuota),
      (400, FailureReason.providerRejected),
      (404, FailureReason.providerRejected),
      (422, FailureReason.providerRejected),
      (500, FailureReason.providerDown),
      (503, FailureReason.providerDown),
      (418, FailureReason.providerRejected),
      // A redirect the client does not follow: any other non-2xx status.
      (301, FailureReason.providerDown),
    ];
    for (final (status, reason) in byStatus) {
      for (final streamed in [false, true]) {
        final how = streamed ? 'streamed' : 'not streamed';
        test('$status, $how: ${reason.wireName}, body hidden', () async {
          await _run((upstream, client) async {
            upstream.setScript([UpstreamBehavior.error(status, body: secret)]);

            expect(await _reasonOf(client, stream: streamed), reason);
          });
        });
      }
    }

    final busyBodies = <String, String>{
      'another error code':
          '{"error":{"code":"rate_limit_exceeded","message":"SECRET_UPSTREAM_BODY"}}',
      'no error code': '{"error":{"message":"SECRET_UPSTREAM_BODY"}}',
      'not JSON': 'try again later',
      'over 64 KB':
          '{"error":{"code":"insufficient_quota","message":"${'x' * 70000}"}}',
    };
    for (final entry in busyBodies.entries) {
      for (final streamed in [false, true]) {
        final how = streamed ? 'streamed' : 'not streamed';
        test('429, $how, ${entry.key}: provider_busy', () async {
          await _run((upstream, client) async {
            upstream.setScript([
              UpstreamBehavior.error(429, body: entry.value),
            ]);

            expect(
              await _reasonOf(client, stream: streamed),
              FailureReason.providerBusy,
            );
          });
        });
      }
    }

    // The code is read inside the bound: a body just under it still counts.
    final underBound =
        '{"error":{"code":"insufficient_quota","message":"${'x' * 60000}"}}';
    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      test('429, $how, insufficient_quota: provider_quota', () async {
        await _run((upstream, client) async {
          upstream.setScript([
            UpstreamBehavior.error(
              429,
              body:
                  '{"error":{"code":"insufficient_quota",'
                  '"message":"SECRET_UPSTREAM_BODY"}}',
            ),
          ]);

          expect(
            await _reasonOf(client, stream: streamed),
            FailureReason.providerQuota,
          );
        });
      });

      test(
        '429, $how, the code inside the 64 KB bound: provider_quota',
        () async {
          await _run((upstream, client) async {
            upstream.setScript([UpstreamBehavior.error(429, body: underBound)]);

            expect(
              await _reasonOf(client, stream: streamed),
              FailureReason.providerQuota,
            );
          });
        },
      );

      test(
        '429, $how, a body that never ends: provider_busy, in time',
        () async {
          final body = StreamController<List<int>>();
          body.add(utf8.encode('{"error":{"code":"insufficient_quota"'));
          addTearDown(body.close);
          await _runWith(
            MockClient.streaming(
              (_, _) async => http.StreamedResponse(body.stream, 429),
            ),
            timeout: const Duration(milliseconds: 300),
            (client) async {
              final stopwatch = Stopwatch()..start();
              expect(
                await _reasonOf(client, stream: streamed),
                FailureReason.providerBusy,
              );
              expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
            },
          );
        },
      );
    }
  });

  group('why the provider could not be reached or did not answer', () {
    test('no answer in time, not streamed: provider_timeout', () async {
      await _run((upstream, client) async {
        upstream.setScript([UpstreamBehavior.stall()]);

        expect(await _reasonOf(client), FailureReason.providerTimeout);
      }, timeout: const Duration(milliseconds: 200));
    });

    test('no answer in time, streamed: provider_timeout', () async {
      await _run((upstream, client) async {
        upstream.setScript([UpstreamBehavior.stall()]);

        expect(
          await _reasonOf(client, stream: true),
          FailureReason.providerTimeout,
        );
      }, timeout: const Duration(milliseconds: 200));
    });

    test(
      'a request that never completes, streamed: provider_timeout',
      () async {
        await _runWith(
          MockClient.streaming(
            (_, _) => Completer<http.StreamedResponse>().future,
          ),
          timeout: const Duration(milliseconds: 200),
          (client) async {
            expect(
              await _reasonOf(client, stream: true),
              FailureReason.providerTimeout,
            );
          },
        );
      },
    );

    test('a connection error is provider_down', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final client = UpstreamClient(
        apiKey: _apiKey,
        baseUrl: Uri.parse('http://127.0.0.1:$port'),
        timeout: const Duration(seconds: 2),
        idleTimeout: const Duration(seconds: 2),
      );
      addTearDown(client.close);

      expect(await _reasonOf(client), FailureReason.providerDown);
      expect(await _reasonOf(client, stream: true), FailureReason.providerDown);
    });

    test('a dropped connection before an answer is provider_down', () async {
      await _runWith(
        MockClient.streaming(
          (_, _) async => throw http.ClientException('connection reset'),
        ),
        (client) async {
          expect(await _reasonOf(client), FailureReason.providerDown);
          expect(
            await _reasonOf(client, stream: true),
            FailureReason.providerDown,
          );
        },
      );
    });
  });

  group('a failure that is not the provider\'s', () {
    // An API key with a line break makes the HTTP client refuse the header,
    // so the call fails before anything is sent.
    MockClient brokenRelay() => MockClient.streaming(
      (_, _) async => throw const FormatException('invalid header value'),
    );

    test('not streamed: is left to the caller', () async {
      await _runWith(brokenRelay(), (client) async {
        await expectLater(
          client.complete(_body()),
          throwsA(isA<FormatException>()),
        );
      });
    });

    test('streamed: relay_error', () async {
      await _runWith(brokenRelay(), (client) async {
        expect(await _reasonOf(client, stream: true), FailureReason.relayError);
      });
    });

    test('a socket error inside an accepted reply is reply_broken', () async {
      await _runWith(
        MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream<List<int>>.error(const SocketException('reset')),
            200,
          ),
        ),
        (client) async {
          expect(await _reasonOf(client), FailureReason.replyBroken);
        },
      );
    });
  });

  group('an error body that cannot be drained', () {
    const cases = <(int, FailureReason)>[
      (401, FailureReason.providerKey),
      (429, FailureReason.providerBusy),
      (500, FailureReason.providerDown),
    ];
    for (final (status, reason) in cases) {
      for (final streamed in [false, true]) {
        final how = streamed ? 'streamed' : 'not streamed';
        test('$status, $how: keeps ${reason.wireName}', () async {
          await _runWith(
            MockClient.streaming(
              (_, _) async => http.StreamedResponse(
                Stream<List<int>>.error(
                  http.ClientException('connection lost mid-body'),
                ),
                status,
              ),
            ),
            (client) async {
              expect(await _reasonOf(client, stream: streamed), reason);
            },
          );
        });
      }
    }
  });

  group('a 2xx body that is not a usable reply', () {
    final bodies = <String, String>{
      'invalid JSON': 'not json',
      'an error object': '{"error":{"message":"SECRET_PROVIDER_TEXT"}}',
      'no usage': '{"id":"chatcmpl-fake","choices":[]}',
    };
    for (final entry in bodies.entries) {
      test('${entry.key}: reply_broken', () async {
        await _runWith(
          MockClient((_) async => http.Response(entry.value, 200)),
          (client) async {
            expect(await _reasonOf(client), FailureReason.replyBroken);
          },
        );
      });
    }

    test('invalid UTF-8: reply_broken', () async {
      await _runWith(
        MockClient.streaming(
          (_, _) async =>
              http.StreamedResponse(Stream.value([0x7b, 0xff, 0x7d]), 200),
        ),
        (client) async {
          expect(await _reasonOf(client), FailureReason.replyBroken);
        },
      );
    });
  });
}

// CR-0039: how a relayed stream ended, as the relay's usage reports it.
void _streamEndings() {
  group('how a relayed stream ended', () {
    final broken = <String, UpstreamBehavior>{
      'a provider error': _sse([_text, _errorEvent]),
      'a drop after text': const DropUpstream(frames: [_text]),
      'a drop before any frame': const DropUpstream(frames: []),
      'a clean close before any frame': _sse([]),
    };
    for (final entry in broken.entries) {
      test('${entry.key}: reply_broken', () async {
        await _run((upstream, client) async {
          final (_, usage) = await _read(upstream, client, entry.value);

          expect(usage.failure, FailureReason.replyBroken);
          expect(usage.stopped, isFalse);
        });
      });
    }

    test('silence past the idle limit: provider_timeout', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          const HoldUpstream(frames: []),
        );

        expect(usage.failure, FailureReason.providerTimeout);
        expect(usage.failed, isTrue);
      }, idleTimeout: const Duration(milliseconds: 150));
    });

    test('silence after the usage chunk: no failure', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          HoldUpstream(frames: [_usageChunk]),
        );

        expect(usage.failure, isNull);
        expect(usage.stopped, isFalse);
        expect(usage.failed, isFalse);
      }, idleTimeout: const Duration(milliseconds: 150));
    });

    test('a finished stream: no failure, not stopped', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          UpstreamBehavior.sse(
            frames: _finishedStream,
            promptTokens: 7,
            completionTokens: 3,
          ),
        );

        expect(usage.failure, isNull);
        expect(usage.stopped, isFalse);
      });
    });

    test('a caller cancel after text: stopped', () async {
      await _run((upstream, client) async {
        final usage = await _cancelAfter(
          upstream,
          client,
          HoldUpstream(frames: [_text]),
        );

        expect(usage.failure, isNull);
        expect(usage.stopped, isTrue);
      });
    });

    test('a caller cancel after the end marker: not stopped', () async {
      await _run((upstream, client) async {
        final usage = await _cancelAfter(
          upstream,
          client,
          HoldUpstream(frames: [_raw('data: [DONE]\n\n')]),
        );

        expect(usage.failure, isNull);
        expect(usage.stopped, isFalse);
      });
    });

    test('a caller cancel after the usage chunk: stopped', () async {
      await _run((upstream, client) async {
        final usage = await _cancelAfter(
          upstream,
          client,
          HoldUpstream(frames: [_usageChunk]),
        );

        expect(usage.failure, isNull);
        expect(usage.stopped, isTrue);
        expect(usage.promptTokens, 12);
      });
    });

    test('a caller cancel before any frame: stopped', () async {
      await _run((upstream, client) async {
        final usage = await _cancelAfter(
          upstream,
          client,
          const HoldUpstream(frames: []),
          afterEstablished: true,
        );

        expect(usage.failure, isNull);
        expect(usage.stopped, isTrue);
        expect(usage.relayed, isFalse);
      });
    });
  });
}

/// Calls the provider once, [stream]ed or not, against a call it does not
/// accept, and returns the reason it reports. Fails when the call is
/// accepted, when provider text is in the error, or when nothing is relayed.
Future<FailureReason> _reasonOf(
  UpstreamClient client, {
  bool stream = false,
}) async {
  if (!stream) {
    Object? error;
    try {
      await client.complete(_body()).timeout(const Duration(seconds: 2));
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<UpstreamUnavailable>(), reason: 'got: $error');
    final failure = error as UpstreamUnavailable;
    expect('$failure', 'UpstreamUnavailable');
    expect(failure.reason, isNotNull);
    return failure.reason;
  }
  final relay = client.relay(_body(stream: true));
  final capture = _Capture.start(relay);
  expect(await relay.established.timeout(const Duration(seconds: 2)), isFalse);
  final usage = await capture.usage.timeout(const Duration(seconds: 2));
  await capture.done.timeout(const Duration(seconds: 2));
  expect(capture.frames, isEmpty);
  expect(usage.relayed, isFalse);
  expect(usage.failed, isFalse);
  expect(usage.failure, isNotNull);
  return usage.failure!;
}

/// Runs [body] with a client whose HTTP client is [http], so answers the
/// fake provider cannot write can be given.
Future<void> _runWith(
  http.Client http,
  Future<void> Function(UpstreamClient client) body, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final client = UpstreamClient(
    apiKey: _apiKey,
    baseUrl: Uri.parse('http://upstream.test'),
    timeout: timeout,
    idleTimeout: const Duration(seconds: 2),
    httpClient: http,
  );
  try {
    await body(client);
  } finally {
    await client.close();
  }
}

/// Relays [behavior], cancels the caller as soon as [framesSeen] frames
/// arrived (none, unless given), and returns the usage.
Future<UpstreamUsage> _cancelAfter(
  FakeUpstream upstream,
  UpstreamClient client,
  UpstreamBehavior behavior, {
  bool afterEstablished = false,
}) async {
  upstream.setScript([behavior]);
  final relay = client.relay(_body(stream: true));
  final capture = _Capture.start(relay);
  if (afterEstablished) {
    expect(await relay.established.timeout(const Duration(seconds: 2)), isTrue);
  } else {
    await _until(() => capture.frames.isNotEmpty);
  }
  await capture.subscription.cancel();
  return capture.usage.timeout(const Duration(seconds: 2));
}

/// A stream the fake provider serves exactly as [frames]: no usage chunk
/// and no end marker of its own.
UpstreamBehavior _sse(List<UpstreamFrame> frames) =>
    UpstreamBehavior.sse(frames: frames, done: false);

/// One content frame of the provider.
const _text = UpstreamFrame({
  'choices': [
    {
      'delta': {'content': 'Hi'},
    },
  ],
});

/// The same content frame, as raw stream bytes.
const _textWire = 'data: {"choices":[{"delta":{"content":"Hi"}}]}\n\n';

/// A provider error on the wire. Its message and code must never leave
/// the relay.
const _errorWire =
    'data: {"error":{"message":"SECRET_PROVIDER_TEXT",'
    '"code":"secret_code"}}\n\n';

/// A provider error, as one frame.
final _errorEvent = _raw(_errorWire);

/// A usage chunk of the provider.
const _usageChunk = UpstreamFrame({
  'id': 'chatcmpl-fake',
  'object': 'chat.completion.chunk',
  'choices': <Object?>[],
  'usage': {'prompt_tokens': 12, 'completion_tokens': 5},
});

/// What a reply ends with when the provider sent its usage and then
/// stopped: one end marker, the provider's counts, and no error frame.
void _expectFinishedWithUsage(List<String> frames, UpstreamUsage usage) {
  expect(frames.last, 'data: [DONE]\n\n');
  expect(frames.where((frame) => frame.contains('[DONE]')), hasLength(1));
  expect(frames.where(_isUnavailableFrame), isEmpty);
  expect(usage.failed, isFalse);
  expect(usage.estimated, isFalse);
  expect(usage.relayed, isTrue);
  expect(usage.promptTokens, 12);
  expect(usage.completionTokens, 5);
}

/// [text] as it is on the wire: one frame holding raw stream bytes.
UpstreamFrame _raw(String text) => UpstreamFrame(RawEvent(text));

/// Relays [behavior] to the end and returns the frames and the usage.
Future<(List<String>, UpstreamUsage)> _read(
  FakeUpstream upstream,
  UpstreamClient client,
  UpstreamBehavior behavior,
) async {
  upstream.setScript([behavior]);
  final capture = _Capture.start(client.relay(_body(stream: true)));
  await capture.done.timeout(const Duration(seconds: 2));
  final usage = await capture.usage.timeout(const Duration(seconds: 2));
  return (capture.frames, usage);
}

/// What a reply that ends in failure gives the caller: one relay error
/// frame, last; no end marker; nothing of the provider's own error.
void _expectRelayError(
  List<String> frames,
  UpstreamUsage usage, {
  required bool relayed,
}) {
  final wire = frames.join();
  expect(frames, isNotEmpty);
  expect(frames.where(_isUnavailableFrame), hasLength(1));
  expect(_isUnavailableFrame(frames.last), isTrue);
  expect(wire.contains('[DONE]'), isFalse);
  expect(wire.contains('SECRET_PROVIDER_TEXT'), isFalse);
  expect(wire.contains('secret_code'), isFalse);
  expect(usage.failed, isTrue);
  expect(usage.relayed, relayed);
}

/// A stream's content frame and its finish frame; the usage chunk follows.
const _finishedStream = [
  UpstreamFrame({
    'choices': [
      {
        'delta': {'content': 'hi'},
      },
    ],
  }),
  UpstreamFrame({
    'choices': [
      {'delta': {}, 'finish_reason': 'stop'},
    ],
  }),
];

Map<String, Object?> _body({bool stream = false}) {
  return {
    'model': 'client-model',
    'messages': [
      {'role': 'user', 'content': 'hello'},
    ],
    if (stream) 'stream': true,
  };
}

Future<void> _run(
  Future<void> Function(FakeUpstream upstream, UpstreamClient client) body, {
  Duration timeout = const Duration(seconds: 2),
  Duration idleTimeout = const Duration(seconds: 2),
}) async {
  final upstream = await FakeUpstream.start();
  final client = UpstreamClient(
    apiKey: _apiKey,
    baseUrl: Uri.parse(upstream.baseUrl),
    timeout: timeout,
    idleTimeout: idleTimeout,
  );
  try {
    await body(upstream, client);
  } finally {
    await client.close();
    await upstream.close();
  }
}

Future<void> _expectUnavailable(
  Future<UpstreamCompletion> Function() call,
) async {
  Object? error;
  try {
    await call().timeout(const Duration(seconds: 2));
  } catch (caught) {
    error = caught;
  }
  expect(error, isA<UpstreamUnavailable>());
  expect('$error'.contains('SECRET_UPSTREAM_BODY'), isFalse);
  expect('$error'.contains('upstream failure'), isFalse);
}

void _expectProviderKeyOnly(FakeUpstream upstream) {
  expect(upstream.requests, isNotEmpty);
  for (final request in upstream.requests) {
    expect(request.path, endsWith('/chat/completions'));
    expect(request.headers['authorization'], 'Bearer $_apiKey');
    final haystack = '${request.headers} ${request.body}';
    expect(haystack.contains(_userToken), isFalse);
  }
}

// The provider may end stream lines with LF or CRLF, also mixed.
void _crlfLineEnds() {
  const textPayload = '{"choices":[{"delta":{"content":"Hi"}}]}';
  const actionPayload =
      r'{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1",'
      r'"function":{"name":"add_item","arguments":"{\"a\":1}"}}]}}]}';
  const usagePayload =
      '{"id":"chatcmpl-fake","object":"chat.completion.chunk",'
      '"choices":[],"usage":{"prompt_tokens":12,"completion_tokens":5}}';

  String event(String payload, String end) => 'data: $payload$end$end';

  Future<UpstreamUsage> stopAfterTextEvent(List<int> eventBytes) async {
    final body = StreamController<List<int>>();
    try {
      late UpstreamUsage usage;
      await _runWith(
        MockClient.streaming(
          (_, _) async => http.StreamedResponse(body.stream, 200),
        ),
        (client) async {
          final capture = _Capture.start(client.relay(_body(stream: true)));
          body.add(eventBytes);
          await _until(() => capture.frames.isNotEmpty);
          await capture.subscription.cancel();
          usage = await capture.usage.timeout(const Duration(seconds: 2));
        },
      );
      return usage;
    } finally {
      if (!body.isClosed) await body.close();
    }
  }

  group('CRLF line ends', () {
    test(
      'CRLF events read like LF events and are forwarded unchanged',
      () async {
        const payloads = [textPayload, actionPayload, usagePayload, '[DONE]'];
        final lfWire = utf8.encode(
          [for (final payload in payloads) event(payload, '\n')].join(),
        );
        final lfEvents = [for (final payload in payloads) event(payload, '\n')];
        final crlfEvents = [
          for (final payload in payloads) event(payload, '\r\n'),
        ];

        final (lfFrames, lfUsage) = await _readChunks([lfWire]);
        expect(lfFrames.join(), utf8.decode(lfWire));
        expect(utf8.encode(lfFrames.join()), lfWire);
        expect(lfFrames, lfEvents);

        final body = StreamController<List<int>>();
        late List<String> crlfFrames;
        late UpstreamUsage crlfUsage;
        try {
          await _runWith(
            MockClient.streaming(
              (_, _) async => http.StreamedResponse(body.stream, 200),
            ),
            (client) async {
              final capture = _Capture.start(client.relay(_body(stream: true)));
              body.add(utf8.encode(crlfEvents.first));
              await _until(() => capture.frames.isNotEmpty);
              expect(capture.frames, [crlfEvents.first]);
              for (final item in crlfEvents.skip(1)) {
                body.add(utf8.encode(item));
              }
              await body.close();
              await capture.done.timeout(const Duration(seconds: 2));
              crlfUsage = await capture.usage.timeout(
                const Duration(seconds: 2),
              );
              crlfFrames = capture.frames;
            },
          );
        } finally {
          if (!body.isClosed) await body.close();
        }

        expect(crlfFrames, crlfEvents);
        expect(crlfFrames.join(), crlfEvents.join());
        expect(_streamPayloads(crlfFrames), _streamPayloads(lfFrames));
        expect(_streamPayloads(crlfFrames), [
          jsonDecode(textPayload),
          jsonDecode(actionPayload),
          jsonDecode(usagePayload),
          '[DONE]',
        ]);
        for (final usage in [lfUsage, crlfUsage]) {
          expect(usage.promptTokens, 12);
          expect(usage.completionTokens, 5);
          expect(usage.estimated, isFalse);
        }
      },
    );

    test('a CRLF stream gives the same result at any chunking', () async {
      final wire = utf8.encode(
        [
          event('{"choices":[{"delta":{"content":"مرحبا"}}]}', '\r\n'),
          event('{"choices":[{"delta":{"content":" بالعالم"}}]}', '\r\n'),
          event(usagePayload, '\r\n'),
          event('[DONE]', '\r\n'),
        ].join(),
      );
      final expected = utf8.decode(wire);
      final (unsplitFrames, unsplitUsage) = await _readChunks([wire]);
      expect(unsplitFrames.join(), expected);
      expect(unsplitFrames, hasLength(4));

      Future<void> expectSame(List<List<int>> chunks, String label) async {
        final (frames, usage) = await _readChunks(chunks);
        expect(frames.join(), expected, reason: label);
        expect(frames.length, unsplitFrames.length, reason: label);
        expect(usage.promptTokens, unsplitUsage.promptTokens, reason: label);
        expect(
          usage.completionTokens,
          unsplitUsage.completionTokens,
          reason: label,
        );
        expect(usage.estimated, unsplitUsage.estimated, reason: label);
        expect(usage.estimated, isFalse, reason: label);
      }

      for (final size in [1, 2, 3, 7]) {
        final chunks = <List<int>>[
          for (var i = 0; i < wire.length; i += size)
            wire.sublist(i, i + size > wire.length ? wire.length : i + size),
        ];
        await expectSame(chunks, 'chunk size $size');
      }
      for (var cut = 1; cut < wire.length; cut++) {
        await expectSame([
          wire.sublist(0, cut),
          wire.sublist(cut),
        ], 'split at $cut');
      }
    });

    test('a stopped CRLF reply has the same estimate as one with LF', () async {
      final lf = await stopAfterTextEvent(
        utf8.encode(event(textPayload, '\n')),
      );
      final crlf = await stopAfterTextEvent(
        utf8.encode(event(textPayload, '\r\n')),
      );

      expect(lf.stopped, isTrue);
      expect(crlf.stopped, isTrue);
      expect(lf.estimated, isTrue);
      expect(crlf.estimated, isTrue);
      expect(crlf.completionTokens, lf.completionTokens);
      expect(crlf.completionTokens, 1);
      expect(crlf.promptTokens, lf.promptTokens);
    });

    test('a mixed LF and CRLF stream forwards each event unchanged', () async {
      final events = [
        'data: {"choices":[{"delta":{"content":"one"}}]}\r\n\n',
        'data: {"choices":[{"delta":{"content":"two"}}]}\n\r\n',
        event(usagePayload, '\r\n'),
        event('[DONE]', '\n'),
      ];
      final wire = utf8.encode(events.join());
      final (frames, usage) = await _readChunks([wire]);

      expect(frames, events);
      expect(frames.join(), utf8.decode(wire));
      expect(usage.promptTokens, 12);
      expect(usage.completionTokens, 5);
      expect(usage.estimated, isFalse);
    });

    test('a CRLF provider error hides the error and later events', () async {
      final textCrlf = event(textPayload, '\r\n');
      final errorCrlf = _errorWire.replaceAll('\n', '\r\n');
      final wire = utf8.encode(
        [
          textCrlf,
          errorCrlf,
          event('{"choices":[{"delta":{"content":"later"}}]}', '\r\n'),
          event('[DONE]', '\r\n'),
        ].join(),
      );
      final (frames, usage) = await _readChunks([wire]);

      _expectRelayError(frames, usage, relayed: true);
      expect(frames, hasLength(2));
      expect(frames.first, textCrlf);
      expect(frames.join().contains('later'), isFalse);
    });

    test('a split CRLF provider error is hidden at every byte', () async {
      final textCrlf = event(textPayload, '\r\n');
      final errorCrlf = _errorWire.replaceAll('\n', '\r\n');
      final wire = utf8.encode(
        [
          textCrlf,
          errorCrlf,
          event('{"choices":[{"delta":{"content":"later"}}]}', '\r\n'),
          event('[DONE]', '\r\n'),
        ].join(),
      );
      for (var cut = 1; cut < wire.length; cut++) {
        final (frames, usage) = await _readChunks([
          wire.sublist(0, cut),
          wire.sublist(cut),
        ]);

        _expectRelayError(frames, usage, relayed: true);
        expect(frames, hasLength(2), reason: 'split at $cut');
        expect(frames.first, textCrlf, reason: 'split at $cut');
        expect(frames.join().contains('later'), isFalse);
      }
    });
  });
}

Future<(List<String>, UpstreamUsage)> _readChunks(
  List<List<int>> chunks,
) async {
  late List<String> frames;
  late UpstreamUsage usage;
  await _runWith(
    MockClient.streaming(
      (_, _) async => http.StreamedResponse(Stream.fromIterable(chunks), 200),
    ),
    (client) async {
      final capture = _Capture.start(client.relay(_body(stream: true)));
      await capture.done.timeout(const Duration(seconds: 2));
      usage = await capture.usage.timeout(const Duration(seconds: 2));
      frames = capture.frames;
    },
  );
  return (frames, usage);
}

List<Object?> _streamPayloads(List<String> frames) {
  final result = <Object?>[];
  for (final frame in frames) {
    for (final line in frame.split(RegExp(r'\r\n|\r|\n'))) {
      if (!line.startsWith('data:')) continue;
      final value = line.substring(5).trim();
      result.add(value == '[DONE]' ? value : jsonDecode(value));
    }
  }
  return result;
}

// CR-0040: a stopped or broken reply without usage is estimated from the
// UTF-8 bytes the model wrote, not from the frames it came in.
void _estimateOfReplyWithoutUsage() {
  UpstreamFrame content(String text) => UpstreamFrame({
    'choices': [
      {
        'delta': {'content': text},
      },
    ],
  });

  Map<String, Object?> callFrameData({
    String? id,
    String? name,
    String? arguments,
  }) => {
    'choices': [
      {
        'delta': {
          'tool_calls': [
            {
              'index': 0,
              'id': ?id,
              'function': {'name': ?name, 'arguments': ?arguments},
            },
          ],
        },
      },
    ],
  };

  void expectEstimate(
    UpstreamUsage usage,
    FakeUpstream upstream,
    int completionTokens,
  ) {
    expect(usage.completionTokens, completionTokens);
    expect(usage.estimated, isTrue);
    expect(usage.promptTokens, upstream.requests.single.body.length ~/ 4);
  }

  group('the estimate of a reply without usage', () {
    test('40 pieces of 5 characters, stopped after the 40th: 50', () async {
      await _run((upstream, client) async {
        upstream.setScript([
          HoldUpstream(frames: [for (var i = 0; i < 40; i++) content('abcde')]),
        ]);
        final relay = client.relay(_body(stream: true));
        final capture = _Capture.start(relay);
        await _until(() => capture.frames.length == 40);
        await capture.subscription.cancel();
        final usage = await capture.usage.timeout(const Duration(seconds: 2));

        expectEstimate(usage, upstream, 50);
      });
    });

    test('the same 200 characters in one piece: 50', () async {
      await _run((upstream, client) async {
        final usage = await _cancelAfter(
          upstream,
          client,
          HoldUpstream(frames: [content(List.filled(40, 'abcde').join())]),
        );

        expectEstimate(usage, upstream, 50);
      });
    });

    test('Arabic letters count two bytes each: 20 letters -> 10', () async {
      await _run((upstream, client) async {
        final arabic = List.filled(20, 'م').join();
        final (_, usage) = await _read(
          upstream,
          client,
          _sse([content(arabic)]),
        );

        expectEstimate(usage, upstream, 10);
      });
    });

    test('a surrogate pair split over two pieces counts 4 bytes', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          _sse([
            _raw('data: {"choices":[{"delta":{"content":"\\ud83d"}}]}\n\n'),
            _raw('data: {"choices":[{"delta":{"content":"\\ude00"}}]}\n\n'),
          ]),
        );

        expectEstimate(usage, upstream, 1);
      });
    });

    test(
      'a half-sent action counts name and arguments as when whole',
      () async {
        await _run((upstream, client) async {
          final (_, whole) = await _read(
            upstream,
            client,
            _sse([
              UpstreamFrame(
                callFrameData(
                  id: 'call_1',
                  name: 'add_item',
                  arguments: '{"a":1}',
                ),
              ),
            ]),
          );
          expect(whole.estimated, isTrue);
          expect(whole.completionTokens, 4);
          expect(whole.promptTokens, upstream.requests.single.body.length ~/ 4);
        });
        await _run((upstream, client) async {
          final (_, split) = await _read(
            upstream,
            client,
            _sse([
              UpstreamFrame(callFrameData(id: 'call_1', name: 'add_')),
              UpstreamFrame(callFrameData(name: 'item')),
              UpstreamFrame(callFrameData(arguments: '{"a":')),
              UpstreamFrame(callFrameData(arguments: '1}')),
            ]),
          );
          expect(split.estimated, isTrue);
          expect(split.completionTokens, 4);
          expect(split.promptTokens, upstream.requests.single.body.length ~/ 4);
        });
      },
    );

    test('a half-sent action with no usable id is counted too', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          _sse([
            UpstreamFrame(callFrameData(id: '', name: 'add_')),
            UpstreamFrame(callFrameData(name: 'item')),
            UpstreamFrame(callFrameData(arguments: '{"a":')),
            UpstreamFrame(callFrameData(arguments: '1}')),
          ]),
        );

        expectEstimate(usage, upstream, 4);
      });
    });

    test('refusal, reasoning and reasoning_content are counted', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          _sse([
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {
                    'refusal': 'abcd',
                    'reasoning': 'efgh',
                    'reasoning_content': 'ijkl',
                  },
                },
              ],
            }),
          ]),
        );

        expectEstimate(usage, upstream, 3);
      });
    });

    test('wrong types and pieces with no text add nothing', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          _sse([
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'role': 'assistant'},
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {
                    'content': 5,
                    'refusal': 5,
                    'reasoning': 5,
                    'reasoning_content': 5,
                  },
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      {
                        'index': 0,
                        'id': 'call_1',
                        'function': {'name': 5, 'arguments': 5},
                      },
                    ],
                  },
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {
                    'function_call': {'name': 'add_item', 'arguments': '{}'},
                  },
                },
              ],
            }),
            _raw(': ping\n\n'),
          ]),
        );

        expectEstimate(usage, upstream, 0);
      });
    });

    test(
      'rounding happens once on the total: 3 pieces of 1 byte -> 1',
      () async {
        await _run((upstream, client) async {
          final (_, usage) = await _read(
            upstream,
            client,
            _sse([content('a'), content('b'), content('c')]),
          );

          expectEstimate(usage, upstream, 1);
        });
      },
    );

    test('a broken stream without usage uses the same rule', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          DropUpstream(frames: [content('hello')]),
        );

        expectEstimate(usage, upstream, 2);
      });
    });

    test('a silent stream without usage uses the same rule', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          HoldUpstream(frames: [content('hello')]),
        );

        expectEstimate(usage, upstream, 2);
      }, idleTimeout: const Duration(milliseconds: 200));
    });

    test('provider error text after content is not counted', () async {
      await _run((upstream, client) async {
        final (_, usage) = await _read(
          upstream,
          client,
          _sse([content('Hi'), _errorEvent]),
        );

        expectEstimate(usage, upstream, 1);
      });
    });

    test(
      'when the usage chunk arrived, the provider numbers are used',
      () async {
        await _run((upstream, client) async {
          final (_, usage) = await _read(
            upstream,
            client,
            UpstreamBehavior.sse(
              frames: [content('hello world')],
              promptTokens: 12,
              completionTokens: 34,
            ),
          );

          expect(usage.promptTokens, 12);
          expect(usage.completionTokens, 34);
          expect(usage.estimated, isFalse);
        });
      },
    );
  });
}

// CR-0040: a provider call the time limit gives up on is cancelled, and a
// late answer is not left with its body unread.
void _cancelledUnansweredCalls() {
  group('an unanswered streamed call is cancelled', () {
    test(
      'a send that never completes: aborted at the limit, provider_timeout',
      () async {
        Future<void>? abortTrigger;
        await _runWith(
          MockClient.streaming((request, _) {
            abortTrigger = (request as http.Abortable).abortTrigger;
            return Completer<http.StreamedResponse>().future;
          }),
          timeout: const Duration(milliseconds: 200),
          (client) async {
            expect(
              await _reasonOf(client, stream: true),
              FailureReason.providerTimeout,
            );
            await abortTrigger!.timeout(const Duration(seconds: 1));
          },
        );
      },
    );

    test(
      'a late answer after the limit: its body is listened to and cancelled',
      () async {
        final body = StreamController<List<int>>();
        final listened = Completer<void>();
        final cancelled = Completer<void>();
        body.onListen = () {
          if (!listened.isCompleted) listened.complete();
        };
        body.onCancel = () {
          if (!cancelled.isCompleted) cancelled.complete();
        };
        addTearDown(() {
          unawaited(body.close());
        });
        final zoneErrors = <Object>[];
        Object? failure;
        await runZonedGuarded(() async {
          try {
            await _runWith(
              MockClient.streaming((_, _) async {
                await Future<void>.delayed(const Duration(milliseconds: 400));
                return http.StreamedResponse(body.stream, 200);
              }),
              timeout: const Duration(milliseconds: 200),
              (client) async {
                expect(
                  await _reasonOf(client, stream: true),
                  FailureReason.providerTimeout,
                );
                await listened.future.timeout(const Duration(seconds: 2));
                await cancelled.future.timeout(const Duration(seconds: 2));
              },
            );
          } catch (error) {
            failure = error;
          }
        }, (Object error, StackTrace stack) => zoneErrors.add(error));
        expect(failure, isNull, reason: '$failure');
        expect(zoneErrors, isEmpty);
      },
    );
  });
}

// CR-0040: an error answer whose body never ends is bounded by the time
// limit, keeps the reason of its status, and its call is cancelled.
void _timeLimitedErrorAnswers() {
  group('a time-limited error answer', () {
    test(
      'status 500 with a body that never ends: provider_down, call aborted',
      () async {
        final body = StreamController<List<int>>();
        final listened = Completer<void>();
        final cancelled = Completer<void>();
        body.onListen = () {
          if (!listened.isCompleted) listened.complete();
        };
        body.onCancel = () {
          if (!cancelled.isCompleted) cancelled.complete();
        };
        addTearDown(() {
          unawaited(body.close());
        });
        Future<void>? abortTrigger;
        await _runWith(
          MockClient.streaming((request, _) async {
            abortTrigger = (request as http.Abortable).abortTrigger;
            return http.StreamedResponse(body.stream, 500);
          }),
          timeout: const Duration(milliseconds: 200),
          (client) async {
            final stopwatch = Stopwatch()..start();
            expect(
              await _reasonOf(client, stream: true),
              FailureReason.providerDown,
            );
            expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
            await abortTrigger!.timeout(const Duration(seconds: 1));
            await listened.future.timeout(const Duration(seconds: 1));
            await cancelled.future.timeout(const Duration(seconds: 1));
          },
        );
      },
    );

    test(
      'status 500 with a body ticking every 50 ms: provider_down, call aborted',
      () async {
        late StreamController<List<int>> body;
        Timer? ticker;
        final cancelled = Completer<void>();
        body = StreamController<List<int>>(
          onListen: () {
            ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
              if (!body.isClosed) body.add(utf8.encode('x'));
            });
          },
          onCancel: () {
            ticker?.cancel();
            if (!cancelled.isCompleted) cancelled.complete();
          },
        );
        addTearDown(() {
          ticker?.cancel();
          unawaited(body.close());
        });
        Future<void>? abortTrigger;
        await _runWith(
          MockClient.streaming((request, _) async {
            abortTrigger = (request as http.Abortable).abortTrigger;
            return http.StreamedResponse(body.stream, 500);
          }),
          timeout: const Duration(milliseconds: 200),
          (client) async {
            final stopwatch = Stopwatch()..start();
            expect(
              await _reasonOf(client, stream: true),
              FailureReason.providerDown,
            );
            expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
            await abortTrigger!.timeout(const Duration(seconds: 1));
            await cancelled.future.timeout(const Duration(seconds: 1));
          },
        );
      },
    );

    test(
      'status 429 with a body that never ends: provider_busy, call aborted',
      () async {
        final body = StreamController<List<int>>();
        addTearDown(() {
          unawaited(body.close());
        });
        Future<void>? abortTrigger;
        await _runWith(
          MockClient.streaming((request, _) async {
            abortTrigger = (request as http.Abortable).abortTrigger;
            return http.StreamedResponse(body.stream, 429);
          }),
          timeout: const Duration(milliseconds: 200),
          (client) async {
            final stopwatch = Stopwatch()..start();
            expect(
              await _reasonOf(client, stream: true),
              FailureReason.providerBusy,
            );
            expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
            await abortTrigger!.timeout(const Duration(seconds: 1));
          },
        );
      },
    );

    test(
      'status 429 with chunks trickling faster than the limit: ends at one limit',
      () async {
        late StreamController<List<int>> body;
        Timer? ticker;
        body = StreamController<List<int>>(
          onListen: () {
            ticker = Timer.periodic(const Duration(milliseconds: 280), (_) {
              if (!body.isClosed) body.add(utf8.encode('{'));
            });
          },
          onCancel: () {
            ticker?.cancel();
          },
        );
        addTearDown(() {
          ticker?.cancel();
          unawaited(body.close());
        });
        Future<void>? abortTrigger;
        await _runWith(
          MockClient.streaming((request, _) async {
            abortTrigger = (request as http.Abortable).abortTrigger;
            return http.StreamedResponse(body.stream, 429);
          }),
          timeout: const Duration(milliseconds: 300),
          (client) async {
            final stopwatch = Stopwatch()..start();
            expect(
              await _reasonOf(client, stream: true),
              FailureReason.providerBusy,
            );
            expect(
              stopwatch.elapsed,
              lessThan(const Duration(milliseconds: 450)),
            );
            await abortTrigger!.timeout(const Duration(seconds: 1));
          },
        );
      },
    );
  });
}

int _estimate(String requestBody, List<String> frames) {
  final written = StringBuffer();
  for (final frame in frames) {
    if (_isUnavailableFrame(frame)) continue;
    final payload = _payload(frame);
    if (!payload.startsWith('{')) continue;
    final decoded = jsonDecode(payload);
    if (decoded is! Map) continue;
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) continue;
    final choice = choices.first;
    if (choice is! Map) continue;
    final delta = choice['delta'];
    if (delta is! Map) continue;
    for (final field in const [
      'content',
      'refusal',
      'reasoning',
      'reasoning_content',
    ]) {
      final value = delta[field];
      if (value is String) written.write(value);
    }
    final calls = delta['tool_calls'];
    if (calls is List) {
      for (final call in calls) {
        if (call is! Map) continue;
        final function = call['function'];
        if (function is! Map) continue;
        final name = function['name'];
        final arguments = function['arguments'];
        if (name is String) written.write(name);
        if (arguments is String) written.write(arguments);
      }
    }
  }
  final bytes = utf8.encode(written.toString()).length;
  return requestBody.length ~/ 4 + (bytes + 3) ~/ 4;
}

bool _isUnavailableFrame(String frame) {
  final payload = _payload(frame);
  if (!payload.startsWith('{')) return false;
  final decoded = jsonDecode(payload);
  if (decoded is! Map) return false;
  final error = decoded['error'];
  if (error is! Map) return false;
  return error['code'] == 'upstream_unavailable';
}

String _payload(String frame) {
  final trimmed = frame.trim();
  if (trimmed.startsWith('data:')) return trimmed.substring(5).trim();
  return trimmed;
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for a relay frame');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

final class _Capture {
  _Capture(this.frames, this.done, this.usage, this.subscription);

  static _Capture start(UpstreamRelay relay) {
    final frames = <String>[];
    final done = Completer<void>();
    final subscription = relay.frames.listen(
      frames.add,
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
    );
    unawaited(
      done.future.then<void>(
        (void value) {},
        onError: (Object error, StackTrace stack) {},
      ),
    );
    return _Capture(frames, done.future, relay.usage, subscription);
  }

  final List<String> frames;
  final Future<void> done;
  final Future<UpstreamUsage> usage;
  final StreamSubscription<String> subscription;
}

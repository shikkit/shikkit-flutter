import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/cost/history_compactor.dart';
import 'package:shikkit_core/src/loop/history_entry.dart';
import 'package:test/test.dart';

void main() {
  const compactor = HistoryCompactor();
  const placeholder = HistoryCompactor.placeholder;

  test('no policy leaves the entries unchanged', () {
    final entries = _conversation();
    final compacted = compactor.compact(entries);
    expect(compacted.entries, same(entries));
    expect(compacted.droppedStaleChars, 0);
    expect(compacted.droppedTextChars, 0);
    expect(compacted.diagnostics, isEmpty);
  });

  test('a policy with no limits is a no-op', () {
    final entries = _conversation();
    final compacted = compactor.compact(entries, policy: const HistoryPolicy());
    expect(compacted.entries, same(entries));
    expect(compacted.droppedStaleChars, 0);
    expect(compacted.droppedTextChars, 0);
    expect(compacted.diagnostics, isEmpty);
  });

  test(
    'staleResultAfterTurns replaces old tool results and keeps the pair',
    () {
      final entries = [
        _user(0, 'ask earlier'),
        _call(0, 'c0', '{}'),
        _result(0, 'c0', 'R' * 80),
        _assistant(0, 'earlier answer'),
        _user(1, 'ask recent'),
        _call(1, 'c1', '{}'),
        _result(1, 'c1', 'S' * 80),
        _assistant(1, 'recent answer'),
        _user(2, 'now'),
      ];
      final compacted = compactor.compact(
        entries,
        policy: const HistoryPolicy(
          staleResultAfterTurns: 1,
          keepRecentTurns: 1,
        ),
      );

      final results = _tools(compacted.entries);
      expect(results[0].message.content, placeholder);
      expect(results[0].cleared, isTrue);
      expect(results[1].message.content, 'S' * 80);
      expect(results[1].cleared, isFalse);
      expect(
        [
          for (final entry in compacted.entries)
            if (entry.message.toolCalls != null)
              entry.message.toolCalls!.single.id,
        ],
        ['c0', 'c1'],
      );
      expect(compacted.droppedStaleChars, 80 - placeholder.length);
      expect(compacted.droppedTextChars, 0);
      _expectPaired(compacted.entries);
      _expectNoForeignText(entries, compacted.entries);
    },
  );

  test('stale clearing always precedes text removal', () {
    final big = 'r' * 100;
    final keptResult = 's' * 100;
    final entries = [
      _user(0, 'A' * 400),
      _call(0, 'c0', '{}'),
      _result(0, 'c0', big),
      _assistant(0, 'a' * 400),
      _user(1, 'B' * 40),
      _call(1, 'c1', '{}'),
      _result(1, 'c1', keptResult),
      _assistant(1, 'b' * 40),
      _user(2, 'KEEP'),
      _assistant(2, 'YES'),
      _user(3, 'NOW'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTokens: 80,
        keepRecentTurns: 1,
        olderTurns: OlderTurns.drop,
      ),
    );

    expect(_contents(compacted.entries), isNot(contains('A' * 400)));
    expect(_contents(compacted.entries), contains('B' * 40));
    expect(_contents(compacted.entries), contains('KEEP'));
    expect(_contents(compacted.entries), contains('NOW'));
    expect(_contents(compacted.entries), isNot(contains(keptResult)));
    expect(
      compacted.entries
          .where(
            (entry) =>
                entry.turn == 1 && entry.message.role == MessageRole.tool,
          )
          .single
          .message
          .content,
      placeholder,
    );
    expect(compacted.droppedStaleChars, 200 - placeholder.length);
    expect(compacted.droppedTextChars, 400 + 2 + 400);
    expect(_chars(compacted.entries) / 4, lessThanOrEqualTo(80 * 0.8));
    _expectPaired(compacted.entries);
  });

  test('maxTurns drops only unprotected turns', () {
    final entries = [
      _user(0, 'turn-0'),
      _assistant(0, 'answer-0'),
      _user(1, 'turn-1'),
      _assistant(1, 'answer-1'),
      _user(2, 'turn-2'),
      _assistant(2, 'answer-2'),
      _user(3, 'turn-3'),
      _assistant(3, 'answer-3'),
      _user(4, 'current'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(maxTurns: 2, keepRecentTurns: 1),
    );

    expect(_turns(compacted.entries), [2, 3, 4]);
    expect(_contents(compacted.entries), contains('turn-2'));
    expect(_contents(compacted.entries), contains('turn-3'));
    expect(_contents(compacted.entries), contains('current'));
    expect(
      compacted.droppedTextChars,
      'turn-0'.length + 'answer-0'.length + 'turn-1'.length + 'answer-1'.length,
    );
    expect(compacted.droppedStaleChars, 0);
    expect(compacted.diagnostics, isEmpty);
  });

  test('maxTurns shortens only the unprotected turns past the window', () {
    final entries = [
      _user(0, 'U' * 50),
      _call(0, 'c0', '{"q":"old"}'),
      _result(0, 'c0', 'R' * 90),
      _assistant(0, 'A' * 50),
      _user(1, 'keep-full'),
      _assistant(1, 'still-full'),
      _user(2, 'current'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTurns: 1,
        keepRecentTurns: 1,
        olderTurns: OlderTurns.shorten,
        shortenToChars: 20,
      ),
    );

    final turn0 = compacted.entries.where((entry) => entry.turn == 0).toList();
    expect(turn0.map((entry) => entry.message.role), [
      MessageRole.user,
      MessageRole.assistant,
    ]);
    expect(turn0[0].message.content, 'U' * 20);
    expect(turn0[1].message.content, 'A' * 20);
    expect(turn0[1].message.toolCalls, isNull);
    expect(
      _contents(compacted.entries.where((entry) => entry.turn == 1)),
      contains('keep-full'),
    );
    expect(_contents(compacted.entries), contains('still-full'));
    expect(compacted.droppedStaleChars, 90);
    expect(
      compacted.droppedTextChars,
      (50 - 20) + '{"q":"old"}'.length + (50 - 20),
    );
    _expectPaired(compacted.entries);
    _expectNoForeignText(entries, compacted.entries);
  });

  test(
    'maxTokens clears oldest results until the 0.8 target and then stops',
    () {
      final entries = [
        _user(0, 'USER'),
        _call(0, 'c0', ''),
        _result(0, 'c0', 'R' * 300),
        _assistant(0, 'DONE'),
        _user(1, 'USER'),
        _call(1, 'c1', ''),
        _result(1, 'c1', 'S' * 300),
        _assistant(1, 'DONE'),
        _user(2, 'CURRENT!'),
      ];
      // 624 chars → 156 tokens. One clear lands at 90, which is under the
      // limit of 100 but over 80. The second clear is required to reach 0.8.
      expect(_chars(entries), 624);

      final compacted = compactor.compact(
        entries,
        policy: const HistoryPolicy(maxTokens: 100, keepRecentTurns: 0),
      );

      expect(_tools(compacted.entries).map((entry) => entry.message.content), [
        placeholder,
        placeholder,
      ]);
      expect(compacted.droppedStaleChars, 2 * (300 - placeholder.length));
      expect(compacted.droppedTextChars, 0);
      expect(_chars(compacted.entries) / 4, lessThanOrEqualTo(80));
      expect(_contents(compacted.entries), contains('USER'));
      _expectPaired(compacted.entries);
    },
  );

  test(
    'maxTokens drops oldest unprotected turns after results are cleared',
    () {
      final entries = [
        _user(0, 'A' * 200),
        _result(0, 'c0', 'r' * 40),
        _assistant(0, 'a' * 20),
        _user(1, 'B' * 200),
        _result(1, 'c1', 's' * 40),
        _assistant(1, 'b' * 20),
        _user(2, 'KEEP'),
        _assistant(2, 'YES'),
        _user(3, 'NOW'),
      ];
      final compacted = compactor.compact(
        entries,
        policy: const HistoryPolicy(
          maxTokens: 30,
          keepRecentTurns: 1,
          olderTurns: OlderTurns.drop,
        ),
      );

      expect(_turns(compacted.entries), [2, 3]);
      expect(compacted.droppedStaleChars, 80);
      expect(compacted.droppedTextChars, 200 + 20 + 200 + 20);
      expect(_chars(compacted.entries) / 4, lessThanOrEqualTo(30 * 0.8));
    },
  );

  test('maxTokens shortens a turn after clearing its result', () {
    final entries = [
      _user(0, 'U' * 300),
      _call(0, 'c0', '{}'),
      _result(0, 'c0', 'r' * 50),
      _assistant(0, 'A' * 300),
      _user(1, 'NOW'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTokens: 30,
        keepRecentTurns: 0,
        olderTurns: OlderTurns.shorten,
        shortenToChars: 20,
      ),
    );

    final turn0 = compacted.entries.where((entry) => entry.turn == 0).toList();
    expect(turn0.map((entry) => entry.message.role), [
      MessageRole.user,
      MessageRole.assistant,
    ]);
    expect(turn0[0].message.content, 'U' * 20);
    expect(turn0[1].message.content, 'A' * 20);
    expect(compacted.droppedStaleChars, 50);
    expect(compacted.droppedTextChars, (300 - 20) + 2 + (300 - 20));
    expect(_contents(compacted.entries), contains('NOW'));
    _expectPaired(compacted.entries);
    _expectNoForeignText(entries, compacted.entries);
  });

  test('the current turn and recent turns are never modified', () {
    final recentResult = 'RECENT-RESULT-${'z' * 40}';
    final currentResult = 'CURRENT-RESULT-${'q' * 40}';
    final entries = [
      _user(0, 'old'),
      _call(0, 'c0', '{}'),
      _result(0, 'c0', 'OLD-RESULT-${'r' * 40}'),
      _assistant(0, 'old-answer'),
      _user(1, 'recent'),
      _call(1, 'c1', '{}'),
      _result(1, 'c1', recentResult),
      _assistant(1, 'recent-answer'),
      _user(2, 'current'),
      _call(2, 'c2', '{}'),
      _result(2, 'c2', currentResult),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTurns: 1,
        maxTokens: 1,
        staleResultAfterTurns: 1,
        keepRecentTurns: 1,
        olderTurns: OlderTurns.drop,
      ),
    );

    expect(
      _contents(compacted.entries.where((entry) => entry.turn == 1)),
      contains(recentResult),
    );
    expect(
      _contents(compacted.entries.where((entry) => entry.turn == 2)),
      contains(currentResult),
    );
    expect(
      compacted.entries.where((entry) => entry.turn >= 1).map(_snapshot),
      entries.where((entry) => entry.turn >= 1).map(_snapshot),
    );
    _expectPaired(compacted.entries);
  });

  test('protected turns alone over the limit emit HistoryLimitUnmet', () {
    final entries = [
      _user(0, 'P' * 400),
      _assistant(0, 'Q' * 400),
      _user(1, 'C' * 40),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(maxTokens: 10, keepRecentTurns: 1),
    );

    expect(compacted.entries.map(_snapshot), entries.map(_snapshot));
    expect(compacted.droppedStaleChars, 0);
    expect(compacted.droppedTextChars, 0);
    expect(compacted.diagnostics, hasLength(1));
    expect(
      compacted.diagnostics.single,
      isA<HistoryLimitUnmet>()
          .having((diag) => diag.estimatedTokens, 'estimatedTokens', 840 ~/ 4)
          .having((diag) => diag.limit, 'limit', 10),
    );
  });

  test('fixed parts over the limit emit FixedPartsExceedLimit', () {
    final entries = [_user(0, 'hi'), _assistant(0, 'ok'), _user(1, 'next')];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(maxTokens: 10, keepRecentTurns: 1),
      fixedChars: 80,
    );

    expect(compacted.entries.map(_snapshot), entries.map(_snapshot));
    expect(
      compacted.diagnostics.whereType<FixedPartsExceedLimit>().single,
      isA<FixedPartsExceedLimit>()
          .having((diag) => diag.estimatedTokens, 'estimatedTokens', 20)
          .having((diag) => diag.limit, 'limit', 10),
    );
  });

  test('a second pass changes nothing', () {
    final entries = _conversation();
    const policy = HistoryPolicy(
      maxTurns: 2,
      maxTokens: 40,
      staleResultAfterTurns: 1,
      keepRecentTurns: 1,
      olderTurns: OlderTurns.shorten,
      shortenToChars: 20,
    );
    final once = compactor.compact(entries, policy: policy, fixedChars: 80);
    final twice = compactor.compact(
      once.entries,
      policy: policy,
      fixedChars: 80,
    );

    expect(twice.entries.map(_snapshot), once.entries.map(_snapshot));
    expect(twice.droppedStaleChars, 0);
    expect(twice.droppedTextChars, 0);
    _expectPaired(twice.entries);
    _expectNoForeignText(entries, twice.entries);
  });

  test('the input list and its entries are not mutated', () {
    final entries = _conversation();
    final before = entries.map(_snapshot).toList();
    compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTurns: 1,
        maxTokens: 20,
        staleResultAfterTurns: 1,
        keepRecentTurns: 0,
      ),
    );
    expect(entries.map(_snapshot), before);
  });

  test('an assistant tool call is never left without its results', () {
    final entries = [
      _user(0, 'need two'),
      _calls(0, [(id: 'a', args: '{"n":1}'), (id: 'b', args: '{"n":2}')]),
      _result(0, 'a', 'first-result'),
      _result(0, 'b', 'second-result'),
      _assistant(0, 'both done'),
      _user(1, 'again'),
      _call(1, 'c', '{}'),
      _result(1, 'c', 'third'),
      _assistant(1, 'done'),
      _user(2, 'now'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        staleResultAfterTurns: 1,
        maxTurns: 1,
        keepRecentTurns: 0,
        olderTurns: OlderTurns.shorten,
        shortenToChars: 20,
      ),
    );
    _expectPaired(compacted.entries);
    _expectNoForeignText(entries, compacted.entries);
  });

  test(
    'dropWhenStillOver removes whole unprotected turns when shortening stalls',
    () {
      final entries = [
        for (var i = 0; i < 10; i++) ...[
          _user(i, 'u$i-${'p' * 28}'),
          _assistant(i, 'a$i-${'q' * 28}'),
        ],
        _user(10, 'current'),
      ];
      const policy = HistoryPolicy(
        maxTokens: 60,
        olderTurns: OlderTurns.shorten,
        shortenToChars: 20,
        keepRecentTurns: 1,
      );

      final compacted = compactor.compact(
        entries,
        policy: policy,
        dropWhenStillOver: true,
      );

      // Shortening alone stalls above the 0.8 target, so the oldest
      // unprotected turns are removed whole until it is met.
      expect(_turns(compacted.entries), [6, 7, 8, 9, 10]);
      expect(
        _chars(compacted.entries) / 4,
        lessThanOrEqualTo(60 * HistoryCompactor.tokenHysteresis),
      );
      _expectPaired(compacted.entries);
      _expectNoForeignText(entries, compacted.entries);
      expect(compacted.diagnostics.whereType<HistoryLimitUnmet>(), isEmpty);
    },
  );

  test('the default keeps stalled turns instead of dropping them', () {
    final entries = [
      for (var i = 0; i < 10; i++) ...[
        _user(i, 'u$i-${'p' * 28}'),
        _assistant(i, 'a$i-${'q' * 28}'),
      ],
      _user(10, 'current'),
    ];
    const policy = HistoryPolicy(
      maxTokens: 60,
      olderTurns: OlderTurns.shorten,
      shortenToChars: 20,
      keepRecentTurns: 1,
    );

    final compacted = compactor.compact(entries, policy: policy);

    expect(_turns(compacted.entries), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    _expectPaired(compacted.entries);
    _expectNoForeignText(entries, compacted.entries);
  });

  test('shortening removes an assistant message left with no content', () {
    final entries = [
      _user(0, 'U' * 30),
      _call(0, 'c0', '{}'),
      _result(0, 'c0', 'r' * 30),
      _user(1, 'NOW'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTokens: 8,
        keepRecentTurns: 0,
        olderTurns: OlderTurns.shorten,
        shortenToChars: 20,
      ),
    );

    final turn0 = compacted.entries.where((entry) => entry.turn == 0).toList();
    expect(turn0, hasLength(1));
    expect(turn0.single.message.role, MessageRole.user);
    expect(turn0.single.message.content, 'U' * 20);
    _expectPaired(compacted.entries);
    _expectNoForeignText(entries, compacted.entries);
  });

  test('shortening removes an assistant message left with empty text', () {
    final emptyTextCall = HistoryEntry(
      turn: 0,
      message: Message(
        role: MessageRole.assistant,
        content: '',
        toolCalls: [
          const ToolCall(id: 'c0', name: 'lookup_record', argumentsJson: '{}'),
        ],
      ),
      fullChars: 2,
      shapedChars: 2,
    );
    final entries = [
      _user(0, 'U' * 30),
      emptyTextCall,
      _result(0, 'c0', 'r' * 30),
      _user(1, 'NOW'),
    ];
    final compacted = compactor.compact(
      entries,
      policy: const HistoryPolicy(
        maxTokens: 8,
        keepRecentTurns: 0,
        olderTurns: OlderTurns.shorten,
        shortenToChars: 20,
      ),
    );

    final turn0 = compacted.entries.where((entry) => entry.turn == 0).toList();
    expect(turn0, hasLength(1));
    expect(turn0.single.message.role, MessageRole.user);
    expect(turn0.single.message.content, 'U' * 20);
    _expectPaired(compacted.entries);
    _expectNoForeignText(entries, compacted.entries);
  });

  group('OlderTurns.summarize', () {
    List<HistoryEntry> stalledTurns() => [
      for (var i = 0; i < 10; i++) ...[
        _user(i, 'u$i-${'p' * 28}'),
        _assistant(i, 'a$i-${'q' * 28}'),
      ],
      _user(10, 'current'),
    ];

    test('shortens first, then drops whole turns when the caller allows', () {
      final entries = stalledTurns();
      const policy = HistoryPolicy(
        maxTokens: 60,
        olderTurns: OlderTurns.summarize,
        shortenToChars: 20,
        keepRecentTurns: 1,
      );

      final compacted = compactor.compact(
        entries,
        policy: policy,
        dropWhenStillOver: true,
      );

      // Shortening runs over every unprotected turn first. It stalls above
      // the 0.8 target, so the oldest turns are then removed whole.
      expect(_turns(compacted.entries), [6, 7, 8, 9, 10]);
      List<int> lengthOf(int turn) => [
        for (final entry in compacted.entries)
          if (entry.turn == turn) entry.message.content!.length,
      ];
      // Turns 6 to 8 stay in their shortened form; the most recent
      // completed turn is protected and stays in full.
      expect(lengthOf(6), [20, 20]);
      expect(lengthOf(8), [20, 20]);
      expect(lengthOf(9), [31, 31]);
      expect(compacted.entries.last.message.content, 'current');
      expect(
        _chars(compacted.entries) / 4,
        lessThanOrEqualTo(60 * HistoryCompactor.tokenHysteresis),
      );
      _expectPaired(compacted.entries);
      _expectNoForeignText(entries, compacted.entries);
    });

    test(
      'keeps the shortened turns when the caller does not allow dropping',
      () {
        final entries = stalledTurns();
        const policy = HistoryPolicy(
          maxTokens: 60,
          olderTurns: OlderTurns.summarize,
          shortenToChars: 20,
          keepRecentTurns: 1,
        );

        final compacted = compactor.compact(entries, policy: policy);

        expect(_turns(compacted.entries), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
        // Nine shortened turns, the protected last completed turn in full.
        expect(_chars(compacted.entries), 9 * 40 + 62 + 'current'.length);
        _expectPaired(compacted.entries);
        _expectNoForeignText(entries, compacted.entries);
      },
    );

    test('a policy with no other limit still bounds at 6000', () {
      final entries = [
        for (var i = 0; i < 200; i++) ...[
          _user(i, 'u' * 100),
          _assistant(i, 'a' * 100),
        ],
      ];
      const summarize = HistoryPolicy(olderTurns: OlderTurns.summarize);

      final compacted = compactor.compact(
        entries,
        policy: summarize,
        dropWhenStillOver: true,
      );

      // 40000 characters is 10000 estimated tokens. Shortening changes
      // nothing here (100 is under the cap), so whole turns go until the
      // rest is at the 0.8 target of 6000: 96 turns, 19200 characters.
      expect(_turns(compacted.entries), [for (var i = 104; i < 200; i++) i]);
      expect(_chars(compacted.entries), 19200);
      expect(compacted.droppedStaleChars, 0);
      expect(compacted.droppedTextChars, 104 * 200);
      expect(compacted.diagnostics, isEmpty);

      // The same policy without the summarize choice has no limits at all.
      final unlimited = compactor.compact(
        entries,
        policy: const HistoryPolicy(),
        dropWhenStillOver: true,
      );
      expect(unlimited.entries, same(entries));
    });

    test('with no other limit, a result over 6000 tokens is cleared', () {
      final entries = [
        _user(0, 'old'),
        _call(0, 'c0', '{}'),
        _result(0, 'c0', 'R' * 24000),
        _assistant(0, 'old-answer'),
        _user(1, 'recent'),
        _assistant(1, 'recent-answer'),
        _user(2, 'current'),
      ];
      final compacted = compactor.compact(
        entries,
        policy: const HistoryPolicy(olderTurns: OlderTurns.summarize),
      );

      expect(_tools(compacted.entries).single.message.content, placeholder);
      expect(_turns(compacted.entries), [0, 1, 2]);
      expect(compacted.droppedStaleChars, 24000 - placeholder.length);
      expect(compacted.droppedTextChars, 0);
    });

    test('turns over maxTurns are removed whole, not shortened', () {
      final entries = [
        _user(0, 'U' * 50),
        _call(0, 'c0', '{"q":"old"}'),
        _result(0, 'c0', 'R' * 90),
        _assistant(0, 'A' * 50),
        _user(1, 'keep-full'),
        _assistant(1, 'still-full'),
        _user(2, 'current'),
      ];
      final compacted = compactor.compact(
        entries,
        policy: const HistoryPolicy(
          maxTurns: 1,
          keepRecentTurns: 1,
          olderTurns: OlderTurns.summarize,
          shortenToChars: 20,
        ),
      );

      expect(_turns(compacted.entries), [1, 2]);
      expect(compacted.droppedStaleChars, 90);
      expect(compacted.droppedTextChars, 50 + '{"q":"old"}'.length + 50);
      expect(compacted.diagnostics, isEmpty);
    });

    test('carriedChars counts in the over-limit and target checks', () {
      final entries = [
        for (var i = 0; i < 5; i++) ...[
          _user(i, 'u$i-${'p' * 28}'),
          _assistant(i, 'a$i-${'q' * 28}'),
        ],
        _user(5, 'now'),
      ];
      // 313 characters alone is 78 estimated tokens: under the limit of
      // 100 and under the 0.8 target, so nothing changes.
      const policy = HistoryPolicy(
        maxTokens: 100,
        olderTurns: OlderTurns.summarize,
        shortenToChars: 20,
        keepRecentTurns: 1,
      );
      final alone = compactor.compact(entries, policy: policy);
      expect(alone.entries.map(_snapshot), entries.map(_snapshot));
      expect(alone.droppedTextChars, 0);

      // With 100 carried characters the whole is over the limit, and the
      // target is 320 characters including them: every unprotected turn is
      // shortened. That reaches 225, still over the target, because the
      // most recent completed turn is protected and stays in full.
      final carried = compactor.compact(
        entries,
        policy: policy,
        carriedChars: 100,
      );
      expect(_turns(carried.entries), [0, 1, 2, 3, 4, 5]);
      expect(
        _contents(carried.entries.where((entry) => entry.turn <= 3)),
        everyElement(hasLength(20)),
      );
      expect(_chars(carried.entries), 225);
      expect(_contents(carried.entries), contains('now'));
      // Only history is reduced: the removed text is history text, and the
      // carried characters never appear in the output or the savings.
      expect(carried.droppedTextChars, 4 * 22);
      expect(carried.droppedStaleChars, 0);
      _expectNoForeignText(entries, carried.entries);
    });

    test('carriedChars is part of the HistoryLimitUnmet estimate', () {
      final entries = [
        _user(0, 'P' * 400),
        _assistant(0, 'Q' * 400),
        _user(1, 'C' * 40),
      ];
      const policy = HistoryPolicy(maxTokens: 10, keepRecentTurns: 1);

      final alone = compactor.compact(entries, policy: policy);
      final carried = compactor.compact(
        entries,
        policy: policy,
        carriedChars: 80,
        dropWhenStillOver: true,
      );

      expect(
        alone.diagnostics.whereType<HistoryLimitUnmet>().single.estimatedTokens,
        840 ~/ 4,
      );
      expect(carried.entries.map(_snapshot), entries.map(_snapshot));
      expect(carried.droppedStaleChars, 0);
      expect(carried.droppedTextChars, 0);
      expect(
        carried.diagnostics.whereType<HistoryLimitUnmet>().single,
        isA<HistoryLimitUnmet>()
            .having((diag) => diag.estimatedTokens, 'estimatedTokens', 920 ~/ 4)
            .having((diag) => diag.limit, 'limit', 10),
      );
    });

    test('the token limit treats summarize as shorten', () {
      final entries = [
        _user(0, 'U' * 300),
        _call(0, 'c0', '{}'),
        _result(0, 'c0', 'r' * 50),
        _assistant(0, 'A' * 300),
        _user(1, 'U' * 200),
        _assistant(1, 'B' * 200),
        _user(2, 'NOW'),
      ];
      HistoryCompaction run(OlderTurns olderTurns) => compactor.compact(
        entries,
        policy: HistoryPolicy(
          maxTokens: 60,
          keepRecentTurns: 0,
          olderTurns: olderTurns,
          shortenToChars: 20,
        ),
        carriedChars: 20,
      );

      final shortened = run(OlderTurns.shorten);
      final summarized = run(OlderTurns.summarize);
      final dropped = run(OlderTurns.drop);

      expect(shortened.diagnostics, isEmpty);
      expect(shortened.droppedTextChars, greaterThan(0));
      expect(
        summarized.entries.map(_snapshot),
        shortened.entries.map(_snapshot),
      );
      expect(summarized.droppedStaleChars, shortened.droppedStaleChars);
      expect(summarized.droppedTextChars, shortened.droppedTextChars);
      expect(
        summarized.diagnostics.map((diag) => diag.toString()),
        shortened.diagnostics.map((diag) => diag.toString()),
      );
      // Drop is a different result and stays what it was: whole turns go,
      // including one that shortening would have kept in short.
      expect(_turns(dropped.entries), [2]);
      expect(dropped.entries.single.message.content, 'NOW');
    });
  });
}

List<HistoryEntry> _conversation() {
  return [
    _user(0, 'find a record'),
    _call(0, 'c0', '{"id":"1"}'),
    _result(0, 'c0', 'record-body-${'x' * 120}'),
    _assistant(0, 'Found the first record.'),
    _user(1, 'find another'),
    _call(1, 'c1', '{"id":"2"}'),
    _result(1, 'c1', 'record-body-${'y' * 120}'),
    _assistant(1, 'Found the second record.'),
    _user(2, 'and a third'),
    _assistant(2, 'No further lookup.'),
    _user(3, 'what next'),
  ];
}

HistoryEntry _user(int turn, String text) {
  return HistoryEntry(
    turn: turn,
    message: Message(role: MessageRole.user, content: text),
    fullChars: text.length,
    shapedChars: text.length,
  );
}

HistoryEntry _assistant(int turn, String text) {
  return HistoryEntry(
    turn: turn,
    message: Message(role: MessageRole.assistant, content: text),
    fullChars: text.length,
    shapedChars: text.length,
  );
}

HistoryEntry _call(int turn, String id, String args) {
  return _calls(turn, [(id: id, args: args)]);
}

HistoryEntry _calls(int turn, List<({String id, String args})> calls) {
  final argsChars = calls.fold<int>(0, (sum, call) => sum + call.args.length);
  return HistoryEntry(
    turn: turn,
    message: Message(
      role: MessageRole.assistant,
      toolCalls: [
        for (final call in calls)
          ToolCall(
            id: call.id,
            name: 'lookup_record',
            argumentsJson: call.args,
          ),
      ],
    ),
    fullChars: argsChars,
    shapedChars: argsChars,
  );
}

HistoryEntry _result(int turn, String id, String content) {
  return HistoryEntry(
    turn: turn,
    message: Message(role: MessageRole.tool, toolCallId: id, content: content),
    fullChars: content.length,
    shapedChars: content.length,
  );
}

Iterable<String?> _contents(Iterable<HistoryEntry> entries) {
  return entries.map((entry) => entry.message.content);
}

List<int> _turns(List<HistoryEntry> entries) {
  final turns = <int>[];
  for (final entry in entries) {
    if (turns.isEmpty || turns.last != entry.turn) turns.add(entry.turn);
  }
  return turns;
}

List<HistoryEntry> _tools(List<HistoryEntry> entries) {
  return [
    for (final entry in entries)
      if (entry.message.role == MessageRole.tool) entry,
  ];
}

int _chars(List<HistoryEntry> entries) {
  var chars = 0;
  for (final entry in entries) {
    chars += entry.message.content?.length ?? 0;
    final calls = entry.message.toolCalls;
    if (calls != null) {
      for (final call in calls) {
        chars += call.argumentsJson.length;
      }
    }
  }
  return chars;
}

String _snapshot(HistoryEntry entry) {
  final calls = entry.message.toolCalls
      ?.map((call) => '${call.id}:${call.name}:${call.argumentsJson}')
      .join(',');
  return '${entry.turn}|${entry.message.role.name}|${entry.message.content}|'
      '${entry.message.toolCallId}|$calls|${entry.fullChars}|${entry.shapedChars}|'
      '${entry.cleared}';
}

void _expectPaired(List<HistoryEntry> entries) {
  final pending = <String>[];
  for (final entry in entries) {
    final calls = entry.message.toolCalls;
    if (calls != null) {
      for (final call in calls) {
        pending.add(call.id);
      }
    }
    final toolCallId = entry.message.toolCallId;
    if (entry.message.role == MessageRole.tool) {
      expect(toolCallId, isNotNull);
      expect(pending, contains(toolCallId));
      pending.remove(toolCallId);
    }
  }
  expect(pending, isEmpty);
}

void _expectNoForeignText(List<HistoryEntry> input, List<HistoryEntry> output) {
  final known = <String>[HistoryCompactor.placeholder];
  for (final entry in input) {
    final content = entry.message.content;
    if (content != null) known.add(content);
    final calls = entry.message.toolCalls;
    if (calls != null) {
      for (final call in calls) {
        known.add(call.argumentsJson);
        known.add(call.name);
        known.add(call.id);
      }
    }
    final toolCallId = entry.message.toolCallId;
    if (toolCallId != null) known.add(toolCallId);
  }
  for (final entry in output) {
    final content = entry.message.content;
    if (content != null && content.isNotEmpty) {
      expect(
        known.any((text) => text.contains(content)),
        isTrue,
        reason: 'unexpected text: $content',
      );
    }
  }
}

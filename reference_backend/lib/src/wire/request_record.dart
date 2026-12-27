import 'content_record.dart';

/// Why a request failed, as the request log line names it.
///
/// The wire name is the only part that reaches the log. A reason never holds
/// text from the provider, the app or the token.
enum FailureReason {
  /// The provider refused its key.
  providerKey('provider_key'),

  /// The provider has no credit left for this key.
  providerQuota('provider_quota'),

  /// The provider is busy or asks the relay to slow down.
  providerBusy('provider_busy'),

  /// The provider refused the request itself.
  providerRejected('provider_rejected'),

  /// The provider is down, or could not be reached.
  providerDown('provider_down'),

  /// The provider did not answer, or stopped answering, in time.
  providerTimeout('provider_timeout'),

  /// An accepted reply broke, carried an error, or could not be read.
  replyBroken('reply_broken'),

  /// The token could not be checked.
  authUnavailable('auth_unavailable'),

  /// A failure of the relay itself.
  relayError('relay_error');

  const FailureReason(this.wireName);

  /// The name the request log line carries.
  final String wireName;
}

/// Entry name that carries the summary of earlier conversation.
///
/// The kit reserves this name: it is the call whose result holds the summary
/// of the folded part of a chat. A tool result with this id makes the request
/// a summary request, as the request log line names it. The relay keeps its
/// own copy; it depends on no package.
const earlierConversation = 'earlier_conversation';

/// How a request ended, for its log line.
///
/// A request ends one of four ways. [completed]: the relay's work on it
/// finished. [stopped]: the client closed the connection before that.
/// [refused]: a rule of the relay answered it, with the error code the app
/// got. [failed]: something the relay depends on broke, with one of the nine
/// [FailureReason]s. Only [outcome] and [reason] are written.
sealed class RequestEnd {
  const RequestEnd._();

  /// The relay finished its work on the request.
  const factory RequestEnd.completed() = _Completed;

  /// The client closed the connection first.
  const factory RequestEnd.stopped() = _Stopped;

  /// A rule of the relay answered the request. [code] is the `error.code` of
  /// that answer when it has one.
  const factory RequestEnd.refused(String? code) = _Refused;

  /// Something the relay depends on broke.
  const factory RequestEnd.failed(FailureReason reason) = _Failed;

  /// `completed`, `stopped`, `refused` or `failed`.
  String get outcome;

  /// The error code of a refusal or the reason of a failure. Null for
  /// [completed], [stopped] and a refusal whose answer has no code.
  String? get reason;
}

final class _Completed extends RequestEnd {
  const _Completed() : super._();

  @override
  String get outcome => 'completed';

  @override
  String? get reason => null;
}

final class _Stopped extends RequestEnd {
  const _Stopped() : super._();

  @override
  String get outcome => 'stopped';

  @override
  String? get reason => null;
}

final class _Refused extends RequestEnd {
  const _Refused(this.code) : super._();

  final String? code;

  @override
  String get outcome => 'refused';

  @override
  String? get reason => code;
}

final class _Failed extends RequestEnd {
  const _Failed(this.failure) : super._();

  final FailureReason failure;

  @override
  String get outcome => 'failed';

  @override
  String get reason => failure.wireName;
}

/// What a chat request asks for, as the request log line names it.
///
/// Read from the body [parseChatRequest] accepted, and only from its last
/// message: `message` for a user message, `continuation` for the result of
/// an action, `summary` for the result of the reserved call
/// [earlierConversation], which carries the summary of earlier conversation.
/// Null when the body says none of these: the last message has another role,
/// or is not an object. Never guessed, and it changes no limit, no turn
/// grace and no count.
String? requestKindOf(Map<String, Object?> body) {
  final messages = body['messages'];
  if (messages is! List || messages.isEmpty) return null;
  final last = messages.last;
  if (last is! Map) return null;
  final role = last['role'];
  if (role == 'user') return 'message';
  if (role == 'tool') {
    return last['tool_call_id'] == earlierConversation
        ? 'summary'
        : 'continuation';
  }
  return null;
}

/// The names of the actions a chat request offers: each `tools[i].function
/// .name` that is a string.
///
/// Only these reach the request log line as the name of an action the
/// assistant asked for, so no text of the model or the provider does.
Set<String> offeredNamesOf(Map<String, Object?> body) {
  final tools = body['tools'];
  if (tools is! List) return const {};
  final names = <String>{};
  for (final tool in tools) {
    if (tool is! Map) continue;
    final function = tool['function'];
    final name = function is Map ? function['name'] : null;
    if (name is String) names.add(name);
  }
  return names;
}

/// What the provider's reply said about itself, for the request log line.
///
/// The upstream client hands [ReplyFacts] the objects it already decoded:
/// each stream event after the provider-error check, and a non-streamed
/// body once it passed the usage checks. Nothing is decoded a second time
/// and nothing waits. Every value comes from the provider, so each is
/// checked before it is kept: a wrong type is ignored, and every method
/// catches everything, because a throw inside the stream listener would
/// break the reply.
///
/// Facts survive a stop or a failure: they say what was known by then.
final class ReplyFacts {
  /// [offeredNames] are the action names the request offered; a call is
  /// named in the log only when its name is one of them. [sinceArrival] is
  /// the stopwatch started when the request reached the relay; [firstMs] is
  /// read from it. Without one no time is kept. With [keepText] the reply
  /// text is kept too, up to [maxContentUnits] units; otherwise none is
  /// held.
  ReplyFacts({
    Iterable<String> offeredNames = const [],
    Stopwatch? sinceArrival,
    bool keepText = false,
  }) : _offered = Set.of(offeredNames),
       _sinceArrival = sinceArrival,
       _keepText = keepText;

  /// Most actions one reply lists on the log line.
  static const maxActions = 50;

  /// Longest call id that is kept. A longer one is dropped, never cut.
  static const maxIdLength = 200;

  final Set<String> _offered;
  final Stopwatch? _sinceArrival;
  final bool _keepText;

  /// Calls kept so far, in the order their first piece arrived. A call is
  /// created only from a piece with a usable id, so every call has one.
  /// Keyed by the stream index of the call, or by its id when there is none.
  final Map<Object, _Call> _calls = {};

  /// Reply text kept so far, up to [maxContentUnits] units, when allowed.
  final StringBuffer _replyText = StringBuffer();

  /// Whether more reply text arrived than fits. No text is added then.
  bool _replyCut = false;

  /// `ending` as the log line names it, once a known finish reason was seen.
  String? _ending;

  /// Milliseconds from arrival to the first output, once one was seen.
  int? _firstMs;

  /// The cached part of the prompt tokens, once the provider reported a
  /// usable one beside counts the relay took.
  int? _cachedTokens;

  /// UTF-8 size of the text the model wrote so far. The text itself is kept
  /// only with [keepText], up to [maxContentUnits] units.
  int _writtenBytes = 0;

  /// How the reply ended: `complete`, `cut`, `actions` or `filtered`. Null
  /// when the provider gave no finish reason, or one that is not known: it
  /// is never guessed from what the reply contains.
  String? get ending => _ending;

  /// Milliseconds from the request's arrival to its first output: the first
  /// text or the first tool-call object. Null when neither came, and for a
  /// reply that had neither when it was read.
  int? get firstMs => _firstMs;

  /// The part of [promptTokens] the provider read from its cache, when its
  /// usage object says so with an int from 0 to the prompt tokens. Null
  /// when it says nothing usable.
  ///
  /// Only meaningful beside the provider's own counts: the caller leaves it
  /// off the log line when the tokens were estimated.
  int? get cachedTokens => _cachedTokens;

  /// The actions the assistant asked for by now, each `{id, name}`, at most
  /// [maxActions]. `name` only when the request offered it.
  List<Map<String, Object?>> get actions => [
    for (final call in _calls.values) {'id': call.id, 'name': ?call.name},
  ];

  /// The UTF-8 bytes of the model's text and of the names and arguments of
  /// the actions it asked for, seen so far. Counted from the already
  /// decoded strings; the text itself is kept only with [keepText].
  int get writtenBytes => _writtenBytes;

  /// The reply text received so far, cut at [maxContentUnits] units and with
  /// a half character at the end dropped. Null when no text was kept.
  String? get replyText {
    if (!_keepText) return null;
    final text = withoutHalfCharacter(_replyText.toString());
    return text.isEmpty ? null : text;
  }

  /// Whether more reply text arrived than fits in [maxContentUnits] units.
  bool get replyCut => _replyCut;

  /// Observes one decoded stream event. Only its first choice is read.
  void observeStream(Map<Object?, Object?> object) {
    try {
      final choice = _firstChoice(object);
      if (choice == null) return;
      final delta = choice['delta'];
      if (delta is Map) _observeReply(delta);
      _endingFrom(choice['finish_reason']);
    } catch (_) {
      // Nothing of an unreadable event reaches the record.
    }
  }

  /// Observes a decoded non-streamed body. Only its first choice is read.
  /// Its output, when it has any, is the first: the whole body was read.
  void observeBody(Map<Object?, Object?> body) {
    try {
      final choice = _firstChoice(body);
      if (choice == null) return;
      final message = choice['message'];
      if (message is Map) _observeReply(message);
      _endingFrom(choice['finish_reason']);
    } catch (_) {
      // Nothing of an unreadable body reaches the record.
    }
  }

  /// Observes a usage object whose counts the relay took: [promptTokens] is
  /// its prompt count.
  ///
  /// Only `prompt_tokens_details.cached_tokens` is read. It is kept when it
  /// is an int from 0 to [promptTokens]; anything else leaves what was
  /// known, if anything.
  void observeUsage(Map<Object?, Object?> usage, {required int promptTokens}) {
    try {
      final details = usage['prompt_tokens_details'];
      if (details is! Map) return;
      final cached = details['cached_tokens'];
      if (cached is int && cached >= 0 && cached <= promptTokens) {
        _cachedTokens = cached;
      }
    } catch (_) {
      // Nothing of an unreadable usage object reaches the record.
    }
  }

  /// The first choice of [object], when it is an object.
  Map<Object?, Object?>? _firstChoice(Map<Object?, Object?> object) {
    final choices = object['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final choice = choices.first;
    return choice is Map ? choice : null;
  }

  /// Reads the reply part of a choice: a stream delta or a message. The
  /// first text or tool-call object seen is the first output.
  void _observeReply(Map<Object?, Object?> reply) {
    final content = reply['content'];
    if (content is String) {
      if (_keepText) _observeText(content);
      _observeWritten(content);
      if (content.isNotEmpty) _noteFirst();
    }
    for (final field in const ['refusal', 'reasoning', 'reasoning_content']) {
      final value = reply[field];
      if (value is String) _observeWritten(value);
    }
    final calls = reply['tool_calls'];
    if (calls is List) {
      for (final piece in calls) {
        if (piece is! Map) continue;
        _noteFirst();
        final function = piece['function'];
        if (function is Map) {
          final name = function['name'];
          final arguments = function['arguments'];
          if (name is String) _observeWritten(name);
          if (arguments is String) _observeWritten(arguments);
        }
        _piece(
          piece['index'],
          piece['id'],
          function is Map ? function['name'] : null,
        );
      }
    }
    // The old shape of a call, with no id: output, but nothing to list.
    if (reply['function_call'] is Map) _noteFirst();
  }

  /// Keeps reply [text] up to [maxContentUnits] UTF-16 units. When more
  /// arrives than fits, the part that fits is kept, [_replyCut] is set, and
  /// nothing further is added.
  void _observeText(String text) {
    if (_replyCut || text.isEmpty) return;
    final room = maxContentUnits - _replyText.length;
    if (text.length <= room) {
      _replyText.write(text);
      return;
    }
    if (room > 0) _replyText.write(text.substring(0, room));
    _replyCut = true;
  }

  /// Adds the UTF-8 size of [text] to [_writtenBytes] from its UTF-16 code
  /// units, allocating nothing. Each half of a surrogate pair counts 2, so
  /// a pair split over two pieces still counts 4 bytes.
  void _observeWritten(String text) {
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit < 0x80) {
        _writtenBytes += 1;
      } else if (unit < 0x800) {
        _writtenBytes += 2;
      } else if (unit >= 0xD800 && unit <= 0xDFFF) {
        _writtenBytes += 2;
      } else {
        _writtenBytes += 3;
      }
    }
  }

  /// Notes the first output, once.
  void _noteFirst() {
    _firstMs ??= _sinceArrival?.elapsedMilliseconds;
  }

  /// Keeps one piece of a call.
  ///
  /// The id must be 1 to [maxIdLength] printable ASCII characters, else the
  /// call is dropped whole. One call per [index]; by id when the piece has
  /// no index. The name is kept only while it is one the request offered,
  /// and never replaces a kept one.
  void _piece(Object? index, Object? id, Object? name) {
    if (id is! String ||
        id.isEmpty ||
        id.length > maxIdLength ||
        !_printableAscii.hasMatch(id)) {
      return;
    }
    final key = index is int ? index : id;
    final call = _calls[key];
    if (call != null) {
      call.name ??= _offeredName(name);
      return;
    }
    if (_calls.length >= maxActions) return;
    _calls[key] = _Call(id, _offeredName(name));
  }

  String? _offeredName(Object? name) =>
      name is String && _offered.contains(name) ? name : null;

  /// Sets the ending from a finish reason. A reason that is not one of the
  /// four known words leaves what was known, if anything.
  void _endingFrom(Object? finishReason) {
    final ending = switch (finishReason) {
      'stop' => 'complete',
      'length' => 'cut',
      'tool_calls' || 'function_call' => 'actions',
      'content_filter' => 'filtered',
      _ => null,
    };
    if (ending != null) _ending = ending;
  }
}

/// A call kept from 1 to 200 characters of printable ASCII: a space and
/// every visible character.
final RegExp _printableAscii = RegExp(r'^[\x20-\x7e]+$');

/// One call the assistant asked for. [id] is checked; [name] is null until
/// an offered name arrives for the call.
final class _Call {
  _Call(this.id, this.name);

  final String id;
  String? name;
}

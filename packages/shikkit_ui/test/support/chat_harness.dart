import 'dart:async';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// One scripted streaming turn: text chunks, then a final [ModelResponse].
///
/// [gates] pauses delivery. Index `i` is awaited before chunk `i`. An extra
/// entry at index `chunks.length` is awaited before the final completion
/// event. A null entry does not pause. The test resumes a gate by completing
/// its completer.
class ScriptedStreamResponse {
  /// Creates a turn that emits [chunks] and then [response].
  ///
  /// When [failure] is set, the stream instead throws a [ProviderException]
  /// carrying it after the chunks — a classified mid-stream failure.
  const ScriptedStreamResponse({
    this.chunks = const <String>[],
    required this.response,
    this.gates = const <Completer<void>?>[],
    this.failure,
  });

  /// Text fragments, emitted in order as one text delta each.
  final List<String> chunks;

  /// Payload of the final completion event.
  ///
  /// May include tool calls, a finish reason, and [ModelUsage].
  final ModelResponse response;

  /// Optional pause points, aligned with [chunks] plus a trailing slot.
  final List<Completer<void>?> gates;

  /// When set, the turn fails with this classified failure after [chunks]
  /// instead of completing.
  final ProviderFailure? failure;

  /// Gate awaited before the event at [index], or null when none was scripted.
  ///
  /// [index] equal to `chunks.length` is the pause before the final response.
  Completer<void>? gateAt(int index) {
    if (index < 0 || index >= gates.length) return null;
    return gates[index];
  }
}

/// Streaming provider whose turns are fully scripted by the test.
///
/// Each [completeStream] records the request, then takes the next
/// [ScriptedStreamResponse]. It yields one text delta per chunk and then one
/// completion carrying [ScriptedStreamResponse.response]. A gate holds the
/// stream until the test completes it. When [abort] completes, the stream
/// stops and closes without further events.
///
/// [complete] serves the same queue and returns the scripted [ModelResponse]
/// without emitting chunks. It ignores gates.
class ScriptedStreamingProvider
    implements AgentProvider, StreamingAgentProvider {
  /// Creates a provider that serves [responses] in order.
  ScriptedStreamingProvider(Iterable<ScriptedStreamResponse> responses)
    : _responses = List<ScriptedStreamResponse>.of(responses);

  final List<ScriptedStreamResponse> _responses;
  final Completer<void> _aborted = Completer<void>();

  /// Requests in call order, from both [complete] and [completeStream].
  final List<ModelRequest> requests = [];

  /// True once an [abort] future passed to [completeStream] completes.
  bool get aborted => _aborted.isCompleted;

  /// Completes when the loop aborts an in-flight [completeStream] call.
  Future<void> get whenAborted => _aborted.future;

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return Future<ModelResponse>.value(_take().response);
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) async* {
    requests.add(request);
    if (abort != null) {
      unawaited(
        abort.then(
          (_) {
            _markAborted();
          },
          onError: (Object _, StackTrace _) {
            _markAborted();
          },
        ),
      );
    }
    final scripted = _take();
    for (var i = 0; i < scripted.chunks.length; i++) {
      if (await _paused(scripted.gateAt(i), abort)) return;
      yield ModelTextDelta(scripted.chunks[i]);
    }
    if (await _paused(scripted.gateAt(scripted.chunks.length), abort)) return;
    final failure = scripted.failure;
    if (failure != null) {
      throw ProviderException(
        'Provider stream reported an error frame.',
        failure: failure,
      );
    }
    yield ModelCompleted(scripted.response);
  }

  ScriptedStreamResponse _take() {
    if (_responses.isEmpty) {
      throw StateError('ScriptedStreamingProvider response queue is empty.');
    }
    return _responses.removeAt(0);
  }

  void _markAborted() {
    if (!_aborted.isCompleted) _aborted.complete();
  }

  /// Waits for [gate] when one is set. Returns true when [abort] wins.
  ///
  /// With no gate, returns true only when [abort] has already completed, so
  /// a pending abort does not block the next event.
  Future<bool> _paused(Completer<void>? gate, Future<void>? abort) async {
    if (gate == null) return _abortAlreadyDone(abort);
    if (abort == null) {
      await gate.future;
      return false;
    }
    final abortedNow = await Future.any<bool>([
      gate.future.then((_) => false),
      abort.then((_) => true, onError: (Object _, StackTrace _) => true),
    ]);
    if (abortedNow) _markAborted();
    return abortedNow;
  }

  Future<bool> _abortAlreadyDone(Future<void>? abort) async {
    if (abort == null) return false;
    var done = false;
    unawaited(
      abort.then(
        (_) {
          done = true;
        },
        onError: (Object _, StackTrace _) {
          done = true;
        },
      ),
    );
    await Future<void>.value();
    if (done) _markAborted();
    return done;
  }
}

/// Non-streaming provider that runs scripted steps in order.
///
/// Each step is a zero-argument function returning a future [ModelResponse],
/// the same shape as the per-file fakes in the confirmation and loop tests.
/// The next [complete] records the request, then invokes the next step.
/// A step may return a response or throw.
class ScriptedProvider implements AgentProvider {
  /// Creates a provider that invokes [steps] in order.
  ScriptedProvider(Iterable<Future<ModelResponse> Function()> steps)
    : _steps = List<Future<ModelResponse> Function()>.of(steps);

  final List<Future<ModelResponse> Function()> _steps;

  /// Requests in call order. History is the list the loop passed in.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    if (_steps.isEmpty) {
      throw StateError('ScriptedProvider response queue is empty.');
    }
    return _steps.removeAt(0)();
  }
}

/// Signed-in conversation with the two tools chat widget tests share.
///
/// [lookup_status] is read-only and returns `{'id': id, 'status': 'ready'}`.
/// [submit_request] requires confirmation. Each time its handler runs, the
/// validated arguments are appended to [submitExecutions].
///
/// [signedIn] starts true. Assign it before the next sign-in check
/// (`refreshAuth`, `send`, or a stream entry point) to flip authentication.
/// [provider.requests] is every model request in call order.
class ChatFixture {
  /// Creates a conversation served by [responses] in order.
  ///
  /// [budget] and [limits] are passed through so a test can force
  /// `budgetExceeded` or a short step cap without rebuilding the tools.
  ChatFixture({
    Iterable<ScriptedStreamResponse> responses = const [],
    this.signedIn = true,
    this.budget,
    this.limits = const AgentLimits(),
    ConfirmationHandler? onConfirm,
    this.submitConfirmationText,
    this.submitDescription,
    this.activityReports,
  }) : provider = ScriptedStreamingProvider(responses),
       submitExecutions = <Map<String, Object?>>[] {
    conversation = AgentConversation(
      provider: provider,
      tools: _tools(),
      isAuthenticated: () => authGate == null ? signedIn : authGate!.future,
      limits: limits,
      budget: budget,
      onConfirm: onConfirm,
      activityReports: activityReports,
    );
  }

  /// Scripted streaming provider. [ScriptedStreamingProvider.requests] records
  /// each model call.
  final ScriptedStreamingProvider provider;

  /// Arguments of each `submit_request` handler run, in order.
  final List<Map<String, Object?>> submitExecutions;

  /// Spending ceiling passed to the conversation. Null skips the budget gate.
  final BudgetGuard? budget;

  /// Step and response-size caps passed to the conversation.
  final AgentLimits limits;

  /// True when the next sign-in check should succeed.
  bool signedIn;

  /// When set, a sign-in check waits for this completer and answers with its
  /// value instead of reading [signedIn], so a test can hold the check open.
  Completer<bool>? authGate;

  /// Buyer-facing default carried by the registered `submit_request` tool.
  /// Null means the tool has none.
  final String? submitConfirmationText;

  /// Model-facing description of the registered `submit_request` tool.
  /// Null keeps the standard harness description.
  final String? submitDescription;

  /// Activity reports of the conversation, as a host turns them on. Null
  /// (the default) keeps them off.
  ///
  /// The scripted provider is one the test wrote, so nothing is reported;
  /// the conversation then only gives its conversation id, which a saved
  /// record holds while reports are on.
  final ActivityReports? activityReports;

  /// Conversation under test. Registered tools are `lookup_status` and
  /// `submit_request` only.
  late final AgentConversation conversation;

  /// Controller [pumpChat] bound to this fixture, if any.
  AgentChatController? controller;

  AgentToolRegistry _tools() {
    return AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_status',
          description: 'Look up the status of one item.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) => {'id': args['id'], 'status': 'ready'},
        ),
      )
      ..add(
        AgentTool(
          name: 'submit_request',
          description: submitDescription ?? 'Submit a request for one item.',
          params: [
            ParamSpec.string('id', 'Item id.'),
            ParamSpec.string('note', 'Note to attach.'),
          ],
          risk: Risk.critical,
          confirmationText: submitConfirmationText,
          handler: (args, _) {
            submitExecutions.add(
              Map<String, Object?>.unmodifiable(Map<String, Object?>.of(args)),
            );
            return {'submitted': true};
          },
        ),
      );
  }
}

/// Pumps [AgentChatView] inside a [MaterialApp] and returns the fixture.
///
/// [locale] defaults to English (`Locale('en')`), [textDirection] to
/// [TextDirection.ltr], [textScale] to 1.0, and [disableAnimations] to false.
/// [textScale] is applied with [TextScaler.linear] through [MediaQuery] (the
/// text scale factor); [disableAnimations] is the platform reduced-motion
/// setting the motion pass gates on.
/// [theme] is the [MaterialApp] theme. [chatTheme] is the view's
/// [AgentChatTheme] argument. [actions] and [quickReplies] are passed to the
/// view.
///
/// When [fixture] is omitted, a default signed-in [ChatFixture] is created.
/// When [controller] is omitted, one is created for that fixture's
/// conversation. The controller used for the view is stored on
/// [ChatFixture.controller]. Pass both when the controller was built with
/// extra callbacks; it should be the controller for [fixture.conversation].
Future<ChatFixture> pumpChat(
  WidgetTester tester, {
  ChatFixture? fixture,
  AgentChatController? controller,
  Locale locale = const Locale('en'),
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1.0,
  bool disableAnimations = false,
  ThemeData? theme,
  AgentChatTheme? chatTheme,
  Map<String, ActionPresentation> actions = const {},
  List<QuickReply> quickReplies = const [],
  UnavailableQuickReply unavailableQuickReplies = UnavailableQuickReply.hide,
  ShikKitStrings? strings,
  UsageIndicator usageIndicator = UsageIndicator.hidden,
}) async {
  final chat = fixture ?? ChatFixture();
  final viewController =
      controller ?? AgentChatController(conversation: chat.conversation);
  chat.controller = viewController;
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: <Locale>[locale],
      localizationsDelegates: const [
        _PermissiveWidgetsDelegate(),
        _PermissiveMaterialDelegate(),
        _PermissiveCupertinoDelegate(),
      ],
      theme: theme,
      debugShowCheckedModeBanner: false,
      home: Builder(
        builder: (context) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: disableAnimations,
            ),
            child: Directionality(
              textDirection: textDirection,
              child: AgentChatView(
                controller: viewController,
                actions: actions,
                quickReplies: quickReplies,
                theme: chatTheme,
                strings: strings,
                unavailableQuickReplies: unavailableQuickReplies,
                usageIndicator: usageIndicator,
              ),
            ),
          );
        },
      ),
    ),
  );
  return chat;
}

class _PermissiveWidgetsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _PermissiveWidgetsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) =>
      DefaultWidgetsLocalizations.load(locale);

  @override
  bool shouldReload(_PermissiveWidgetsDelegate old) => false;
}

class _PermissiveMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _PermissiveMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      DefaultMaterialLocalizations.load(locale);

  @override
  bool shouldReload(_PermissiveMaterialDelegate old) => false;
}

class _PermissiveCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _PermissiveCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      DefaultCupertinoLocalizations.load(locale);

  @override
  bool shouldReload(_PermissiveCupertinoDelegate old) => false;
}

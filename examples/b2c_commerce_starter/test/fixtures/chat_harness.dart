import 'dart:async';
import 'dart:io';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_store.dart';
import 'scripted_provider.dart';

/// Pumps [card] inside a [MaterialApp] with [locale], [textDirection], and
/// [textScale].
///
/// [textScale] is applied with [TextScaler.linear]. [strings] wraps [card] in
/// an explicit [CommerceLocalizations]. [stringsDelegate] is registered on the
/// app; when it is omitted, [CommerceLocalizations.delegate] is used.
Future<void> pumpCard(
  WidgetTester tester,
  Widget card, {
  Locale locale = const Locale('en'),
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1.0,
  CommerceStrings? strings,
  LocalizationsDelegate<CommerceStrings>? stringsDelegate,
}) async {
  _useSurface(tester, const Size(390, 844));
  _useFakeImages();
  final child = strings == null
      ? card
      : CommerceLocalizations(strings: strings, child: card);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar'), Locale('fr')],
      localizationsDelegates: [
        stringsDelegate ?? CommerceLocalizations.delegate,
        const _PermissiveWidgetsDelegate(),
        const _PermissiveMaterialDelegate(),
        const _PermissiveCupertinoDelegate(),
      ],
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Builder(
          builder: (context) {
            return MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: Directionality(textDirection: textDirection, child: child),
            );
          },
        ),
      ),
    ),
  );
}

/// A shop chat bound to a [FakeStore] and a scripted [AgentProvider].
class ShopChat {
  /// Creates a handle for the widgets [pumpShopChat] built.
  ShopChat({
    required this.store,
    required this.provider,
    required this.preset,
    required this.controller,
  });

  /// Host store the preset's mapping calls.
  final FakeStore store;

  /// Provider the conversation calls, in script order.
  final ScriptedProvider provider;

  /// Preset registered into the conversation.
  ///
  /// [EcommercePreset.actions] is what [AgentChatView] was given, unless
  /// [pumpShopChat] was passed a replacement.
  final EcommercePreset preset;

  /// Controller owning the transcript. Disposed with the test.
  final AgentChatController controller;
}

/// Pumps [AgentChatView] over an [AgentChatController] whose conversation uses
/// [preset] tools and [preset.actions].
///
/// [store] and [provider] are required. [clock] is forwarded to
/// [EcommercePreset] (the same test seam as the preset constructor). The chat
/// drives confirmation through the view: [AgentChatController] uses
/// `sendStream`, so the conversation's `onConfirm` callback is not installed.
/// Accept and Reject on the card are that seam.
///
/// [actions], when set, replaces `preset.actions`. Pass a function that
/// spreads `preset.actions` to override one tool.
///
/// [config] is forwarded to [EcommercePreset]. [offerState], when true, also
/// passes `preset.currentState` to the conversation (null otherwise), so each
/// request carries the cart as it is when the reply starts. It defaults to
/// false.
Future<ShopChat> pumpShopChat(
  WidgetTester tester, {
  required FakeStore store,
  required ScriptedProvider provider,
  Locale locale = const Locale('en'),
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1.0,
  DateTime Function()? clock,
  Map<String, ActionPresentation> Function(EcommercePreset preset)? actions,
  FutureOr<void> Function(ActionOutcome outcome)? onActionCompleted,
  CommerceConfig config = const CommerceConfig(),
  bool offerState = false,
}) async {
  _useSurface(tester, const Size(800, 1400));
  _useFakeImages();
  final preset = EcommercePreset(
    mapping: store.mapping,
    config: config,
    clock: clock,
  );
  final registry = AgentToolRegistry();
  preset.registerInto(registry);
  final conversation = AgentConversation(
    provider: provider,
    tools: registry,
    isAuthenticated: () => true,
    systemPrompt: preset.systemPrompt,
    limits: const AgentLimits(maxSteps: 8),
    currentState: offerState ? preset.currentState : null,
  );
  final controller = AgentChatController(
    conversation: conversation,
    onActionCompleted: onActionCompleted,
  );
  final chat = ShopChat(
    store: store,
    provider: provider,
    preset: preset,
    controller: controller,
  );
  addTearDown(controller.dispose);
  addTearDown(preset.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar'), Locale('fr')],
      localizationsDelegates: const [
        CommerceLocalizations.delegate,
        ShikKitLocalizations.delegate,
        _PermissiveWidgetsDelegate(),
        _PermissiveMaterialDelegate(),
        _PermissiveCupertinoDelegate(),
      ],
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Builder(
          builder: (context) {
            return MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: Directionality(
                textDirection: textDirection,
                child: AgentChatView(
                  controller: controller,
                  actions: actions?.call(preset) ?? preset.actions,
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
  return chat;
}

/// Types [text] into the composer and taps Send.
Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

/// Pumps until [controller] reports [phase], then asserts that it does.
Future<void> untilPhase(
  WidgetTester tester,
  AgentChatController controller,
  ChatPhase phase,
) async {
  for (var i = 0; i < 80 && controller.phase != phase; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(controller.phase, phase);
}

void _useSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _useFakeImages() {
  final previous = HttpOverrides.current;
  HttpOverrides.global = _AllowAllHttpOverrides();
  addTearDown(() {
    HttpOverrides.global = previous;
  });
}

class _AllowAllHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _FakeImageClient();
  }
}

class _FakeImageClient extends Fake implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeImageRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => getUrl(url);
}

class _FakeImageRequest extends Fake implements HttpClientRequest {
  @override
  HttpHeaders get headers => _FakeImageHeaders();

  @override
  set followRedirects(bool value) {}

  @override
  set persistentConnection(bool value) {}

  @override
  Future<HttpClientResponse> close() async => _FakeImageResponse();
}

class _FakeImageHeaders extends Fake implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _FakeImageResponse extends Fake implements HttpClientResponse {
  static const _png = <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1F,
    0x15,
    0xC4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0A,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9C,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0D,
    0x0A,
    0x2D,
    0xB4,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ];

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _png.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  Future<E> drain<E>([E? futureValue]) async => futureValue as E;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_png).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

class _PermissiveWidgetsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _PermissiveWidgetsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    return DefaultWidgetsLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveWidgetsDelegate old) => false;
}

class _PermissiveMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _PermissiveMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    return DefaultMaterialLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveMaterialDelegate old) => false;
}

class _PermissiveCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _PermissiveCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    return DefaultCupertinoLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveCupertinoDelegate old) => false;
}

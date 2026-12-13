import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'commerce_strings.dart';

/// Looks up [CommerceStrings] for a [BuildContext].
///
/// Place this widget above a card to supply the explicit `strings:` argument.
/// Hosts can also register [delegate] (or [withOverrides]) on their
/// [Localizations] widget.
class CommerceLocalizations extends InheritedWidget {
  /// Provides [strings] to the subtree.
  const CommerceLocalizations({
    super.key,
    required this.strings,
    required super.child,
  });

  /// Strings passed in by the host, ahead of any locale lookup.
  final CommerceStrings strings;

  /// Built-in copy keyed by language code.
  static const Map<String, CommerceStrings> _builtIn = {
    'en': CommerceStrings.en,
    'ar': CommerceStrings.ar,
  };

  /// Loads [CommerceStrings] from the built-in table, falling back to English.
  ///
  /// [isSupported] is true for every language code so an unsupported locale
  /// still resolves (to English) instead of being dropped by [Localizations].
  static const LocalizationsDelegate<CommerceStrings> delegate =
      _CommerceStringsDelegate();

  /// A delegate whose [byLanguage] entries replace the built-in table.
  ///
  /// A language code missing from both tables resolves to English.
  static LocalizationsDelegate<CommerceStrings> withOverrides(
    Map<String, CommerceStrings> byLanguage,
  ) {
    return _CommerceStringsDelegate(byLanguage);
  }

  /// Resolves strings for [context].
  ///
  /// Order: an explicit [CommerceLocalizations] ancestor, then a
  /// delegate-registered [CommerceStrings] on the ambient [Localizations],
  /// then the built-in table for the ambient language code, then English.
  static CommerceStrings of(BuildContext context) {
    final explicit = context
        .dependOnInheritedWidgetOfExactType<CommerceLocalizations>();
    if (explicit != null) return explicit.strings;

    final loaded = Localizations.of<CommerceStrings>(context, CommerceStrings);
    if (loaded != null) return loaded;

    final code = Localizations.maybeLocaleOf(context)?.languageCode;
    if (code != null) {
      final match = _builtIn[code];
      if (match != null) return match;
    }
    return CommerceStrings.en;
  }

  @override
  bool updateShouldNotify(CommerceLocalizations oldWidget) {
    return strings != oldWidget.strings;
  }
}

class _CommerceStringsDelegate extends LocalizationsDelegate<CommerceStrings> {
  const _CommerceStringsDelegate([this.overrides = const {}]);

  final Map<String, CommerceStrings> overrides;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CommerceStrings> load(Locale locale) {
    final code = locale.languageCode;
    final strings =
        overrides[code] ??
        CommerceLocalizations._builtIn[code] ??
        CommerceStrings.en;
    return SynchronousFuture<CommerceStrings>(strings);
  }

  @override
  bool shouldReload(_CommerceStringsDelegate old) {
    return !mapEquals(overrides, old.overrides);
  }
}

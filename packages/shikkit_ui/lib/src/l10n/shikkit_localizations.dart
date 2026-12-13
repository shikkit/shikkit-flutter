import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'shikkit_strings.dart';

/// Looks up [ShikKitStrings] for a [BuildContext].
///
/// Place this widget above the chat to supply the explicit `strings:` argument.
/// Hosts can also register [delegate] (or [withOverrides]) on their
/// [Localizations] widget.
class ShikKitLocalizations extends InheritedWidget {
  /// Provides [strings] to the subtree.
  const ShikKitLocalizations({
    super.key,
    required this.strings,
    required super.child,
  });

  /// Strings passed in by the host, ahead of any locale lookup.
  final ShikKitStrings strings;

  /// Built-in copy keyed by language code.
  static const Map<String, ShikKitStrings> _builtIn = {
    'en': ShikKitStrings.en,
    'ar': ShikKitStrings.ar,
  };

  /// Loads [ShikKitStrings] from the built-in table, falling back to English.
  ///
  /// [isSupported] is true for every language code so an unsupported locale
  /// still resolves (to English) instead of being dropped by [Localizations].
  static const LocalizationsDelegate<ShikKitStrings> delegate =
      _ShikKitStringsDelegate();

  /// A delegate whose [byLanguage] entries replace the built-in table.
  ///
  /// A language code missing from both tables resolves to English.
  static LocalizationsDelegate<ShikKitStrings> withOverrides(
    Map<String, ShikKitStrings> byLanguage,
  ) {
    return _ShikKitStringsDelegate(byLanguage);
  }

  /// Resolves strings for [context].
  ///
  /// Order: an explicit [ShikKitLocalizations] ancestor, then a
  /// delegate-registered [ShikKitStrings] on the ambient [Localizations],
  /// then the built-in table for the ambient language code, then English.
  static ShikKitStrings of(BuildContext context) {
    final explicit = context
        .dependOnInheritedWidgetOfExactType<ShikKitLocalizations>();
    if (explicit != null) return explicit.strings;

    final loaded = Localizations.of<ShikKitStrings>(context, ShikKitStrings);
    if (loaded != null) return loaded;

    final code = Localizations.maybeLocaleOf(context)?.languageCode;
    if (code != null) {
      final match = _builtIn[code];
      if (match != null) return match;
    }
    return ShikKitStrings.en;
  }

  @override
  bool updateShouldNotify(ShikKitLocalizations oldWidget) {
    return strings != oldWidget.strings;
  }
}

class _ShikKitStringsDelegate extends LocalizationsDelegate<ShikKitStrings> {
  const _ShikKitStringsDelegate([this.overrides = const {}]);

  final Map<String, ShikKitStrings> overrides;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<ShikKitStrings> load(Locale locale) {
    final code = locale.languageCode;
    final strings =
        overrides[code] ??
        ShikKitLocalizations._builtIn[code] ??
        ShikKitStrings.en;
    return SynchronousFuture<ShikKitStrings>(strings);
  }

  @override
  bool shouldReload(_ShikKitStringsDelegate old) {
    return !mapEquals(overrides, old.overrides);
  }
}

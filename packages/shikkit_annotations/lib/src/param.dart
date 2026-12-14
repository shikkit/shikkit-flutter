/// Date or date-time marking for a text parameter.
enum ParamFormat {
  /// A calendar date in the form YYYY-MM-DD.
  date,

  /// An RFC 3339 date-time, for example 2026-12-14T09:30:00Z.
  dateTime,
}

/// Describes one action parameter for the model.
class Param {
  /// Creates a parameter annotation.
  ///
  /// [format] marks the parameter as a [ParamFormat.date] or
  /// [ParamFormat.dateTime]. It applies to `String` parameters, `DateTime`
  /// parameters, and lists of either, and is refused on every other type.
  const Param(this.description, {this.format});

  /// What the parameter means, in plain language.
  final String description;

  /// Date format carried by the parameter, when set.
  final ParamFormat? format;
}

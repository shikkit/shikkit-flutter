/// USD prices for one million input or output tokens.
class Pricing {
  /// Creates a price table.
  ///
  /// Both prices are USD and must be zero or positive.
  const Pricing({
    required this.inputPerMillionTokens,
    required this.outputPerMillionTokens,
    this.cachedInputPerMillionTokens,
  }) : assert(inputPerMillionTokens >= 0, 'input price must be >= 0'),
       assert(outputPerMillionTokens >= 0, 'output price must be >= 0'),
       assert(
         cachedInputPerMillionTokens == null ||
             cachedInputPerMillionTokens >= 0,
         'cached input price must be >= 0',
       );

  /// USD charged for one million prompt tokens.
  final double inputPerMillionTokens;

  /// USD charged for one million completion tokens.
  final double outputPerMillionTokens;

  /// USD charged for one million cached prompt tokens.
  ///
  /// Null prices cached tokens at [inputPerMillionTokens].
  final double? cachedInputPerMillionTokens;

  /// USD cost of [inputTokens] and [outputTokens] at these prices.
  ///
  /// [cachedInputTokens] is the cached part of [inputTokens]. It is priced at
  /// [cachedInputPerMillionTokens] when that price is set, and at
  /// [inputPerMillionTokens] otherwise.
  double costOf({
    required int inputTokens,
    required int outputTokens,
    int cachedInputTokens = 0,
  }) {
    final cachedPrice = cachedInputPerMillionTokens ?? inputPerMillionTokens;
    return (inputTokens - cachedInputTokens) * inputPerMillionTokens / 1000000 +
        cachedInputTokens * cachedPrice / 1000000 +
        outputTokens * outputPerMillionTokens / 1000000;
  }
}

import 'package:shikkit_annotations/shikkit_annotations.dart';

/// Primary tone used by the enum reading actions.
enum ReadingTone { calm, bright }

/// Secondary palette used by the enum reading actions.
enum ReadingPalette { warm, cool, muted }

/// Record whose field is an enum from this file.
@ActionObject()
class ToneNote {
  const ToneNote({
    @Param('Tone') required this.tone,
    @Param('Label') required this.label,
  });

  final ReadingTone tone;
  final String label;
}

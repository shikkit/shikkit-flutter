/// Reads an assistant reply into blocks of styled text.
///
/// Plain Dart, with no Flutter import and not exported from the package.
/// Formatting only changes appearance: a reply is never interpreted as a link,
/// image, HTML or a control.
library;

/// What a reply block is.
enum ReplyBlockKind {
  /// Consecutive plain lines of text.
  paragraph,

  /// A numbered heading, `#` through `######`.
  heading,

  /// One bulleted or numbered list item.
  listItem,

  /// A fenced code block.
  code,
}

/// One run of visible reply text with its styling.
class ReplySpan {
  /// Creates a styled run.
  const ReplySpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
  });

  /// Visible characters, without any formatting mark.
  final String text;

  /// Whether this run is bold.
  final bool bold;

  /// Whether this run is italic.
  final bool italic;

  /// Whether this run is inline or block code.
  final bool code;
}

/// One block of a reply.
class ReplyBlock {
  /// Creates a block.
  const ReplyBlock({
    required this.kind,
    required this.spans,
    this.level = 0,
    this.marker,
  });

  /// The block's kind.
  final ReplyBlockKind kind;

  /// Visible runs in reading order.
  final List<ReplySpan> spans;

  /// List nesting level, from 0. Always 0 for other kinds.
  final int level;

  /// The written list number such as `1.`, or `•` for a bullet; null otherwise.
  final String? marker;

  /// The block's visible text.
  String get text => spans.map((span) => span.text).join();
}

/// Reads [text] into reply blocks.
///
/// When [arriving] is true the text is still streaming: a mark that has begun
/// is not drawn as a character, and a partial block mark is held back.
List<ReplyBlock> readReply(String text, {required bool arriving}) {
  if (text.isEmpty) return const <ReplyBlock>[];
  final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  return _ReplyReader(lines, arriving: arriving).read();
}

const int _backslash = 0x5C;
const int _backtick = 0x60;
const int _star = 0x2A;
const int _underscore = 0x5F;
const int _hash = 0x23;
const int _plus = 0x2B;
const int _minus = 0x2D;
const int _space = 0x20;
const int _tab = 0x09;
const int _lf = 0x0A;
const int _cr = 0x0D;
const int _pipe = 0x7C;
const int _bang = 0x21;
const int _openBracket = 0x5B;
const int _lessThan = 0x3C;

final RegExp _spacePattern = RegExp(r'^\s$', unicode: true);
final RegExp _punctuationPattern = RegExp(r'^[\p{P}\p{S}]$', unicode: true);
final RegExp _wordPattern = RegExp(r'^[\p{L}\p{N}\p{M}]$', unicode: true);
final RegExp _digitPattern = RegExp(r'^[\p{Nd}]$', unicode: true);
final RegExp _headingPattern = RegExp(
  r'^[ \t]*(#{1,6})[ \t]+(.*)$',
  unicode: true,
);
final RegExp _bulletPattern = RegExp(
  r'^([ \t]*)([-*+])[ \t]+(.*)$',
  unicode: true,
);
final RegExp _numberedPattern = RegExp(
  r'^([ \t]*)(\p{Nd}+)([.)])[ \t]+(.*)$',
  unicode: true,
);
final RegExp _escapedNumberPattern = RegExp(
  r'^([ \t]*)(\p{Nd}+)\\([.)])(.*)$',
  unicode: true,
);
final RegExp _partialBlockMarkPattern = RegExp(
  r'^[ \t]*(?:#{1,6}|[-*+]|\p{Nd}+[.)]?|~+)[ \t]*$',
  unicode: true,
);
final RegExp _tableSeparatorPattern = RegExp(
  r'^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?$',
  unicode: true,
);
final RegExp _fencePattern = RegExp(r'^[ \t]*(`{3,}|~{3,})(.*)$');
final RegExp _linkPattern = RegExp(r'!?\[[^\]\n]*\]\([^)\n]*\)');
final RegExp _htmlCommentPattern = RegExp(r'<!--[\s\S]*?-->');
final RegExp _htmlTagPattern = RegExp(r'</?[A-Za-z][^>\n]*>');
final RegExp _urlPattern = RegExp(r'[A-Za-z][A-Za-z0-9+.\-]*://[^\s*`<>]+');
final RegExp _lineWhitespacePattern = RegExp(r'\s');

bool _isSpaceCode(int code) {
  if (code == _space ||
      code == _tab ||
      code == _lf ||
      code == _cr ||
      code == 0x0B ||
      code == 0x0C) {
    return true;
  }
  if (code <= 0x7F) return false;
  return _spacePattern.hasMatch(String.fromCharCode(code));
}

bool _isPunctuationCode(int code) {
  if (code <= 0x7F) {
    return (code >= 0x21 && code <= 0x2F) ||
        (code >= 0x3A && code <= 0x40) ||
        (code >= 0x5B && code <= 0x60) ||
        (code >= 0x7B && code <= 0x7E);
  }
  return _punctuationPattern.hasMatch(String.fromCharCode(code));
}

bool _isWordCode(int code) {
  if (code >= 0x30 && code <= 0x39) return true;
  if (code >= 0x41 && code <= 0x5A) return true;
  if (code >= 0x61 && code <= 0x7A) return true;
  if (code < 0x80) return false;
  return _wordPattern.hasMatch(String.fromCharCode(code));
}

bool _isDigitCode(int code) {
  if (code >= 0x30 && code <= 0x39) return true;
  if (code < 0x80) return false;
  return _digitPattern.hasMatch(String.fromCharCode(code));
}

bool _isAsciiLetter(int code) {
  return (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);
}

bool _isEscapable(int code) {
  return code == _backslash ||
      code == _star ||
      code == _underscore ||
      code == _backtick ||
      code == _hash ||
      code == _plus ||
      code == _minus;
}

bool _isHoldableTrailing(int code) {
  return code == _star ||
      code == _underscore ||
      code == _backtick ||
      code == _backslash;
}

String _stripTrailingHoldRun(String text) {
  var end = text.length;
  while (end > 0 && _isHoldableTrailing(text.codeUnitAt(end - 1))) {
    end--;
  }
  return text.substring(0, end);
}

bool _isThematicText(String line) {
  final compact = line.replaceAll(_lineWhitespacePattern, '');
  if (compact.length < 3) return false;
  final first = compact.codeUnitAt(0);
  if (first != _minus && first != _star && first != _underscore) {
    return false;
  }
  for (var i = 1; i < compact.length; i++) {
    if (compact.codeUnitAt(i) != first) return false;
  }
  return true;
}

bool _isTableLine(String line) {
  final trimmed = line.trimLeft();
  if (trimmed.isEmpty) return false;
  if (trimmed.codeUnitAt(0) == _pipe) return true;
  if (!trimmed.contains('|')) return false;
  return _tableSeparatorPattern.hasMatch(trimmed);
}

int _indentLevel(String indent) {
  var columns = 0;
  for (var i = 0; i < indent.length; i++) {
    final code = indent.codeUnitAt(i);
    if (code == _space) {
      columns += 1;
    } else if (code == _tab) {
      columns += 2;
    } else {
      break;
    }
  }
  return columns ~/ 2;
}

String _unescapeLineStartNumber(String line) {
  final match = _escapedNumberPattern.firstMatch(line);
  if (match == null) return line;
  return '${match.group(1)}${match.group(2)}${match.group(3)}${match.group(4)}';
}

class _Fence {
  const _Fence(this.char, this.length);

  final int char;
  final int length;

  static _Fence? open(String line) {
    final match = _fencePattern.firstMatch(line);
    if (match == null) return null;
    final run = match.group(1)!;
    // A backtick later on the line makes this inline code, not a fence.
    if (run.codeUnitAt(0) == _backtick && match.group(2)!.contains('`')) {
      return null;
    }
    return _Fence(run.codeUnitAt(0), run.length);
  }

  bool closes(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return false;
    var count = 0;
    while (count < trimmed.length && trimmed.codeUnitAt(count) == char) {
      count++;
    }
    return count >= length && count == trimmed.length;
  }

  bool possibleClose(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return false;
    for (var i = 0; i < trimmed.length; i++) {
      if (trimmed.codeUnitAt(i) != char) return false;
    }
    return true;
  }
}

class _RawBlock {
  _RawBlock.inline(this.kind, this.raw, {this.level = 0, this.marker})
    : literal = false;

  _RawBlock.literal(this.raw)
    : kind = ReplyBlockKind.paragraph,
      literal = true,
      level = 0,
      marker = null;

  _RawBlock.code(this.raw)
    : kind = ReplyBlockKind.code,
      literal = false,
      level = 0,
      marker = null;

  final ReplyBlockKind kind;
  final String raw;
  final bool literal;
  final int level;
  final String? marker;
}

class _ReplyReader {
  _ReplyReader(this.text, {required this.arriving});

  final String text;
  final bool arriving;
  bool _lastLineHeld = false;

  List<ReplyBlock> read() {
    final rawBlocks = _readBlocks();
    final lastIndex = rawBlocks.length - 1;
    final endsHolding =
        arriving &&
        !_lastLineHeld &&
        text.isNotEmpty &&
        _isHoldableTrailing(text.codeUnitAt(text.length - 1));
    final blocks = <ReplyBlock>[];
    for (var i = 0; i < rawBlocks.length; i++) {
      final raw = rawBlocks[i];
      if (raw.kind == ReplyBlockKind.code) {
        blocks.add(
          ReplyBlock(
            kind: ReplyBlockKind.code,
            spans: <ReplySpan>[ReplySpan(raw.raw, code: true)],
          ),
        );
        continue;
      }
      if (raw.literal) {
        blocks.add(
          ReplyBlock(
            kind: raw.kind,
            spans: <ReplySpan>[ReplySpan(raw.raw)],
            level: raw.level,
            marker: raw.marker,
          ),
        );
        continue;
      }
      final isLast = i == lastIndex;
      var source = raw.raw;
      if (isLast && endsHolding) source = _stripTrailingHoldRun(source);
      final spans = _InlineParser(source, arriving: arriving && isLast).parse();
      if (spans.isEmpty &&
          raw.kind == ReplyBlockKind.paragraph &&
          source.isEmpty) {
        continue;
      }
      blocks.add(
        ReplyBlock(
          kind: raw.kind,
          spans: spans,
          level: raw.level,
          marker: raw.marker,
        ),
      );
    }
    return blocks;
  }

  List<_RawBlock> _readBlocks() {
    final lines = text.split('\n');
    final endsWithNewline = text.endsWith('\n');
    final blocks = <_RawBlock>[];
    final paragraphLines = <String>[];

    void flushParagraph() {
      if (paragraphLines.isEmpty) return;
      blocks.add(
        _RawBlock.inline(ReplyBlockKind.paragraph, paragraphLines.join('\n')),
      );
      paragraphLines.clear();
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final isLastNoNewline = i == lines.length - 1 && !endsWithNewline;
      final fence = _Fence.open(line);
      if (fence != null) {
        if (arriving && isLastNoNewline) {
          flushParagraph();
          _lastLineHeld = true;
          break;
        }
        flushParagraph();
        int? heldCandidate;
        var searchEnd = lines.length;
        if (arriving && !endsWithNewline && lines.length > i + 1) {
          if (fence.possibleClose(lines.last)) {
            heldCandidate = lines.length - 1;
            searchEnd = lines.length - 1;
          }
        }
        int? closeIndex;
        for (var j = i + 1; j < searchEnd; j++) {
          if (fence.closes(lines[j])) {
            closeIndex = j;
            break;
          }
        }
        if (closeIndex != null) {
          final content = lines.sublist(i + 1, closeIndex).join('\n');
          blocks.add(_RawBlock.code(content));
          i = closeIndex + 1;
          continue;
        }
        if (arriving) {
          final contentEnd = heldCandidate ?? lines.length;
          final content = lines.sublist(i + 1, contentEnd).join('\n');
          blocks.add(_RawBlock.code(content));
          if (heldCandidate != null) _lastLineHeld = true;
          i = lines.length;
          continue;
        }
        blocks.add(_RawBlock.literal(lines.sublist(i).join('\n')));
        i = lines.length;
        continue;
      }
      if (arriving &&
          isLastNoNewline &&
          _partialBlockMarkPattern.hasMatch(line)) {
        flushParagraph();
        _lastLineHeld = true;
        break;
      }
      if (line.trim().isEmpty) {
        flushParagraph();
        i++;
        continue;
      }
      final heading = _headingPattern.firstMatch(line);
      if (heading != null) {
        flushParagraph();
        blocks.add(_RawBlock.inline(ReplyBlockKind.heading, heading.group(2)!));
        i++;
        continue;
      }
      if (_isThematicText(line)) {
        paragraphLines.add(_unescapeLineStartNumber(line));
        i++;
        continue;
      }
      if (_isTableLine(line) ||
          (line.contains('|') &&
              i + 1 < lines.length &&
              _isTableLine(lines[i + 1]) &&
              !lines[i + 1].trimLeft().startsWith('|'))) {
        flushParagraph();
        // The whole run of pipe lines is one literal block, rows without
        // outer pipes included.
        var end = i + 1;
        while (end < lines.length && lines[end].contains('|')) {
          end++;
        }
        blocks.add(_RawBlock.literal(lines.sublist(i, end).join('\n')));
        i = end;
        continue;
      }
      final bullet = _bulletPattern.firstMatch(line);
      if (bullet != null) {
        flushParagraph();
        blocks.add(
          _RawBlock.inline(
            ReplyBlockKind.listItem,
            bullet.group(3)!,
            level: _indentLevel(bullet.group(1)!),
            marker: '•',
          ),
        );
        i++;
        continue;
      }
      final numbered = _numberedPattern.firstMatch(line);
      if (numbered != null) {
        flushParagraph();
        blocks.add(
          _RawBlock.inline(
            ReplyBlockKind.listItem,
            numbered.group(4)!,
            level: _indentLevel(numbered.group(1)!),
            marker: '${numbered.group(2)}${numbered.group(3)}',
          ),
        );
        i++;
        continue;
      }
      paragraphLines.add(_unescapeLineStartNumber(line));
      i++;
    }
    flushParagraph();
    return blocks;
  }
}

class _InlineParser {
  _InlineParser(this.source, {required this.arriving});

  final String source;
  final bool arriving;
  final List<ReplySpan> _spans = <ReplySpan>[];

  List<ReplySpan> parse() {
    _parseRange(0, source.length, bold: false, italic: false, code: false);
    return _spans;
  }

  void _emit(String text, bool bold, bool italic, bool code) {
    if (text.isEmpty) return;
    if (_spans.isNotEmpty) {
      final last = _spans.last;
      if (last.bold == bold && last.italic == italic && last.code == code) {
        _spans[_spans.length - 1] = ReplySpan(
          last.text + text,
          bold: bold,
          italic: italic,
          code: code,
        );
        return;
      }
    }
    _spans.add(ReplySpan(text, bold: bold, italic: italic, code: code));
  }

  void _flush(_ParseFrame frame, int upTo) {
    if (upTo > frame.literalStart) {
      _emit(
        source.substring(frame.literalStart, upTo),
        frame.bold,
        frame.italic,
        frame.code,
      );
    }
  }

  void _parseRange(
    int start,
    int end, {
    required bool bold,
    required bool italic,
    required bool code,
  }) {
    // Nested emphasis is parsed with an explicit frame stack so untrusted
    // text cannot overflow the call stack.
    final frames = <_ParseFrame>[
      _ParseFrame(start, end, bold: bold, italic: italic, code: code),
    ];
    while (frames.isNotEmpty) {
      final frame = frames.last;
      if (frame.i >= frame.end) {
        _flush(frame, frame.end);
        frames.removeLast();
        continue;
      }
      var pushedChild = false;
      while (frame.i < frame.end) {
        final i = frame.i;
        final literalEnd = _literalRunEnd(i, frame.end);
        if (literalEnd > i) {
          frame.i = literalEnd;
          continue;
        }
        final value = source.codeUnitAt(i);
        if (value == _backslash) {
          if (i + 1 < frame.end && _isEscapable(source.codeUnitAt(i + 1))) {
            _flush(frame, i);
            _emit(
              source.substring(i + 1, i + 2),
              frame.bold,
              frame.italic,
              frame.code,
            );
            frame.i = i + 2;
            frame.literalStart = frame.i;
            continue;
          }
          frame.i++;
          continue;
        }
        if (value == _backtick) {
          var runEnd = i + 1;
          while (runEnd < frame.end && source.codeUnitAt(runEnd) == _backtick) {
            runEnd++;
          }
          final runLength = runEnd - i;
          final close = _findBacktickClose(runEnd, frame.end, runLength);
          if (close != null) {
            _flush(frame, i);
            _emit(
              source.substring(runEnd, close),
              frame.bold,
              frame.italic,
              true,
            );
            frame.i = close + runLength;
            frame.literalStart = frame.i;
            continue;
          }
          if (arriving) {
            _flush(frame, i);
            frame.code = true;
            frame.i = runEnd;
            frame.literalStart = runEnd;
            continue;
          }
          frame.i = runEnd;
          continue;
        }
        if (value == _star || value == _underscore) {
          var runEnd = i + 1;
          while (runEnd < frame.end && source.codeUnitAt(runEnd) == value) {
            runEnd++;
          }
          final runLength = runEnd - i;
          if (runLength > 3) {
            frame.i = runEnd;
            continue;
          }
          final prev = i > frame.start ? source.codeUnitAt(i - 1) : null;
          final next = runEnd < frame.end ? source.codeUnitAt(runEnd) : null;
          if (value == _underscore &&
              prev != null &&
              next != null &&
              _isWordCode(prev) &&
              _isWordCode(next)) {
            frame.i = runEnd;
            continue;
          }
          if (value == _star &&
              prev != null &&
              next != null &&
              _isDigitCode(prev) &&
              _isDigitCode(next)) {
            frame.i = runEnd;
            continue;
          }
          final bool canOpen;
          if (runLength == 1) {
            canOpen =
                next != null &&
                !_isSpaceCode(next) &&
                (!_isPunctuationCode(next) ||
                    prev == null ||
                    _isSpaceCode(prev) ||
                    _isPunctuationCode(prev));
          } else {
            canOpen = next != null && !_isSpaceCode(next);
          }
          if (canOpen) {
            final close = _findDelimiterClose(
              runEnd,
              frame.end,
              value,
              runLength,
            );
            if (close != null) {
              _flush(frame, i);
              final addBold = runLength >= 2;
              final addItalic = runLength == 1 || runLength == 3;
              final child = _ParseFrame(
                runEnd,
                close,
                bold: frame.bold || addBold,
                italic: frame.italic || addItalic,
                code: frame.code,
              );
              frame.i = close + runLength;
              frame.literalStart = frame.i;
              frames.add(child);
              pushedChild = true;
              break;
            }
            if (arriving) {
              _flush(frame, i);
              final addBold = runLength >= 2;
              final addItalic = runLength == 1 || runLength == 3;
              frame.bold = frame.bold || addBold;
              frame.italic = frame.italic || addItalic;
              frame.i = runEnd;
              frame.literalStart = runEnd;
              continue;
            }
          }
          frame.i = runEnd;
          continue;
        }
        frame.i++;
      }
      if (pushedChild) continue;
    }
  }

  int? _findBacktickClose(int from, int end, int runLength) {
    var i = from;
    while (i < end) {
      if (source.codeUnitAt(i) == _backtick) {
        var runEnd = i + 1;
        while (runEnd < end && source.codeUnitAt(runEnd) == _backtick) {
          runEnd++;
        }
        if (runEnd - i == runLength) return i;
        i = runEnd;
        continue;
      }
      i++;
    }
    return null;
  }

  int? _findDelimiterClose(int from, int end, int charCode, int runLength) {
    var i = from;
    while (i < end) {
      final value = source.codeUnitAt(i);
      if (value == _backslash) {
        if (i + 1 < end && _isEscapable(source.codeUnitAt(i + 1))) {
          i += 2;
          continue;
        }
        i++;
        continue;
      }
      if (value == _backtick) {
        var runEnd = i + 1;
        while (runEnd < end && source.codeUnitAt(runEnd) == _backtick) {
          runEnd++;
        }
        final close = _findBacktickClose(runEnd, end, runEnd - i);
        i = close == null ? runEnd : close + (runEnd - i);
        continue;
      }
      final literalEnd = _literalRunEnd(i, end);
      if (literalEnd > i) {
        i = literalEnd;
        continue;
      }
      if (value == charCode) {
        var runEnd = i + 1;
        while (runEnd < end && source.codeUnitAt(runEnd) == charCode) {
          runEnd++;
        }
        final length = runEnd - i;
        if (length == runLength) {
          final prev = i > from ? source.codeUnitAt(i - 1) : null;
          final next = runEnd < end ? source.codeUnitAt(runEnd) : null;
          final insideWord =
              charCode == _underscore &&
              prev != null &&
              next != null &&
              _isWordCode(prev) &&
              _isWordCode(next);
          final betweenDigits =
              charCode == _star &&
              prev != null &&
              next != null &&
              _isDigitCode(prev) &&
              _isDigitCode(next);
          if (!insideWord && !betweenDigits) {
            final bool canClose;
            if (runLength == 1) {
              canClose =
                  prev != null &&
                  !_isSpaceCode(prev) &&
                  (!_isPunctuationCode(prev) ||
                      next == null ||
                      _isSpaceCode(next) ||
                      _isPunctuationCode(next));
            } else {
              canClose = prev != null && !_isSpaceCode(prev);
            }
            if (canClose) return i;
          }
        }
        i = runEnd;
        continue;
      }
      i++;
    }
    return null;
  }

  int _literalRunEnd(int i, int end) {
    final value = source.codeUnitAt(i);
    if (value == _openBracket || value == _bang) {
      final match = _linkPattern.matchAsPrefix(source, i);
      if (match != null && match.end <= end) return match.end;
      return i;
    }
    if (value == _lessThan) {
      final comment = _htmlCommentPattern.matchAsPrefix(source, i);
      if (comment != null && comment.end <= end) return comment.end;
      final tag = _htmlTagPattern.matchAsPrefix(source, i);
      if (tag != null && tag.end <= end) return tag.end;
      return i;
    }
    if (_isAsciiLetter(value)) {
      if (i > 0 && _isWordCode(source.codeUnitAt(i - 1))) return i;
      final match = _urlPattern.matchAsPrefix(source, i);
      if (match != null && match.end <= end) return match.end;
    }
    return i;
  }
}

class _ParseFrame {
  _ParseFrame(
    this.start,
    this.end, {
    required this.bold,
    required this.italic,
    required this.code,
  }) : i = start,
       literalStart = start;

  final int start;
  final int end;
  int i;
  int literalStart;
  bool bold;
  bool italic;
  bool code;
}

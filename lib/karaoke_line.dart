import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'lyrics_align.dart';

/// The line being sung, filled in syllable by syllable as it is sung, like
/// karaoke screens. Redraws every frame from [position], which should
/// extrapolate between player updates (just_audio's position does).
class KaraokeLine extends StatefulWidget {
  const KaraokeLine({
    super.key,
    required this.line,
    required this.position,
    this.style,
    this.sungColor,
    this.dim = 1,
  });

  final TimedText line;
  final Duration Function() position;
  final TextStyle? style;

  /// The fill colour; the theme's primary by default.
  final Color? sungColor;

  /// How strongly the not yet sung text shows, 0 to 1. A colour, not an
  /// opacity layer, which would cost the GPU a pass of its own.
  final double dim;

  @override
  State<KaraokeLine> createState() => _KaraokeLineState();
}

/// A syllable's fill lasts until the next one starts, but at most this long,
/// so a pause after a word does not stretch its fill.
const _maxFillMs = 900;

class _KaraokeLineState extends State<KaraokeLine>
    with SingleTickerProviderStateMixin {
  // Rebuilds only when what is drawn changes: while a syllable fills in,
  // not for a paused song, a line waiting its turn or one already sung.
  late final Ticker _ticker = createTicker((_) {
    if (!mounted) return;
    final key = _drawn(widget.position().inMilliseconds);
    if (key != _shown) setState(() => _shown = key);
  })..start();
  (int, double)? _shown;

  /// What [build] draws at [ms]: how many syllables are fully sung, and how
  /// far the next one is, in steps fine enough not to show.
  (int, double) _drawn(int ms) {
    var full = 0;
    while (full < _starts.length && _filled(full, ms) >= 1) {
      full++;
    }
    final part = full < _starts.length ? _filled(full, ms) : 0.0;
    return (full, (part * 200).roundToDouble() / 200);
  }

  late List<String> _spans;
  late List<int> _starts;

  @override
  void initState() {
    super.initState();
    _split();
  }

  @override
  void didUpdateWidget(KaraokeLine old) {
    super.didUpdateWidget(old);
    if (old.line != widget.line) _split();
  }

  void _split() {
    _spans = syllableSpans(widget.line.text);
    _starts = syllableStarts(widget.line);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// How much of syllable [k] is sung at [ms], 0 to 1.
  double _filled(int k, int ms) {
    final start = _starts[k];
    final next = k + 1 < _starts.length ? _starts[k + 1] : widget.line.end;
    final length = (next - start).clamp(1, _maxFillMs);
    return ((ms - start) / length).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = (widget.style ?? DefaultTextStyle.of(context).style).copyWith(
      color: Colors.white,
    );
    final ms = widget.position().inMilliseconds;
    if (_spans.isEmpty) {
      return Text(widget.line.text, style: style, textAlign: TextAlign.center);
    }
    return Text.rich(
      TextSpan(
        children: [
          for (var k = 0; k < _spans.length; k++)
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: _Syllable(
                text: _spans[k],
                style: style,
                filled: _filled(k, ms),
                sung: widget.sungColor ?? scheme.primary,
                waiting: scheme.onSurface.withValues(alpha: widget.dim),
              ),
            ),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

class _Syllable extends StatelessWidget {
  const _Syllable({
    required this.text,
    required this.style,
    required this.filled,
    required this.sung,
    required this.waiting,
  });

  final String text;
  final TextStyle style;
  final double filled;
  final Color sung, waiting;

  @override
  Widget build(BuildContext context) {
    // Whole syllables are plain text; only the one filling in needs a mask,
    // which costs a layer of its own on the GPU.
    if (filled <= 0) return Text(text, style: style.copyWith(color: waiting));
    if (filled >= 1) return Text(text, style: style.copyWith(color: sung));
    // Paints the sung part from the left in one colour, the rest in another.
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        colors: [sung, sung, waiting, waiting],
        stops: [0, filled, filled, 1],
      ).createShader(bounds),
      child: Text(text, style: style),
    );
  }
}

/// Lyrics laid out like a karaoke machine: two fixed places, top and bottom,
/// that lines take turns in. The line being sung fills in; the next one
/// waits, dimmed, in the other place. When a line ends, only its place gets
/// the line after next, so nothing the singer is reading moves or resizes.
class KaraokeLyrics extends StatelessWidget {
  const KaraokeLyrics({
    super.key,
    required this.lyrics,
    required this.ms,
    required this.position,
    required this.style,
    this.lines = 3,
    this.sungColor,
  });

  final List<TimedText> lyrics;

  /// The fill colour of each line, as in duets; the theme's by default.
  final Color? Function(TimedText)? sungColor;

  /// Playback position used to pick lines; [position] drives the fill.
  final int ms;
  final Duration Function() position;
  final TextStyle style;

  /// Text lines each place can hold before the font shrinks.
  final int lines;

  /// Smallest font a long line may shrink to.
  static const minFont = 18.0;

  /// A break this long before a line gets a countdown.
  static const countdownAfterMs = 4000;

  /// Height taken besides the two places: the countdown and the gaps.
  static const _chrome = 24.0 + 8 + 20;

  @override
  Widget build(BuildContext context) {
    // The first line not finished: being sung, or next after a break.
    final current = lyrics.indexWhere((l) => l.end > ms);
    if (current < 0) return const SizedBox.shrink();
    final shown = <int?>[null, null];
    shown[current % 2] = current;
    if (current + 1 < lyrics.length) shown[(current + 1) % 2] = current + 1;

    final line = lyrics[current];
    final breakStart = current == 0 ? 0 : lyrics[current - 1].end;
    final left = line.start - ms;
    final dots = left > 0 && line.start - breakStart >= countdownAfterMs
        ? (left / 1000).ceil()
        : 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Smaller when the two places would not fit, as while the skip
        // button takes room below.
        final lineHeight = style.height ?? 1.3;
        final room = (constraints.maxHeight - _chrome) / 2;
        final size = min(
          style.fontSize ?? 28,
          max(minFont, room / (lineHeight * lines)),
        );
        final height = lineHeight * size * lines;
        Widget place(int? index, Alignment alignment) => SizedBox(
          height: height,
          child: Align(
            alignment: alignment,
            child: index == null
                ? null
                : _Place(
                    // Keyed by line, so each line keeps its own font size and
                    // fill state for as long as it is shown.
                    key: ValueKey(index),
                    line: lyrics[index],
                    waiting: index != current || ms < lyrics[index].start,
                    position: position,
                    sungColor: sungColor?.call(lyrics[index]),
                    style: style.copyWith(
                      fontSize: _fit(
                        lyrics[index].text,
                        constraints.maxWidth,
                        size,
                      ),
                    ),
                  ),
          ),
        );
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(height: 24, child: _Countdown(dots.clamp(0, 3))),
            const SizedBox(height: 8),
            place(shown[0], Alignment.bottomCenter),
            const SizedBox(height: 20),
            place(shown[1], Alignment.topCenter),
          ],
        );
      },
    );
  }

  /// The largest font, from [size] down to [minFont], that fits [text] in
  /// [lines] lines of [width].
  double _fit(String text, double width, double size) {
    final key = (text, width, size, style.fontWeight, style.height, lines);
    return _fits[key] ??= _measureFit(text, width, size);
  }

  /// Fitted font sizes: lyrics rebuild several times a second, and text
  /// layout is the costly part of it.
  static final _fits = _LruCache<Object, double>(64);

  double _measureFit(String text, double width, double size) {
    for (var font = size; font > minFont; font -= 2) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: style.copyWith(fontSize: font),
        ),
        maxLines: lines,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width);
      if (!painter.didExceedMaxLines) return font;
    }
    return minFont;
  }
}

class _Place extends StatelessWidget {
  const _Place({
    super.key,
    required this.line,
    required this.waiting,
    required this.position,
    required this.style,
    this.sungColor,
  });

  final TimedText line;
  final Color? sungColor;

  /// Not yet sung: dimmed.
  final bool waiting;
  final Duration Function() position;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: waiting ? 0.55 : 1),
      duration: const Duration(milliseconds: 200),
      // Always drawn the same way, so a line does not rewrap when it starts:
      // before its first syllable nothing is filled in yet.
      builder: (context, dim, _) => KaraokeLine(
        line: line,
        position: position,
        style: style,
        sungColor: sungColor,
        dim: dim,
      ),
    );
  }
}

/// Dots counting down the last seconds before singing resumes.
class _Countdown extends StatelessWidget {
  const _Countdown(this.dots);

  final int dots;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AnimatedOpacity(
      opacity: dots > 0 ? 1 : 0,
      duration: const Duration(milliseconds: 250),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var k = 0; k < 3; k++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              margin: const EdgeInsets.symmetric(horizontal: 6),
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: k < dots ? color : color.withValues(alpha: 0.15),
              ),
            ),
        ],
      ),
    );
  }
}

/// Where to jump to skip a long instrumental stretch: the intro, or a
/// break between verses (remixes often have long drops). Lands [lead] ms
/// before the next line, where the countdown dots show. Null unless at
/// [ms] no line is being sung, the break is at least [minGap] ms long and
/// over [minLeft] ms of it remain.
({int target, bool intro})? skipTarget(
  List<TimedText> lines,
  int ms, {
  int minGap = 10000,
  int lead = 3000,
  int minLeft = 6000,
}) {
  final next = lines.indexWhere((l) => l.start > ms);
  if (next < 0) return null;
  final breakStart = next == 0 ? 0 : lines[next - 1].end;
  if (ms < breakStart) return null;
  final start = lines[next].start;
  if (start - breakStart < minGap || start - ms < minLeft) return null;
  return (target: start - lead, intro: next == 0);
}

/// A small map that forgets the least recently used entries.
class _LruCache<K, V> {
  _LruCache(this.capacity);

  final int capacity;
  final _map = <K, V>{};

  V? operator [](K key) {
    final value = _map.remove(key);
    if (value != null) _map[key] = value;
    return value;
  }

  void operator []=(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    if (_map.length > capacity) _map.remove(_map.keys.first);
  }
}

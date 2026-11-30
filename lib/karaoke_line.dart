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
  });

  final TimedText line;
  final Duration Function() position;
  final TextStyle? style;

  @override
  State<KaraokeLine> createState() => _KaraokeLineState();
}

/// A syllable's fill lasts until the next one starts, but at most this long,
/// so a pause after a word does not stretch its fill.
const _maxFillMs = 900;

class _KaraokeLineState extends State<KaraokeLine>
    with SingleTickerProviderStateMixin {
  // Redraws only when the position moved, so a paused song costs nothing.
  late final Ticker _ticker = createTicker((_) {
    final ms = widget.position().inMilliseconds;
    if (mounted && ms != _shownMs) setState(() => _shownMs = ms);
  })..start();
  int _shownMs = -1;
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
                sung: scheme.primary,
                waiting: scheme.onSurface,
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
  });

  final List<TimedText> lyrics;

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
        final size = style.fontSize ?? 28;
        final height = (style.height ?? 1.3) * size * lines;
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
  });

  final TimedText line;

  /// Not yet sung: dimmed.
  final bool waiting;
  final Duration Function() position;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: waiting ? 0.55 : 1,
      duration: const Duration(milliseconds: 200),
      // Always drawn the same way, so a line does not rewrap when it starts:
      // before its first syllable nothing is filled in yet.
      child: KaraokeLine(line: line, position: position, style: style),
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

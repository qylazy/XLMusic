import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'motion.dart';
import 'playback.dart';

/// A single active line. Both layers shape the entire string so a sweep never
/// changes kerning, grapheme positions, line wrapping, or the row's height.
class WordLyricText extends StatefulWidget {
  const WordLyricText({
    required this.line,
    required this.deck,
    required this.highlight,
    this.offsetMs = 0,
    required this.baseColor,
    super.key,
  });

  final LyricLine line;
  final Deck deck;
  final Color highlight;
  final int offsetMs;
  final Color baseColor;

  @override
  State<WordLyricText> createState() => _WordLyricTextState();
}

class _WordLyricTextState extends State<WordLyricText>
    with SingleTickerProviderStateMixin {
  final _paragraph = GlobalKey();
  late final _clock = AnimationController.unbounded(vsync: this);
  bool _reduced = false;

  void _listen(Deck deck) {
    deck.addListener(_anchor);
    deck.position.addListener(_anchor);
  }

  void _unlisten(Deck deck) {
    deck.position.removeListener(_anchor);
    deck.removeListener(_anchor);
  }

  @override
  void initState() {
    super.initState();
    _listen(widget.deck);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _anchor();
  }

  @override
  void didUpdateWidget(WordLyricText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deck != widget.deck) {
      _unlisten(oldWidget.deck);
      _listen(widget.deck);
    }
    if (oldWidget.deck != widget.deck ||
        oldWidget.line != widget.line ||
        oldWidget.offsetMs != widget.offsetMs) {
      _anchor();
    }
  }

  // The player owns the clock. Interpolate only up to the next short horizon,
  // so buffering or a missing native event can never start a free-running timer.
  void _anchor() {
    final words = widget.line.words;
    if (words.isEmpty) return;
    final ms =
        widget.deck.position.value.inMicroseconds / 1000 - widget.offsetMs;
    final playing = widget.deck.playing && !_reduced;
    final delta = ms - _clock.value;
    if (!playing || !_clock.isAnimating || delta.abs() > 48) {
      _clock.value = ms;
    } else {
      // Dampen the small timestamp jitter between native playback events.
      _clock.value += delta * .2;
    }
    if (!playing) return;
    final end = math.min(ms + 240, words.last.endMs.toDouble());
    if (end <= _clock.value || end < words.first.startMs) return;
    _clock.animateTo(
      end,
      duration: Duration(microseconds: ((end - _clock.value) * 1000).round()),
    );
  }

  @override
  void dispose() {
    _unlisten(widget.deck);
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final style = DefaultTextStyle.of(context).style;
    if (line.words.isEmpty) return Text(line.text);
    return RepaintBoundary(
      child: Stack(
        alignment: AlignmentDirectional.topStart,
        children: [
          Text(line.text, style: style.copyWith(color: widget.baseColor)),
          Positioned.fill(
            child: ExcludeSemantics(
              child: ClipPath(
                clipper: _SungClip(_paragraph, line.words, _clock, _reduced),
                child: RichText(
                  key: _paragraph,
                  textScaler: MediaQuery.textScalerOf(context),
                  locale: Localizations.maybeLocaleOf(context),
                  text: TextSpan(
                    text: line.text,
                    style: style.copyWith(
                      color: widget.highlight,
                      fontWeight: MediaQuery.boldTextOf(context)
                          ? FontWeight.bold
                          : style.fontWeight,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Use real glyph boxes, not text-length ratios. A word split across visual
/// rows advances through those boxes in reading order, including RTL runs.
class _SungClip extends CustomClipper<Path> {
  _SungClip(this.paragraph, this.words, this.clock, this.reduced)
    : super(reclip: clock);

  final GlobalKey paragraph;
  final List<LyricWord> words;
  final Animation<double> clock;
  final bool reduced;
  Size? _size;
  List<List<ui.TextBox>>? _boxes;

  @override
  Path getClip(Size size) {
    final path = Path();
    final render = paragraph.currentContext?.findRenderObject();
    if (render is! RenderParagraph || !render.hasSize) return path;
    if (_boxes == null || _size != size) {
      _size = size;
      var offset = 0;
      _boxes = [
        for (final word in words)
          render.getBoxesForSelection(
            TextSelection(
              baseOffset: offset,
              extentOffset: offset += word.text.length,
            ),
          ),
      ];
    }
    final now = clock.value;
    for (final (index, word) in words.indexed) {
      if (now < word.startMs) break;
      final boxes = _boxes![index];
      final progress = reduced || now >= word.endMs
          ? 1.0
          : (now - word.startMs) / (word.endMs - word.startMs);
      var remaining =
          progress *
          boxes.fold<double>(0, (sum, box) => sum + box.right - box.left);
      for (final box in boxes) {
        if (remaining <= 0) break;
        final width = math.min(remaining, box.right - box.left);
        final left = box.direction == TextDirection.rtl
            ? box.right - width
            : box.left;
        path.addRect(Rect.fromLTRB(left, box.top, left + width, box.bottom));
        remaining -= width;
      }
    }
    return path;
  }

  // A rebuilt clipper may have new font metrics during the row transition.
  // Position updates only invalidate the clip, never layout or the widget tree.
  @override
  bool shouldReclip(_SungClip oldClipper) => true;
}

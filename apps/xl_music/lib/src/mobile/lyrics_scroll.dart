import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/widgets.dart';

typedef PlayerPull = ({
  GestureDragUpdateCallback update,
  GestureDragEndCallback end,
  GestureDragCancelCallback cancel,
});

/// A lyric swipe belongs to the list unless it starts at the very top and
/// moves down. Choose once, so a fast scroll back to line one can't also
/// dismiss the player, and a pull can't move both the text and its page.
class LyricsScrollController extends ScrollController {
  LyricsScrollController(this.pull);
  final PlayerPull? Function() pull;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _LyricsPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    pull: pull,
  );
}

class _LyricsPosition extends ScrollPositionWithSingleContext {
  _LyricsPosition({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required this.pull,
  });

  final PlayerPull? Function() pull;

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    final handle = pixels <= minScrollExtent ? pull() : null;
    if (handle == null) return super.drag(details, dragCancelCallback);
    final gesture = _TopDrag(handle);
    gesture.scroll = super.drag(details, () {
      // A new scroll activity can supersede the drag before pointer up.
      gesture.interrupt();
      dragCancelCallback();
    });
    return gesture;
  }
}

class _TopDrag implements Drag {
  _TopDrag(this.handle);
  final PlayerPull handle;
  late final Drag scroll;
  bool? _pulling;

  @override
  void update(DragUpdateDetails details) {
    final dy = details.delta.dy;
    if (dy == 0) return;
    if (_pulling ??= dy > 0) {
      handle.update(details);
    } else {
      scroll.update(details);
    }
  }

  @override
  void end(DragEndDetails details) {
    if (_pulling == true) {
      _pulling = false;
      scroll.cancel();
      handle.end(details);
    } else {
      scroll.end(details);
    }
  }

  void interrupt() {
    if (_pulling != true) return;
    _pulling = false;
    handle.cancel();
  }

  @override
  void cancel() {
    interrupt();
    scroll.cancel();
  }
}

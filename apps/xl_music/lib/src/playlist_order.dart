import 'package:material_ui/material_ui.dart';

import 'design.dart';

/// A view owns the current ordering and persists moves by item identity.
class PlaylistOrder {
  const PlaylistOrder(this.group, this.ids, this.move);

  final String group;
  final List<String> ids;
  final void Function(String from, String to) move;

  List<T> apply<T>(Iterable<T> items, String Function(T) idOf) {
    final result = items.toList();
    if (ids.isEmpty) return result;
    final ranks = {for (final (i, id) in ids.indexed) id: i};
    final indexed = result.indexed.toList();
    int rank((int, T) item) => ranks[idOf(item.$2)] ?? ids.length + item.$1;
    indexed.sort((a, b) {
      final order = rank(a).compareTo(rank(b));
      return order == 0 ? a.$1.compareTo(b.$1) : order;
    });
    return [for (final (_, item) in indexed) item];
  }

  Widget tile(String id, String label, Widget child) => _PlaylistDragTile(
    key: ValueKey((group, id)),
    group: group,
    id: id,
    label: label,
    move: move,
    child: child,
  );
}

class _PlaylistDragTile extends StatefulWidget {
  const _PlaylistDragTile({
    required this.group,
    required this.id,
    required this.label,
    required this.move,
    required this.child,
    super.key,
  });

  final String group;
  final String id;
  final String label;
  final void Function(String, String) move;
  final Widget child;

  @override
  State<_PlaylistDragTile> createState() => _PlaylistDragTileState();
}

class _PlaylistDragTileState extends State<_PlaylistDragTile>
    with AutomaticKeepAliveClientMixin {
  EdgeDraggingAutoScroller? _scroll;
  bool _dragging = false;

  @override
  bool get wantKeepAlive => _dragging;

  void _start() {
    _dragging = true;
    updateKeepAlive();
    if (Scrollable.maybeOf(context) case final scrollable?) {
      _scroll = EdgeDraggingAutoScroller(scrollable, velocityScalar: 8);
    }
  }

  void _stop() {
    _scroll?.stopAutoScroll();
    _scroll = null;
    _dragging = false;
    updateKeepAlive();
  }

  @override
  void dispose() {
    _scroll?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = context.palette;
    final token = (widget.group, widget.id);
    return DragTarget<(String, String)>(
      onWillAcceptWithDetails: (details) =>
          details.data.$1 == widget.group && details.data.$2 != widget.id,
      onAcceptWithDetails: (details) => widget.move(details.data.$2, widget.id),
      builder: (context, candidates, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: candidates.isEmpty
              ? null
              : Border.all(color: p.accent, width: 2),
        ),
        child: LongPressDraggable<(String, String)>(
          data: token,
          maxSimultaneousDrags: 1,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          onDragStarted: _start,
          onDragUpdate: (details) => _scroll?.startAutoScrollIfNecessary(
            Rect.fromCenter(
              center: details.globalPosition,
              width: 36,
              height: 36,
            ),
          ),
          onDragEnd: (_) => _stop(),
          feedback: Material(
            color: p.panel,
            elevation: 4,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 230),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.ink),
                ),
              ),
            ),
          ),
          childWhenDragging: IgnorePointer(
            child: Opacity(opacity: .35, child: widget.child),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

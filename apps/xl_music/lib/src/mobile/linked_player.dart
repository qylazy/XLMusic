import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../accounts.dart';

/// Lifetime of the media-session listener is bounded by the visible, connected
/// account card. Android additionally detaches it while the app is backgrounded.
class MobilePlayerUpdates extends StatefulWidget {
  const MobilePlayerUpdates({
    super.key,
    required this.controller,
    required this.state,
    required this.mediaAccess,
    required this.child,
  });

  final AccountController controller;
  final AccountState state;
  final bool? mediaAccess;
  final Widget child;

  @override
  State<MobilePlayerUpdates> createState() => _MobilePlayerUpdatesState();
}

class _MobilePlayerUpdatesState extends State<MobilePlayerUpdates> {
  static const _events = EventChannel(
    'com.xinglanzhenke.xlmusic/linked-player',
  );
  StreamSubscription<dynamic>? _subscription;
  AccountPlatform? _listening;
  bool _current = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didUpdateWidget(MobilePlayerUpdates oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) _stop();
    _sync();
  }

  void _sync() {
    final state = widget.state;
    final target =
        _current &&
            widget.mediaAccess == true &&
            state.desktop &&
            state.installed &&
            state.enabled &&
            !state.busy
        ? state.platform
        : null;
    if (target == _listening) return;
    _stop();
    if (target == null) return;
    _listening = target;
    _subscription = _events.receiveBroadcastStream(target.name).listen(
      (value) {
        if (mounted && target == _listening) {
          widget.controller.updateLinkedPlayer(target, value);
        }
      },
      // Explicit refresh and transport controls stay usable when an OEM
      // does not deliver MediaSession updates.
      onError: (Object _) {},
    );
  }

  void _stop() {
    _listening = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

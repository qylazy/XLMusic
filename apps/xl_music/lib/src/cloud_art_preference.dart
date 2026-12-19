import 'package:material_ui/material_ui.dart';

/// One setting for collection rows, the player, the queue and lyrics artwork.
class CloudArtPreference extends InheritedWidget {
  const CloudArtPreference({
    required this.enabled,
    required super.child,
    super.key,
  });

  final bool enabled;

  static bool enabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<CloudArtPreference>()
          ?.enabled ??
      true;

  @override
  bool updateShouldNotify(CloudArtPreference oldWidget) =>
      enabled != oldWidget.enabled;
}

import 'package:material_ui/material_ui.dart';

/// Spatial movement stops when the system requests reduced motion.
abstract final class Motion {
  static const release = Duration(milliseconds: 120);
  static const fast = Duration(milliseconds: 140);
  static const press = Duration(milliseconds: 160);
  static const menu = Duration(milliseconds: 180);
  static const normal = Duration(milliseconds: 220);
  static const smooth = Duration(milliseconds: 340);
  static const ambient = Duration(milliseconds: 460);
  // Full window sheets and long-distance list moves need more travel time.
  static const surface = Duration(milliseconds: 380);
  static const Curve surfaceCurve = Cubic(.32, .72, 0, 1);

  static const Curve easeOut = Cubic(.23, 1, .32, 1);
  static const Curve snappy = Curves.easeOutQuart;

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration duration(BuildContext context, Duration base) =>
      reduced(context) ? Duration.zero : base;
}

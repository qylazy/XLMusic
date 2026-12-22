import 'package:material_ui/material_ui.dart';

/// Spatial movement stops when the system requests reduced motion.
abstract final class Motion {
  static const release = Duration(milliseconds: 120);
  static const fast = Duration(milliseconds: 140);
  static const press = Duration(milliseconds: 160);
  static const menu = Duration(milliseconds: 190);
  static const normal = Duration(milliseconds: 240);
  static const page = Duration(milliseconds: 280);
  static const smooth = Duration(milliseconds: 360);
  static const celebration = Duration(milliseconds: 400);
  static const ambient = Duration(milliseconds: 480);
  // Full window sheets and long-distance list moves need more travel time.
  static const surface = Duration(milliseconds: 400);
  static const Curve surfaceCurve = Cubic(.26, .84, .18, 1);

  static const Curve easeOut = Cubic(.23, 1, .32, 1);
  static const Curve emphasized = Cubic(.20, 1, .32, 1);
  static const Curve spring = Cubic(.18, 1.22, .32, 1);
  static const Curve springSoft = Cubic(.22, 1.10, .34, 1);
  static const Curve snappy = Curves.easeOutQuart;

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration duration(BuildContext context, Duration base) =>
      reduced(context) ? Duration.zero : base;
}

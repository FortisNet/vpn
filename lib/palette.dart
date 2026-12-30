import 'package:material_ui/material_ui.dart';

abstract final class Palette {
  static const background = Color(0xff0d151d);
  static const sidebar = Color(0xff111d27);
  static const protectedBar = Color(0xff195444);
  static const map = Color(0xff0b1721);
  static const surface = Color(0xff162631);
  static const rowHover = Color(0xff30414d);
  static const selectedNode = Color(0xff20434b);
  static const line = Color(0xff273b48);
  static const text = Color(0xffedf6f8);
  static const secondary = Color(0xffa0b7c4);
  static const accent = Color(0xff81ebdf);
  static const darkInk = Color(0xff082621);
  static const muted = Color(0xffe6bf88);
}

/// Use one leading margin so adjacent cards do not double the gap.
abstract final class AppTheme {
  // Keep Material's built-in grip and our compact footer grip identical.
  static const gripSize = Size(32, 3);
  static final gripColor = Palette.secondary.withValues(alpha: .6);
  static final sheets = BottomSheetThemeData(
    dragHandleColor: gripColor,
    dragHandleSize: gripSize,
  );

  static const cards = CardThemeData(margin: EdgeInsets.only(top: 12));

  static EdgeInsetsGeometry cardMargin(BuildContext context) =>
      CardTheme.of(context).margin ?? cards.margin!;

  static double cardGap(BuildContext context) => cardMargin(context).vertical;
}

import 'package:flutter/material.dart';

/// MANHUNT's look, shared with Oddball (Alrayyan's party-game app): a warm
/// cream page, white cards with line-art edges, deep-navy ink instead of
/// black, and colour kept for buttons, markers and accents. Flat colour and
/// solid button lips, no glow or gradients.
abstract final class NexusTheme {
  /// The single source of truth for the app's display name — never
  /// hardcode "MANHUNT" directly in a widget.
  static const appName = 'MANHUNT';

  static const background = Color(0xFFFFF6E9); // cream page
  static const surface = Color(0xFFFFFFFF); // cards, sheets
  static const surfaceRaised = Color(0xFFFBEBD3); // chips, unselected pills
  static const hairline = Color(0xFFEADCC6);

  /// Solid lip under secondary (white) buttons.
  static const pocket = Color(0xFFF3DFC2);

  /// Bright logo red-orange: big filled buttons and the logo only. Too light
  /// for small text on cream (2.9:1), so text and icons use [accent].
  static const brand = Color(0xFFFF5A36);

  /// Readable red-orange: 4.8:1 on cream, 5.2:1 under white text. Also the
  /// lip under [brand] buttons.
  static const accent = Color(0xFFC9381A);
  static const onAccent = Color(0xFFFFFFFF);

  static const textPrimary = Color(0xFF1E2140); // ink: text and outlines
  static const dimText = Color(0xFF6B6D84); // 4.7:1 on cream

  /// One hostile, one safe, one caution and one restricted colour, used
  /// everywhere instead of ad hoc literals so each meaning keeps its hue.
  static const danger = Color(0xFFC8262B);
  static const restricted = Color(0xFF5B8DEF);
  static const task = Color(0xFFFFB020); // sunflower: task zones, fills only
  static const taskRed = Color(0xFFE5484D); // red task: seekers see it
  static const taskGreen = Color(0xFF30A46C); // green task: hiders only
  static const success = Color(0xFF1B7F4C);
  static const warning = Color(0xFF9A5B00); // 5:1 on cream

  /// Map markers: distinct from the seeker's [danger] red at a glance.
  static const you = Color(0xFF4CB8F5); // sky
  static const hider = Color(0xFF7A58EA); // grape

  /// One colour per mode (Oddball's "every game owns a colour"). Grape
  /// takes white text; the light ones take ink.
  static const modeHideSeek = hider;
  static const modeInfected = Color(0xFF8BD650); // lime
  static const modeZombie = Color(0xFF2BC4A4); // mint

  /// HUD cards floating over the map.
  static final glassSurface = surface.withValues(alpha: 0.94);

  static const cardRadius = 24.0;
  static const buttonRadius = 18.0;
  static const spacingSm = 8.0;
  static const spacingMd = 16.0;
  static const spacingLg = 24.0;

  /// Page padding for every scrolling form/list screen, so content lines up
  /// across Create, Join, Lobby, Choose name and Results.
  static const pagePadding = EdgeInsets.fromLTRB(
    spacingLg,
    spacingMd,
    spacingLg,
    32,
  );

  /// Bricolage Grotesque (SIL OFL, bundled), one family for everything.
  static const fontDisplay = 'Bricolage';
  static const fontBody = 'Bricolage';

  /// Tabular figures for timers, distances and join codes, so digits don't
  /// shift as they count.
  static const readout = TextStyle(
    fontFamily: fontDisplay,
    fontWeight: FontWeight.w800,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const _buttonText = TextStyle(
    fontFamily: fontDisplay,
    fontSize: 18,
    fontWeight: FontWeight.w800,
  );

  /// Chunky button shape: a solid darker lip along the bottom, dropped when
  /// disabled so a disabled button reads flat.
  static WidgetStateProperty<OutlinedBorder> _chunky(
    Color lip, {
    BorderSide side = BorderSide.none,
  }) {
    return WidgetStateProperty.resolveWith(
      (states) => ChunkyBorder(
        lip: states.contains(WidgetState.disabled) ? null : lip,
        side: side,
      ),
    );
  }

  static ThemeData get light {
    final scheme = const ColorScheme.light().copyWith(
      primary: accent,
      onPrimary: onAccent,
      secondary: hider,
      surface: surface,
      onSurface: textPrimary,
      error: danger,
    );

    const cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(cardRadius)),
      side: BorderSide(color: hairline, width: 1.5),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      fontFamily: fontBody,
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: textPrimary,
        ),
      ),
      textTheme: const TextTheme(
        displaySmall: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 36,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
          height: 1.05,
          color: textPrimary,
        ),
        headlineSmall: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 28,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
          height: 1.1,
          color: textPrimary,
        ),
        titleLarge: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: textPrimary,
        ),
        titleMedium: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: textPrimary,
        ),
        titleSmall: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: textPrimary,
        ),
        labelLarge: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: textPrimary,
        ),
        labelMedium: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: dimText,
        ),
        labelSmall: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1,
          color: dimText,
        ),
        bodyLarge: TextStyle(
          fontFamily: fontBody,
          fontSize: 17,
          height: 1.4,
          color: textPrimary,
        ),
        bodyMedium: TextStyle(
          fontFamily: fontBody,
          fontSize: 15,
          height: 1.45,
          color: textPrimary,
        ),
        bodySmall: TextStyle(
          fontFamily: fontBody,
          fontSize: 13,
          height: 1.4,
          color: dimText,
        ),
      ),
      cardTheme: const CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: cardShape,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: surfaceRaised,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
          borderSide: BorderSide(color: accent, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
          borderSide: BorderSide(color: danger, width: 2),
        ),
        labelStyle: TextStyle(color: dimText),
        hintStyle: TextStyle(color: dimText),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.fromHeight(60)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.fromLTRB(22, 14, 22, 18),
          ),
          elevation: const WidgetStatePropertyAll(0),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? surfaceRaised : brand,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? dimText : onAccent,
          ),
          iconColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? dimText : onAccent,
          ),
          textStyle: const WidgetStatePropertyAll(_buttonText),
          shape: _chunky(accent),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.fromHeight(56)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.fromLTRB(20, 12, 20, 16),
          ),
          backgroundColor: const WidgetStatePropertyAll(surface),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? dimText : textPrimary,
          ),
          iconColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? dimText : textPrimary,
          ),
          textStyle: const WidgetStatePropertyAll(_buttonText),
          side: const WidgetStatePropertyAll(BorderSide.none),
          shape: _chunky(
            pocket,
            side: const BorderSide(color: hairline, width: 1.5),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(
            fontFamily: fontDisplay,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(cardRadius)),
        ),
        titleTextStyle: TextStyle(
          fontFamily: fontDisplay,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontFamily: fontBody,
          fontSize: 15,
          height: 1.45,
          color: textPrimary,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: background,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(cardRadius)),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: textPrimary,
        contentTextStyle: TextStyle(
          fontFamily: fontBody,
          fontSize: 15,
          color: surface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: surface,
        foregroundColor: textPrimary,
        elevation: 2,
        shape: CircleBorder(side: BorderSide(color: hairline, width: 1.5)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? surface : dimText,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? brand : surfaceRaised,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : textPrimary,
        ),
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: brand,
        thumbColor: brand,
        inactiveTrackColor: surfaceRaised,
      ),
      chipTheme: const ChipThemeData(
        backgroundColor: surfaceRaised,
        selectedColor: brand,
        side: BorderSide.none,
        labelStyle: TextStyle(
          fontFamily: fontBody,
          fontWeight: FontWeight.w600,
          color: textPrimary,
        ),
        shape: StadiumBorder(),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: surfaceRaised,
          foregroundColor: textPrimary,
          selectedBackgroundColor: brand,
          selectedForegroundColor: onAccent,
          side: BorderSide.none,
          textStyle: const TextStyle(
            fontFamily: fontDisplay,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? accent : dimText,
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: brand),
      dividerColor: hairline,
    );
  }
}

/// Rounded button outline with a solid lip painted inside its bottom edge,
/// like Oddball's chunky buttons, so the theme gives every button the look
/// without a custom widget.
class ChunkyBorder extends OutlinedBorder {
  const ChunkyBorder({
    this.lip,
    super.side,
    this.radius = NexusTheme.buttonRadius,
    this.lipHeight = 4,
  });

  final Color? lip;
  final double radius;
  final double lipHeight;

  RRect _rrect(Rect rect) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  ChunkyBorder copyWith({BorderSide? side}) => ChunkyBorder(
    lip: lip,
    side: side ?? this.side,
    radius: radius,
    lipHeight: lipHeight,
  );

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect).deflate(side.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final shape = _rrect(rect);
    final lip = this.lip;
    if (lip != null) {
      canvas.save();
      canvas.clipRRect(shape);
      canvas.drawRect(
        Rect.fromLTRB(
          rect.left,
          rect.bottom - lipHeight,
          rect.right,
          rect.bottom,
        ),
        Paint()..color = lip,
      );
      canvas.restore();
    }
    if (side.style != BorderStyle.none && side.width > 0) {
      canvas.drawRRect(shape.deflate(side.width / 2), side.toPaint());
    }
  }

  @override
  ShapeBorder scale(double t) => ChunkyBorder(
    lip: lip,
    side: side.scale(t),
    radius: radius * t,
    lipHeight: lipHeight * t,
  );
}

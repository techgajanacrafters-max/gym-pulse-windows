import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'theme.dart';

/// Holds the active gym's custom logo bytes (if configured in Gym Profile).
/// Updated when opening/switching a gym, syncing from cloud, or saving Gym Profile.
final ValueNotifier<Uint8List?> customGymLogoBytes = ValueNotifier<Uint8List?>(
  null,
);

void setCustomGymLogoBase64(String? rawBase64) {
  final clean = (rawBase64 ?? '').trim();
  if (clean.isEmpty) {
    customGymLogoBytes.value = null;
    return;
  }
  try {
    customGymLogoBytes.value = base64Decode(clean);
  } catch (_) {
    customGymLogoBytes.value = null;
  }
}

void setCustomGymLogoBytes(Uint8List? bytes) {
  customGymLogoBytes.value = bytes == null || bytes.isEmpty
      ? null
      : Uint8List.fromList(bytes);
}

/// GymPulse brand mark, or the active gym's custom uploaded logo when set.
class GymPulseLogo extends StatelessWidget {
  const GymPulseLogo({
    this.width = 44,
    this.height = 36,
    this.semanticLabel = 'GymPulse logo',
    super.key,
  });

  final double width;
  final double height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Uint8List?>(
    valueListenable: customGymLogoBytes,
    builder: (context, bytes, _) {
      if (bytes != null && bytes.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            bytes,
            width: width,
            height: height,
            fit: BoxFit.contain,
            semanticLabel: semanticLabel,
          ),
        );
      }
      return Image.asset(
        'assets/images/gympulse_logo.png',
        width: width,
        height: height,
        fit: BoxFit.contain,
        semanticLabel: semanticLabel,
        errorBuilder: (_, __, ___) => CustomPaint(
          size: Size(width, height),
          painter: const _GymPulseLogoPainter(),
        ),
      );
    },
  );
}

class GymPulseHeaderBrand extends StatelessWidget {
  const GymPulseHeaderBrand({
    this.logoSize = 38,
    this.titleSize = 22,
    this.subtitleSize = 10,
    super.key,
  });

  final double logoSize;
  final double titleSize;
  final double subtitleSize;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GymPulseLogo(width: logoSize, height: logoSize),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'GymPulse',
              style: TextStyle(
                color: dark ? const Color(0xFF3872ED) : const Color(0xFF0F2B66),
                fontSize: titleSize,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.5,
              ),
            ),
            Text(
              'Management Suite',
              style: TextStyle(
                fontSize: subtitleSize,
                fontWeight: FontWeight.w700,
                color: dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GymPulseLogoPainter extends CustomPainter {
  const _GymPulseLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final bgPaint = Paint()
      ..color = const Color(0xFF0F2B66)
      ..style = PaintingStyle.fill;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, w, h),
      Radius.circular(w * 0.26),
    );
    canvas.drawRRect(rrect, bgPaint);

    final cy = h * 0.5;

    final barPaint = Paint()
      ..color = const Color(0xFF0D9488)
      ..strokeWidth = w * 0.09
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(w * 0.26, h * 0.74),
      Offset(w * 0.74, h * 0.26),
      barPaint,
    );

    final platePaint = Paint()
      ..color = const Color(0xFF0F766E)
      ..style = PaintingStyle.fill;

    canvas.save();
    canvas.translate(w * 0.74, h * 0.26);
    canvas.rotate(-0.785);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w * 0.14, height: h * 0.32),
        Radius.circular(w * 0.04),
      ),
      platePaint,
    );
    canvas.restore();

    canvas.save();
    canvas.translate(w * 0.26, h * 0.74);
    canvas.rotate(-0.785);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w * 0.14, height: h * 0.32),
        Radius.circular(w * 0.04),
      ),
      platePaint,
    );
    canvas.restore();

    final pulsePaint = Paint()
      ..color = const Color(0xFFF97316)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.08
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final pulsePath = Path();
    pulsePath.moveTo(w * 0.06, cy);
    pulsePath.lineTo(w * 0.30, cy);
    pulsePath.lineTo(w * 0.40, cy - h * 0.28);
    pulsePath.lineTo(w * 0.50, cy + h * 0.30);
    pulsePath.lineTo(w * 0.60, cy - h * 0.18);
    pulsePath.lineTo(w * 0.70, cy + h * 0.12);
    pulsePath.lineTo(w * 0.94, cy);

    canvas.drawPath(pulsePath, pulsePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class PoweredByTechGajana extends StatelessWidget {
  const PoweredByTechGajana({super.key, this.logoSize = 30, this.textColor});

  final double logoSize;
  final Color? textColor;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Builder(
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Image.asset(
            isDark
                ? 'assets/images/techgajana_logo_dark.png'
                : 'assets/images/techgajana_logo_light.png',
            width: logoSize,
            height: logoSize,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.bolt_rounded, size: logoSize, color: gymAccent),
          );
        },
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          'Powered by TechGajana Private Limited',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: textColor,
          ),
        ),
      ),
    ],
  );
}

/// Transparent, centered loading animation with a mini rotating/pulsing
/// dumbbell and a subtle heartbeat pulse wave aura.
class GymPulseLoader extends StatefulWidget {
  const GymPulseLoader({
    this.label = 'Getting your gym ready',
    this.size = 44,
    super.key,
  });

  final String? label;
  final double size;

  @override
  State<GymPulseLoader> createState() => _GymPulseLoaderState();
}

class _GymPulseLoaderState extends State<GymPulseLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: Semantics(
        label: widget.label ?? 'GymPulse is loading',
        liveRegion: true,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            final phase = t * math.pi * 2;
            final floatOffset = reduceMotion ? 0.0 : math.sin(phase) * 2.5;
            final pulseScale = reduceMotion
                ? 1.0
                : (1.0 + 0.06 * math.sin(phase));

            return Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    // Concentric expanding pulse wave effect matching GymPulse brand
                    if (!reduceMotion)
                      CustomPaint(
                        size: Size.square(widget.size * 2.1),
                        painter: _PulseWavePainter(
                          progress: t,
                          color: gymAccent,
                          isDark: isDark,
                        ),
                      ),
                    // Mini rotating and floating dumbbell
                    Transform.translate(
                      offset: Offset(0, floatOffset),
                      child: Transform.scale(
                        scale: pulseScale,
                        child: Transform.rotate(
                          angle: reduceMotion ? 0 : phase,
                          child: CustomPaint(
                            size: Size.square(widget.size),
                            painter: _DumbbellPainter(
                              shadow: colorScheme.shadow,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'GYMPULSE',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: gymAccent,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.5,
                    fontSize: 13,
                  ),
                ),
                if (widget.label != null) ...[
                  const SizedBox(height: 6),
                  Opacity(
                    opacity: reduceMotion
                        ? 0.85
                        : 0.72 + 0.28 * math.sin(phase).abs(),
                    child: Text(
                      widget.label!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Gentle expanding heartbeat ripple ring around the mini dumbbell
class _PulseWavePainter extends CustomPainter {
  const _PulseWavePainter({
    required this.progress,
    required this.color,
    required this.isDark,
  });

  final double progress;
  final Color color;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;

    for (var i = 0; i < 2; i++) {
      final p = (progress + i * 0.5) % 1.0;
      final radius = 18.0 + (maxRadius - 18.0) * p;
      final opacity = (1.0 - p).clamp(0.0, 1.0) * (isDark ? 0.35 : 0.22);

      final paint = Paint()
        ..color = color.withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * (1.0 - p * 0.5);

      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PulseWavePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _DumbbellPainter extends CustomPainter {
  const _DumbbellPainter({required this.shadow});

  final Color shadow;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 120;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);

    final silhouette = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(-38, -5, 38, 5),
          const Radius.circular(4),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(-62, -21, -42, 21),
          const Radius.circular(6),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(-53, -25, -43, 25),
          const Radius.circular(4),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(42, -21, 62, 21),
          const Radius.circular(6),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(43, -25, 53, 25),
          const Radius.circular(4),
        ),
      );
    canvas.drawPath(
      silhouette,
      Paint()
        ..color = shadow.withValues(alpha: .24)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );

    _drawPlate(canvas, const Rect.fromLTRB(-63, -22, -49, 22), left: true);
    _drawPlate(canvas, const Rect.fromLTRB(-51, -25, -42, 25), left: true);

    final shaft = RRect.fromRectAndRadius(
      const Rect.fromLTRB(-42, -5, 42, 5),
      const Radius.circular(5),
    );
    canvas.drawRRect(shaft, Paint()..color = const Color(0xFF4B4651));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(-38, -1.8, 38, -.7),
        const Radius.circular(1),
      ),
      Paint()..color = Colors.white.withValues(alpha: .43),
    );

    _drawPlate(canvas, const Rect.fromLTRB(49, -22, 63, 22), left: false);
    _drawPlate(canvas, const Rect.fromLTRB(42, -25, 51, 25), left: false);

    // Vibrant athletic collars give the mark an energetic GymPulse accent.
    for (final x in [-42.0, 38.0]) {
      final collar = RRect.fromRectAndRadius(
        Rect.fromLTRB(x, -7, x + 4, 7),
        const Radius.circular(2),
      );
      canvas.drawRRect(collar, Paint()..color = gymSky);
      canvas.drawRRect(
        collar,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8
          ..color = Colors.white.withValues(alpha: .5),
      );
    }
    canvas.restore();
  }

  void _drawPlate(Canvas canvas, Rect rect, {required bool left}) {
    final plate = RRect.fromRectAndRadius(rect, const Radius.circular(5));
    canvas.drawRRect(plate, Paint()..color = const Color(0xFF343039));
    canvas.drawRRect(
      plate,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = gymAccent.withValues(alpha: .7),
    );
    final highlight = Rect.fromLTRB(
      left ? rect.left + 2 : rect.left + 3,
      rect.top + 4,
      left ? rect.left + 3 : rect.left + 4,
      rect.bottom - 4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(highlight, const Radius.circular(1)),
      Paint()..color = Colors.white.withValues(alpha: .45),
    );
  }

  @override
  bool shouldRepaint(covariant _DumbbellPainter oldDelegate) =>
      oldDelegate.shadow != shadow;
}

/// Centralized background image widget for all GymPulse pages.
/// Stores and manages the theme-aware background image in one place
/// to maximize reusability, reduce app binary size, and optimize memory usage.
class GymPulsePageBackground extends StatelessWidget {
  const GymPulsePageBackground({super.key, this.dimOverlay = true});

  final bool dimOverlay;

  static const String lightAsset = 'assets/images/members_background.jpg';
  static const String darkAsset = 'assets/images/dark_members_background.jpg';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            isDark ? darkAsset : lightAsset,
            fit: BoxFit.cover,
            alignment: Alignment.center,
            errorBuilder: (_, __, ___) => DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
              ),
            ),
          ),
          if (dimOverlay)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          const Color(0x99070D18),
                          const Color(0x660B1425),
                          const Color(0xCC070D18),
                        ]
                      : [
                          Colors.white.withValues(alpha: .75),
                          Colors.white.withValues(alpha: .40),
                          Colors.white.withValues(alpha: .85),
                        ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'dart:math' as math;
import 'package:flutter/material.dart';

// From Uiverse.io by Gidarx - https://uiverse.io/Gidarx/silly-insect-64
// MIT License, Copyright (c) Gidarx (Gidarx)
class VaultToggleSwitch extends StatefulWidget {
  const VaultToggleSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  State<VaultToggleSwitch> createState() => _VaultToggleSwitchState();
}

class _VaultToggleSwitchState extends State<VaultToggleSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
      value: widget.value ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant VaultToggleSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      if (widget.value) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const double trackW = 84;
    const double trackH = 36;
    const double thumbSize = 30;
    const double travel = trackW - thumbSize - 6;

    return GestureDetector(
      onTap: widget.onChanged == null
          ? null
          : () => widget.onChanged!(!widget.value),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = Curves.easeOutBack
              .transform(_controller.value)
              .clamp(0.0, 1.0);
          final colorT = _controller.value;
          final activeColor = Color.lerp(
            const Color(0xFFF59E0B),
            const Color(0xFF10B981),
            colorT,
          )!;

          return Container(
            width: trackW,
            height: trackH,
            decoration: BoxDecoration(
              color: const Color(0xFF1E2124),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFF111315), width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Positioned.fill(
                    child: Container(
                      decoration: const BoxDecoration(color: Color(0xFF111315)),
                      child: CustomPaint(
                        painter: _VaultCircuitPainter(progress: colorT),
                      ),
                    ),
                  ),
                  // OFF label (right)
                  Positioned(
                    right: 12,
                    child: Opacity(
                      opacity: (1 - colorT * 1.4).clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, -colorT * 8),
                        child: const Text(
                          'OFF',
                          style: TextStyle(
                            color: Color(0xFFF59E0B),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // ON label (left)
                  Positioned(
                    left: 14,
                    child: Opacity(
                      opacity: ((colorT - 0.3) * 1.4).clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, (1 - colorT) * 8),
                        child: const Text(
                          'ON',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Metallic thumb
                  Positioned(
                    left: 3 + t * travel,
                    child: Container(
                      width: thumbSize,
                      height: thumbSize,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF2C3035), Color(0xFF1E2124)],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x88000000),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF111315),
                            border: Border.all(color: activeColor, width: 1.5),
                            boxShadow: [
                              BoxShadow(
                                color: activeColor.withValues(alpha: 0.45),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                          child: Transform.rotate(
                            angle: colorT * math.pi,
                            child: Icon(
                              Icons.power_settings_new_rounded,
                              size: 11,
                              color: activeColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _VaultCircuitPainter extends CustomPainter {
  const _VaultCircuitPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final offPaint = Paint()
      ..color = const Color(0xFFF59E0B).withValues(alpha: (1 - progress) * 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    final onPaint = Paint()
      ..color = const Color(0xFF10B981).withValues(alpha: progress * 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    final sx = size.width / 140;
    final sy = size.height / 60;

    if (progress < 0.95) {
      final offPath = Path()
        ..moveTo(35 * sx, 30 * sy)
        ..lineTo(60 * sx, 30 * sy)
        ..lineTo(75 * sx, 18 * sy)
        ..lineTo(115 * sx, 18 * sy);
      canvas.drawPath(offPath, offPaint);
    }

    if (progress > 0.05) {
      final onPath = Path()
        ..moveTo(25 * sx, 42 * sy)
        ..lineTo(65 * sx, 42 * sy)
        ..lineTo(80 * sx, 30 * sy)
        ..lineTo(105 * sx, 30 * sy);
      canvas.drawPath(onPath, onPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VaultCircuitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

// From Uiverse.io by Galahhad - https://uiverse.io/Galahhad/strong-squid-82
// MIT License, Copyright (c) https://youtu.be/S6T6hrc8cQo, Galahhad (Galahad)
class SkyThemeToggleSwitch extends StatefulWidget {
  const SkyThemeToggleSwitch({
    super.key,
    required this.isDark,
    required this.onChanged,
  });

  final bool isDark;
  final ValueChanged<bool> onChanged;

  @override
  State<SkyThemeToggleSwitch> createState() => _SkyThemeToggleSwitchState();
}

class _SkyThemeToggleSwitchState extends State<SkyThemeToggleSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
      value: widget.isDark ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant SkyThemeToggleSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDark != widget.isDark) {
      if (widget.isDark) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const double w = 90;
    const double h = 40;
    const double orbSize = 30;
    const double travel = w - orbSize - 10;

    return GestureDetector(
      onTap: () => widget.onChanged(!widget.isDark),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = Curves.easeOutBack
              .transform(_controller.value)
              .clamp(0.0, 1.0);
          final colorT = _controller.value;
          final skyColor = Color.lerp(
            const Color(0xFF3D7EAE),
            const Color(0xFF1D1F2C),
            colorT,
          )!;

          return Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: skyColor,
              borderRadius: BorderRadius.circular(100),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(100),
              child: Stack(
                children: [
                  // Clouds (slide down out of view in dark mode)
                  Positioned(
                    left: 8,
                    bottom: -6 - colorT * 28,
                    child: Opacity(
                      opacity: (1 - colorT).clamp(0.0, 1.0),
                      child: const _SkyClouds(),
                    ),
                  ),
                  // Stars (slide down from top in dark mode)
                  Positioned(
                    left: 10,
                    top: -28 + colorT * 36,
                    child: Opacity(opacity: colorT, child: const _SkyStars()),
                  ),
                  // Concentric halo + Sun/Moon orb
                  Positioned(
                    left: 5 + t * travel,
                    top: (h - orbSize) / 2,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: orbSize + 24,
                          height: orbSize + 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        Container(
                          width: orbSize + 12,
                          height: orbSize + 12,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        Container(
                          width: orbSize,
                          height: orbSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFECCA2F),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 4,
                                offset: const Offset(1, 2),
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: Transform.translate(
                              offset: Offset((1 - colorT) * orbSize, 0),
                              child: Container(
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xFFC4C9D1),
                                ),
                                child: Stack(
                                  children: const [
                                    Positioned(
                                      top: 11,
                                      left: 5,
                                      child: _MoonSpot(size: 9),
                                    ),
                                    Positioned(
                                      top: 15,
                                      left: 19,
                                      child: _MoonSpot(size: 5),
                                    ),
                                    Positioned(
                                      top: 4,
                                      left: 12,
                                      child: _MoonSpot(size: 4),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MoonSpot extends StatelessWidget {
  const _MoonSpot({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFF959DB1),
      ),
    );
  }
}

class _SkyClouds extends StatelessWidget {
  const _SkyClouds();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 78,
      height: 22,
      child: Stack(
        clipBehavior: Clip.none,
        children: const [
          Positioned(
            left: 12,
            bottom: 2,
            child: CircleAvatar(radius: 10, backgroundColor: Color(0xFFAACADF)),
          ),
          Positioned(
            left: 34,
            bottom: 0,
            child: CircleAvatar(radius: 12, backgroundColor: Color(0xFFAACADF)),
          ),
          Positioned(
            left: 0,
            bottom: -2,
            child: CircleAvatar(radius: 9, backgroundColor: Color(0xFFF3FDFF)),
          ),
          Positioned(
            left: 20,
            bottom: -4,
            child: CircleAvatar(radius: 11, backgroundColor: Color(0xFFF3FDFF)),
          ),
          Positioned(
            left: 42,
            bottom: -3,
            child: CircleAvatar(radius: 10, backgroundColor: Color(0xFFF3FDFF)),
          ),
          Positioned(
            left: 58,
            bottom: 0,
            child: CircleAvatar(radius: 9, backgroundColor: Color(0xFFF3FDFF)),
          ),
        ],
      ),
    );
  }
}

class _SkyStars extends StatelessWidget {
  const _SkyStars();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 24,
      child: Stack(
        children: const [
          Positioned(
            top: 2,
            left: 4,
            child: Icon(Icons.auto_awesome, size: 7, color: Colors.white),
          ),
          Positioned(
            top: 12,
            left: 14,
            child: Icon(Icons.star_rounded, size: 6, color: Colors.white),
          ),
          Positioned(
            top: 4,
            left: 26,
            child: Icon(Icons.star_rounded, size: 5, color: Colors.white),
          ),
          Positioned(
            top: 14,
            left: 34,
            child: Icon(Icons.auto_awesome, size: 6, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

// From Uiverse.io by gharsh11032000 - https://uiverse.io/gharsh11032000/loud-puma-8
// MIT License, Copyright (c) gharsh11032000 (Harsh Gupta)
class AnimatedCategoryDropdown extends StatefulWidget {
  const AnimatedCategoryDropdown({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelected,
    required this.onAddCategory,
    required this.onEditCategory,
    required this.onDeleteCategory,
  });

  final List<String> categories;
  final String selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onAddCategory;
  final ValueChanged<String> onEditCategory;
  final ValueChanged<String> onDeleteCategory;

  @override
  State<AnimatedCategoryDropdown> createState() =>
      _AnimatedCategoryDropdownState();
}

class _AnimatedCategoryDropdownState extends State<AnimatedCategoryDropdown>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    const brandBlue = Color(0xFF0A3CFF);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? const Color(0xFF131823) : Colors.white;
    final borderColor = _open
        ? brandBlue
        : (dark ? const Color(0xFF334155) : const Color(0xFFCBD5E1));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: _toggle,
          borderRadius: _open
              ? const BorderRadius.vertical(top: Radius.circular(16))
              : BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 360),
            curve: const Cubic(0.23, 1, 0.32, 1),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: _open ? brandBlue : surface,
              borderRadius: _open
                  ? const BorderRadius.vertical(top: Radius.circular(16))
                  : BorderRadius.circular(16),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    widget.selected,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _open
                          ? Colors.white
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                AnimatedRotation(
                  turns: _open ? -0.5 : 0,
                  duration: const Duration(milliseconds: 360),
                  curve: const Cubic(0.23, 1, 0.32, 1),
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: _open
                        ? Colors.white
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizeTransition(
          sizeFactor: CurvedAnimation(
            parent: _controller,
            curve: const Cubic(0.23, 1, 0.32, 1),
          ),
          axisAlignment: -1,
          child: Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(16),
              ),
              border: Border(
                left: BorderSide(color: brandBlue),
                right: BorderSide(color: brandBlue),
                bottom: BorderSide(color: brandBlue),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...widget.categories.map((cat) {
                  final isSelected = cat == widget.selected;
                  return InkWell(
                    onTap: () {
                      widget.onSelected(cat);
                      _toggle();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      color: isSelected
                          ? brandBlue.withValues(alpha: 0.1)
                          : Colors.transparent,
                      child: Row(
                        children: [
                          Icon(
                            isSelected
                                ? Icons.check_circle_rounded
                                : Icons.label_outline_rounded,
                            size: 16,
                            color: isSelected
                                ? brandBlue
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              cat,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isSelected
                                    ? brandBlue
                                    : Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Edit category',
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            onPressed: () => widget.onEditCategory(cat),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                          if (widget.categories.length > 1)
                            IconButton(
                              tooltip: 'Remove category',
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              onPressed: () => widget.onDeleteCategory(cat),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: Color(0xFFEF4444),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }),
                const Divider(height: 1),
                InkWell(
                  onTap: widget.onAddCategory,
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(15),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_circle_outline_rounded,
                          size: 17,
                          color: brandBlue,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Add new category',
                          style: TextStyle(
                            color: brandBlue,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// From Uiverse.io by Shoh2008 - https://uiverse.io/Shoh2008/lucky-emu-65
// MIT License, Copyright (c) Shoh2008 (c0der)
class UiverseSadMascotLoader extends StatefulWidget {
  const UiverseSadMascotLoader({super.key, this.sad = true});

  final bool sad;

  @override
  State<UiverseSadMascotLoader> createState() => _UiverseSadMascotLoaderState();
}

class _UiverseSadMascotLoaderState extends State<UiverseSadMascotLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 185,
      height: 185,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _LuckyEmuMascotPainter(
              progress: _controller.value,
              sad: widget.sad,
            ),
          );
        },
      ),
    );
  }
}

class _LuckyEmuMascotPainter extends CustomPainter {
  const _LuckyEmuMascotPainter({required this.progress, required this.sad});

  final double progress;
  final bool sad;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    const bodyWidth = 160.0;
    const bodyHeight = 185.0;
    final bodyLeft = centerX - bodyWidth / 2;

    // Ears (:before — earLift 10px -> 0px)
    final earShift = 10.0 * (1.0 - progress);
    final earPaint = Paint()..color = Colors.white;
    final earShadow = Paint()
      ..color = Colors.black.withValues(alpha: .08)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final leftEarCenter = Offset(bodyLeft - 4 + earShift, 44);
    final rightEarCenter = Offset(bodyLeft + bodyWidth + 4 + earShift, 44);
    canvas.drawCircle(leftEarCenter, 32.5, earShadow);
    canvas.drawCircle(rightEarCenter, 32.5, earShadow);
    canvas.drawCircle(leftEarCenter, 32.5, earPaint);
    canvas.drawCircle(rightEarCenter, 32.5, earPaint);

    // Body dome (160x185, border-radius: 100px 100px 0 0)
    final bodyRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(bodyLeft, 0, bodyWidth, bodyHeight),
      topLeft: const Radius.circular(100),
      topRight: const Radius.circular(100),
    );
    canvas.drawRRect(
      bodyRect.shift(const Offset(0, 4)),
      Paint()
        ..color = Colors.black.withValues(alpha: .08)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawRRect(bodyRect, Paint()..color = Colors.white);

    // Face (:after — faceLift translateX(-60%) -> translateX(-30%))
    final faceOffsetX = (-0.60 + 0.30 * progress) * 100.0;
    final faceLeft = centerX + faceOffsetX;
    const faceTop = 25.0;

    final skyPaint = Paint()..color = const Color(0xFFCFECF9);
    // Inner face background circles & chin (matching #cfecf9 layers)
    canvas.drawCircle(Offset(faceLeft + 50, faceTop + 57), 35, skyPaint);
    canvas.drawCircle(Offset(faceLeft + 50, faceTop + 80), 35, skyPaint);
    canvas.drawRect(
      Rect.fromLTWH(faceLeft + 25, faceTop + 50, 50, 25),
      skyPaint,
    );

    // Snout/head patch (#000 circle) + nose highlight
    final blackPaint = Paint()..color = Colors.black;
    // Left & right eyes
    canvas.drawCircle(Offset(faceLeft + 33, faceTop + 18), 8, blackPaint);
    canvas.drawCircle(Offset(faceLeft + 63, faceTop + 18), 8, blackPaint);

    // Sad eyebrows when sad=true
    if (sad) {
      final browPaint = Paint()
        ..color = Colors.black
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(faceLeft + 24, faceTop + 10),
        Offset(faceLeft + 37, faceTop + 6),
        browPaint,
      );
      canvas.drawLine(
        Offset(faceLeft + 59, faceTop + 6),
        Offset(faceLeft + 72, faceTop + 10),
        browPaint,
      );
    }

    // Center snout
    canvas.drawCircle(Offset(faceLeft + 50, faceTop + 51), 21, blackPaint);
    canvas.drawCircle(
      Offset(faceLeft + 41, faceTop + 49),
      5,
      Paint()..color = Colors.white,
    );

    // Mouth / sad frown
    if (sad) {
      final frownPaint = Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round;
      final frownRect = Rect.fromCenter(
        center: Offset(faceLeft + 50, faceTop + 95),
        width: 22,
        height: 14,
      );
      canvas.drawArc(frownRect, 3.35, 2.75, false, frownPaint);

      // Small tear drop under left eye
      canvas.drawCircle(
        Offset(faceLeft + 28, faceTop + 31),
        3.2,
        Paint()..color = const Color(0xFF38BDF8),
      );
    } else {
      canvas.drawRect(
        Rect.fromLTWH(faceLeft + 44, faceTop + 85, 12, 3),
        blackPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LuckyEmuMascotPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.sad != sad;
}

// Reimagined from Uiverse.io by Shoh2008 - https://uiverse.io/Shoh2008/lucky-emu-65
// MIT License, Copyright (c) Shoh2008 (c0der)
class WeakLifterLoader extends StatefulWidget {
  const WeakLifterLoader({super.key});

  @override
  State<WeakLifterLoader> createState() => _WeakLifterLoaderState();
}

class _WeakLifterLoaderState extends State<WeakLifterLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    // 5.0s seamless 5-phase storyboard loop
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5000),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respect prefers-reduced-motion: show calm static exhausted pose.
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: 196,
        height: 196,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              painter: _WeakLifterPainter(progress: _controller.value),
            );
          },
        ),
      ),
    );
  }
}

class _WeakLifterPainter extends CustomPainter {
  const _WeakLifterPainter({required this.progress});

  final double progress;

  double _smooth(double t) {
    final c = t.clamp(0.0, 1.0);
    return c * c * (3 - 2 * c);
  }

  double _seg(double start, double end) {
    if (progress <= start) return 0.0;
    if (progress >= end) return 1.0;
    return _smooth((progress - start) / (end - start));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;

    // --- 5-PHASE STORYBOARD (0.0 -> 1.0 = 5.0s) ---
    // Phase 1 (0.00-0.16): Tired start (slumped, heavy breath, temple sweat forms)
    // Phase 2 (0.16-0.30): Gathers courage (glances down, knees bend, shoulders tense)
    // Phase 3 (0.30-0.54): Struggles to lift (slow heavy curl, trembling, lean back)
    // Phase 4 (0.54-0.72): Fails & droops (dumbbell sinks, head drops, long blink, tear/sweat)
    // Phase 5 (0.72-1.00): Sad reset (disappointed breath, returns seamlessly to 0.00)

    final breath = math.sin(progress * math.pi * 4) * 0.9;

    // Lift height (0..1)
    double lift = 0.0;
    if (progress >= 0.30 && progress < 0.54) {
      lift = _seg(0.30, 0.50);
    } else if (progress >= 0.54 && progress < 0.72) {
      lift = 1.0 - _seg(0.54, 0.68);
    }

    // Effort / strain (0..1)
    double strain = 0.0;
    if (progress >= 0.22 && progress < 0.54) {
      strain = _seg(0.22, 0.36);
    } else if (progress >= 0.54 && progress < 0.68) {
      strain = 1.0 - _seg(0.54, 0.68);
    }

    // Defeated droop (0..1) in Phase 4 & early Phase 5, smoothly returning to 0
    double droop = 0.0;
    if (progress >= 0.58 && progress < 0.72) {
      droop = _seg(0.58, 0.68);
    } else if (progress >= 0.72 && progress <= 1.00) {
      droop = 1.0 - _seg(0.76, 0.98);
    }

    // Prep knee bend in Phase 2-3
    double prepBend = 0.0;
    if (progress >= 0.16 && progress < 0.54) {
      prepBend = _seg(0.16, 0.28);
    } else if (progress >= 0.54 && progress < 0.72) {
      prepBend = 1.0 - _seg(0.54, 0.70);
    }

    // Controlled arm/knee trembling during peak lift
    final tremble = strain > 0.2
        ? math.sin(progress * math.pi * 42) * 2.2 * strain
        : 0.0;

    // Long exhausted blink in Phase 4 (0.60-0.74) + brief blink at 0.06-0.11
    double blink = 0.0;
    if (progress >= 0.60 && progress <= 0.74) {
      blink = math.sin(((progress - 0.60) / 0.14) * math.pi);
    } else if (progress >= 0.06 && progress <= 0.11) {
      blink = math.sin(((progress - 0.06) / 0.05) * math.pi);
    }

    // Palette matching GymPulse paused screen
    const outlineColor = Color(0xFF1E293B);
    const skinColor = Color(0xFFF3C6A5);
    const skinShade = Color(0xFFE0A880);
    const tankColor = Color(0xFF60A5FA);
    const tankShade = Color(0xFF3B82F6);
    const shortsColor = Color(0xFF1D4ED8);
    const hairColor = Color(0xFF1E293B);
    const plateColor = Color(0xFF334155);
    const plateInner = Color(0xFF475569);
    const barColor = Color(0xFF94A3B8);

    final outline = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Faint pale-blue circular backdrop
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, h * 0.54), width: 156, height: 156),
      Paint()..color = const Color(0xFFDBEAFE).withValues(alpha: .52),
    );

    // Soft floor contact shadow that narrows slightly when lifting
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, h - 13),
        width: 78 - lift * 6 + prepBend * 4,
        height: 11,
      ),
      Paint()..color = outlineColor.withValues(alpha: .15),
    );

    // --- LEGS & KNEES ---
    final hipY = h - 59 + prepBend * 4.5 + droop * 1.5;
    final kneeY = h - 38 + prepBend * 3.0;
    final footY = h - 17;
    final kneeWobble = tremble * 0.55;

    final legFill = Paint()
      ..color = skinColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.0
      ..strokeCap = StrokeCap.round;
    final legBorder = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11.0
      ..strokeCap = StrokeCap.round;

    for (final side in [-1, 1]) {
      final hipX = cx + side * 10.5;
      final kneeX = cx + side * (13.0 + prepBend * 3.0) + (side * kneeWobble);
      final footX = cx + side * 14.5;
      final legPath = Path()
        ..moveTo(hipX, hipY)
        ..quadraticBezierTo(kneeX, kneeY, footX, footY);
      canvas.drawPath(legPath, legBorder);
      canvas.drawPath(legPath, legFill);

      // Sneakers
      final shoeRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(footX + side * 1.5, footY + 1),
          width: 17,
          height: 8.5,
        ),
        const Radius.circular(4.2),
      );
      canvas.drawRRect(shoeRect, Paint()..color = Colors.white);
      canvas.drawRRect(shoeRect, outline);
    }

    // Shorts
    final shortsRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, hipY - 4), width: 33, height: 17),
      const Radius.circular(6.5),
    );
    canvas.drawRRect(shortsRect, Paint()..color = shortsColor);
    canvas.drawRRect(shortsRect, outline);

    // --- TORSO & SLUMPED SHOULDERS ---
    // Subtle squash-and-stretch + lean back during lift, slump forward when tired/drooping
    final torsoLean = -lift * 0.06 + droop * 0.08 + 0.03;
    final shoulderRaise = -lift * 2.5 + droop * 3.0 + breath * 0.8;
    final torsoTopY = hipY - 39 + shoulderRaise;

    canvas.save();
    canvas.translate(cx, hipY - 6);
    canvas.rotate(torsoLean);
    canvas.translate(-cx, -(hipY - 6));

    // Narrow skinny torso + tank top with subtle shading
    final torsoPath = Path()
      ..moveTo(cx - 15.5, torsoTopY)
      ..lineTo(cx + 15.5, torsoTopY)
      ..lineTo(cx + 13, hipY - 8)
      ..lineTo(cx - 13, hipY - 8)
      ..close();
    canvas.drawPath(torsoPath, Paint()..color = tankColor);
    // Tank shadow strip
    final tankSide = Path()
      ..moveTo(cx + 6, torsoTopY)
      ..lineTo(cx + 15.5, torsoTopY)
      ..lineTo(cx + 13, hipY - 8)
      ..lineTo(cx + 5, hipY - 8)
      ..close();
    canvas.drawPath(
      tankSide,
      Paint()..color = tankShade.withValues(alpha: .35),
    );
    canvas.drawPath(torsoPath, outline);

    // Neck
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, torsoTopY - 5),
          width: 9.5,
          height: 11,
        ),
        const Radius.circular(4),
      ),
      Paint()..color = skinShade,
    );

    // --- HEAD & EXPRESSIVE FACE ---
    final headDropY = droop * 5.0 + 1.5;
    final headTilt = -lift * 0.07 + droop * 0.14 + 0.04;
    final headCenter = Offset(cx + droop * 2.0, torsoTopY - 25 + headDropY);

    canvas.save();
    canvas.translate(headCenter.dx, headCenter.dy);
    canvas.rotate(headTilt);
    canvas.translate(-headCenter.dx, -headCenter.dy);

    // Ears
    for (final side in [-1, 1]) {
      canvas.drawCircle(
        Offset(headCenter.dx + side * 19.5, headCenter.dy + 2),
        4.3,
        Paint()..color = skinShade,
      );
      canvas.drawCircle(
        Offset(headCenter.dx + side * 19.5, headCenter.dy + 2),
        4.3,
        outline,
      );
    }

    // Head shape
    final headRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: headCenter, width: 39, height: 41),
      const Radius.circular(18),
    );
    canvas.drawRRect(headRect, Paint()..color = skinColor);
    canvas.drawRRect(headRect, outline);

    // Dark messy hair
    final hairPath = Path()
      ..moveTo(headCenter.dx - 18.5, headCenter.dy - 5)
      ..quadraticBezierTo(
        headCenter.dx - 17,
        headCenter.dy - 24,
        headCenter.dx,
        headCenter.dy - 22.5,
      )
      ..quadraticBezierTo(
        headCenter.dx + 17,
        headCenter.dy - 24,
        headCenter.dx + 18.5,
        headCenter.dy - 5,
      )
      ..quadraticBezierTo(
        headCenter.dx + 8,
        headCenter.dy - 14,
        headCenter.dx - 2,
        headCenter.dy - 12,
      )
      ..quadraticBezierTo(
        headCenter.dx - 11,
        headCenter.dy - 14,
        headCenter.dx - 18.5,
        headCenter.dy - 5,
      )
      ..close();
    canvas.drawPath(hairPath, Paint()..color = hairColor);

    // Tired cheek flush
    final cheekAlpha = 0.18 + strain * 0.26;
    for (final side in [-1, 1]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(headCenter.dx + side * 11.5, headCenter.dy + 6.5),
          width: 7.5,
          height: 4.5,
        ),
        Paint()..color = const Color(0xFFF87171).withValues(alpha: cheekAlpha),
      );
    }

    // Eyes: heavy half-closed tired eyes -> squinted > < strain -> long exhausted blink
    final faceLine = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    if (strain > 0.35) {
      // Scrunched effort eyes (> <)
      canvas.drawPath(
        Path()
          ..moveTo(headCenter.dx - 11, headCenter.dy - 2)
          ..lineTo(headCenter.dx - 6, headCenter.dy + 1)
          ..lineTo(headCenter.dx - 11, headCenter.dy + 4),
        faceLine,
      );
      canvas.drawPath(
        Path()
          ..moveTo(headCenter.dx + 11, headCenter.dy - 2)
          ..lineTo(headCenter.dx + 6, headCenter.dy + 1)
          ..lineTo(headCenter.dx + 11, headCenter.dy + 4),
        faceLine,
      );
    } else if (blink > 0.45) {
      // Closed exhausted eyelids (gentle downward curve)
      for (final side in [-1, 1]) {
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(headCenter.dx + side * 7.5, headCenter.dy + 1.5),
            width: 7.0,
            height: 4.0,
          ),
          0.1,
          math.pi - 0.2,
          false,
          faceLine,
        );
      }
    } else {
      // Heavy half-closed tired eyes glancing slightly down at dumbbell
      final eyeDrop = (progress >= 0.16 && progress < 0.30) || droop > 0.2
          ? 1.0
          : 0.0;
      for (final side in [-1, 1]) {
        final ex = headCenter.dx + side * 7.5;
        final ey = headCenter.dy + 1.5 + eyeDrop;
        // White eye + pupil
        canvas.drawOval(
          Rect.fromCenter(center: Offset(ex, ey), width: 6.8, height: 4.8),
          Paint()..color = Colors.white,
        );
        canvas.drawCircle(
          Offset(ex, ey + 0.5),
          1.7,
          Paint()..color = outlineColor,
        );
        // Heavy drooping upper eyelid
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(ex, ey - 0.8),
            width: 7.4,
            height: 4.4,
          ),
          math.pi,
          math.pi,
          true,
          Paint()..color = skinShade,
        );
        canvas.drawLine(
          Offset(ex - 3.6, ey - 0.8),
          Offset(ex + 3.6, ey - 0.8),
          faceLine,
        );
      }
    }

    // Sad drooping eyebrows (angled upward toward center!)
    // Inner eyebrow is higher than outer eyebrow -> genuine sad/worried expression
    final inwardPull = strain * 1.8;
    canvas.drawLine(
      Offset(headCenter.dx - 12.5, headCenter.dy - 4.5 + droop * 1.2),
      Offset(
        headCenter.dx - 4.5 + inwardPull * 0.4,
        headCenter.dy - 8.2 + strain * 2.5,
      ),
      faceLine,
    );
    canvas.drawLine(
      Offset(headCenter.dx + 12.5, headCenter.dy - 4.5 + droop * 1.2),
      Offset(
        headCenter.dx + 4.5 - inwardPull * 0.4,
        headCenter.dy - 8.2 + strain * 2.5,
      ),
      faceLine,
    );

    // Mouth: sad pout/frown -> strained gritted grimace -> defeated trembling frown
    if (strain > 0.35) {
      final gritRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(headCenter.dx, headCenter.dy + 11.5),
          width: 13.0,
          height: 5.5,
        ),
        const Radius.circular(2.8),
      );
      canvas.drawRRect(gritRect, Paint()..color = Colors.white);
      canvas.drawRRect(gritRect, faceLine);
    } else {
      final lipTremble = droop > 0.3
          ? math.sin(progress * math.pi * 24) * 0.6
          : 0.0;
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(headCenter.dx, headCenter.dy + 13.5 + lipTremble),
          width: 11.0,
          height: 6.5,
        ),
        math.pi + 0.25,
        math.pi - 0.5,
        false,
        faceLine,
      );
    }

    // Sweat beads: temple bead in Phase 1, flicking drops in Phase 3, rolling cheek drop in Phase 4
    final sweatColor = const Color(0xFF38BDF8);
    if (progress < 0.28) {
      final beadAlpha = _seg(0.04, 0.16);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(headCenter.dx - 13.5, headCenter.dy - 7.5),
          width: 3.4,
          height: 4.8,
        ),
        Paint()..color = sweatColor.withValues(alpha: beadAlpha * 0.9),
      );
    }
    if (strain > 0.25) {
      final t = ((progress - 0.28) / 0.30).clamp(0.0, 1.0);
      final alpha = math.sin(t * math.pi).clamp(0.0, 1.0);
      final p = Paint()..color = sweatColor.withValues(alpha: alpha);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(
            headCenter.dx - 23 - t * 6,
            headCenter.dy - 9 + t * 10,
          ),
          width: 4.0,
          height: 5.8,
        ),
        p,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(headCenter.dx + 23 + t * 6, headCenter.dy - 6 + t * 9),
          width: 3.8,
          height: 5.2,
        ),
        p,
      );
    }
    if (progress >= 0.56 && progress <= 0.86) {
      final t = ((progress - 0.56) / 0.30).clamp(0.0, 1.0);
      final alpha = math.sin(t * math.pi).clamp(0.0, 1.0);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(headCenter.dx + 13.5, headCenter.dy - 2 + t * 13),
          width: 3.8,
          height: 5.6,
        ),
        Paint()..color = sweatColor.withValues(alpha: alpha),
      );
    }

    canvas.restore(); // end head

    // --- THIN ARMS & HEAVY DUMBBELL ---
    // Dumbbell lags slightly behind and trembles under the weight
    final dumbbellY = hipY - 12 - lift * 15.0 + tremble * 0.45;
    final shoulderY = torsoTopY + 3.0;

    final armFill = Paint()
      ..color = skinColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final armBorder = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final side in [-1, 1]) {
      final shX = cx + side * 15.5;
      final elX = cx + side * (21.5 + lift * 2.5) + side * tremble * 0.55;
      final elY = (shoulderY + dumbbellY) / 2 + 4.0;
      final handX = cx + side * 11.5;
      final armPath = Path()
        ..moveTo(shX, shoulderY)
        ..lineTo(elX, elY)
        ..lineTo(handX, dumbbellY);
      canvas.drawPath(armPath, armBorder);
      canvas.drawPath(armPath, armFill);

      // Modest tiny bicep bump when curling
      canvas.drawCircle(
        Offset((shX + elX) / 2, (shoulderY + elY) / 2),
        3.3 + lift * 0.7,
        Paint()..color = skinColor,
      );
    }

    // Effort marks near dumbbell during Phase 3 struggle
    if (strain > 0.4) {
      final markAlpha = ((strain - 0.4) / 0.6).clamp(0.0, 1.0);
      final markPaint = Paint()
        ..color = tankShade.withValues(alpha: markAlpha * 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round;
      for (final side in [-1, 1]) {
        final mx = cx + side * 35;
        canvas.drawLine(
          Offset(mx, dumbbellY - 11),
          Offset(mx + side * 5, dumbbellY - 15),
          markPaint,
        );
        canvas.drawLine(
          Offset(mx + side * 2, dumbbellY - 4),
          Offset(mx + side * 7, dumbbellY - 4),
          markPaint,
        );
      }
    }

    // Comically heavy dumbbell with visible round/beveled weight plates
    canvas.save();
    canvas.translate(cx, dumbbellY);
    canvas.rotate(tremble * 0.03);
    canvas.translate(-cx, -dumbbellY);

    final barRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, dumbbellY), width: 48, height: 5.5),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(barRect, Paint()..color = barColor);
    canvas.drawRRect(barRect, outline);

    for (final side in [-1, 1]) {
      final plateX = cx + side * 25;
      final outerPlate = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(plateX, dumbbellY),
          width: 11,
          height: 26,
        ),
        const Radius.circular(4.5),
      );
      final innerPlate = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(plateX - side * 5.5, dumbbellY),
          width: 6.5,
          height: 19,
        ),
        const Radius.circular(3),
      );
      canvas.drawRRect(outerPlate, Paint()..color = plateColor);
      canvas.drawRRect(outerPlate, outline);
      canvas.drawRRect(innerPlate, Paint()..color = plateInner);
      canvas.drawRRect(innerPlate, outline);

      // Hand gripping central handle
      final handRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx + side * 11.5, dumbbellY),
          width: 9,
          height: 8.5,
        ),
        const Radius.circular(4),
      );
      canvas.drawRRect(handRect, Paint()..color = skinColor);
      canvas.drawRRect(handRect, outline);
    }

    canvas.restore(); // end dumbbell
    canvas.restore(); // end torso
  }

  @override
  bool shouldRepaint(covariant _WeakLifterPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class GymDropdownOption<T> {
  const GymDropdownOption({
    required this.value,
    required this.label,
    this.icon,
  });

  final T value;
  final String label;
  final IconData? icon;
}

/// Shared dropdown form control used throughout the app.
class GymAnimatedDropdown<T> extends StatefulWidget {
  const GymAnimatedDropdown({
    super.key,
    required this.items,
    required this.onChanged,
    this.value,
    this.labelText,
    this.hintText,
    this.prefixIcon,
    this.validator,
    this.enabled = true,
  });

  final T? value;
  final List<GymDropdownOption<T>> items;
  final ValueChanged<T?>? onChanged;
  final String? labelText;
  final String? hintText;
  final IconData? prefixIcon;
  final FormFieldValidator<T>? validator;
  final bool enabled;

  @override
  State<GymAnimatedDropdown<T>> createState() => _GymAnimatedDropdownState<T>();
}

class _GymAnimatedDropdownState<T> extends State<GymAnimatedDropdown<T>> {
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    final seenValues = <T>{};
    final uniqueItems = <GymDropdownOption<T>>[];
    for (final item in widget.items) {
      if (seenValues.add(item.value)) {
        uniqueItems.add(item);
      }
    }

    T? effectiveValue = widget.value;
    if (effectiveValue != null &&
        !uniqueItems.any((item) => item.value == effectiveValue)) {
      uniqueItems.add(
        GymDropdownOption<T>(
          value: effectiveValue,
          label: effectiveValue.toString(),
        ),
      );
    }

    return DropdownButtonFormField<T>(
      key: ValueKey<T?>(effectiveValue),
      initialValue: effectiveValue,
      isExpanded: true,
      menuMaxHeight: 320,
      borderRadius: BorderRadius.circular(14),
      dropdownColor: dark ? const Color(0xFF151E2D) : Colors.white,
      validator: widget.validator,
      onChanged: widget.enabled ? widget.onChanged : null,
      decoration: InputDecoration(
        labelText: widget.labelText,
        hintText: widget.hintText,
        prefixIcon: widget.prefixIcon == null ? null : Icon(widget.prefixIcon),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
      ),
      items: uniqueItems.map((option) {
        return DropdownMenuItem<T>(
          value: option.value,
          child: Row(
            children: [
              if (option.icon != null) ...[
                Icon(
                  option.icon,
                  size: 18,
                  color: dark ? Colors.white70 : const Color(0xFF64748B),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  option.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: dark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

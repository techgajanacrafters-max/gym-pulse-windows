import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/branding.dart';

class AdminStoppedPage extends StatefulWidget {
  const AdminStoppedPage({super.key, this.message = ''});

  final String message;

  @override
  State<AdminStoppedPage> createState() => _AdminStoppedPageState();
}

class _AdminStoppedPageState extends State<AdminStoppedPage>
    with TickerProviderStateMixin {
  late final AnimationController _story;
  late final AnimationController _entry;
  late final AnimationController _pulse;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _story = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 6800),
    )..repeat();
    _entry = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    )..forward();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )..repeat(reverse: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion == reduceMotion) return;
    _reduceMotion = reduceMotion;
    if (reduceMotion) {
      _story.stop();
      _story.value = .62;
      _pulse.stop();
      _pulse.value = 0;
      _entry.value = 1;
    } else {
      _story.repeat();
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _story.dispose();
    _entry.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _contactSupport() async {
    final uri = Uri.https('wa.me', '/917502727416', {
      'text':
          'Hi GymPulse Support, my gym access was stopped by admin. Please help.',
    });
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open GymPulse support.')),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open GymPulse support.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.message.trim();
    final page = LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (context, child) => Transform.scale(
                        scale: 1 + (_reduceMotion ? 0 : _pulse.value * .035),
                        child: child,
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GymPulseLogo(width: 54, height: 48),
                          SizedBox(width: 9),
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: 'Gym',
                                  style: TextStyle(color: Color(0xFFF2F4F8)),
                                ),
                                TextSpan(
                                  text: 'Pulse',
                                  style: TextStyle(color: Color(0xFFFF4353)),
                                ),
                              ],
                            ),
                            style: TextStyle(
                              fontSize: 29,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    AnimatedBuilder(
                      animation: _entry,
                      builder: (context, child) => Transform.scale(
                        scale:
                            .74 +
                            .26 * Curves.easeOutBack.transform(_entry.value),
                        child: Opacity(opacity: _entry.value, child: child),
                      ),
                      child: const _StoppedBadge(),
                    ),
                    const SizedBox(height: 14),
                    AnimatedBuilder(
                      animation: Listenable.merge([_story, _entry]),
                      builder: (context, _) {
                        final t = _story.value;
                        final glitch = !_reduceMotion && t > .445 && t < .475;
                        final fade = Curves.easeOut.transform(
                          ((_entry.value - .12) / .88).clamp(0.0, 1.0),
                        );
                        return Opacity(
                          opacity: fade,
                          child: Transform.translate(
                            offset: Offset(
                              glitch ? math.sin(t * 800) * 2 : 0,
                              0,
                            ),
                            child: Column(
                              children: [
                                Text.rich(
                                  TextSpan(
                                    children: [
                                      const TextSpan(text: 'APP STOPPED'),
                                      TextSpan(
                                        text: '\nBY ADMIN',
                                        style: TextStyle(
                                          color: const Color(0xFFFF4353),
                                          shadows: glitch
                                              ? const [
                                                  Shadow(
                                                    color: Color(0xFF00D9FF),
                                                    offset: Offset(-2, 0),
                                                  ),
                                                ]
                                              : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: const Color(0xFFF5F7FC),
                                    fontSize: (constraints.maxWidth < 430
                                        ? 31
                                        : 42),
                                    fontWeight: FontWeight.w900,
                                    height: .98,
                                    letterSpacing: 1.2,
                                    shadows: [
                                      Shadow(
                                        color: const Color(
                                          0xFFFF3046,
                                        ).withValues(alpha: glitch ? .85 : .16),
                                        blurRadius: glitch ? 18 : 10,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 9),
                                Text(
                                  detail.isEmpty
                                      ? 'This gym’s access has been stopped by the platform admin.'
                                      : detail,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFA9B1C3),
                                    fontSize: 15,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    LayoutBuilder(
                      builder: (context, sceneConstraints) => _ExhaustedScene(
                        width: sceneConstraints.maxWidth,
                        story: _story,
                        reduceMotion: _reduceMotion,
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: 310,
                      height: 54,
                      child: FilledButton.icon(
                        onPressed: _contactSupport,
                        icon: const Icon(Icons.chat_rounded),
                        label: const Text(
                          'CONTACT GYMPULSE SUPPORT',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            letterSpacing: .4,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFE72C40),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          elevation: 10,
                          shadowColor: const Color(0x66E72C40),
                        ),
                      ),
                    ),
                    const SizedBox(height: 13),
                    const Text(
                      'Your gym records are safe. Access returns when the admin reactivates your gym.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFF8791A4),
                        fontSize: 12,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFF070A12),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -.2),
            radius: 1.1,
            colors: [Color(0xFF1A2030), Color(0xFF0A0D17), Color(0xFF05070D)],
            stops: [0, .58, 1],
          ),
        ),
        child: SafeArea(child: page),
      ),
    );
  }
}

class _StoppedBadge extends StatelessWidget {
  const _StoppedBadge();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 86,
    height: 86,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFFF394B), width: 7),
            boxShadow: const [
              BoxShadow(color: Color(0x66FF263D), blurRadius: 24),
            ],
          ),
        ),
        const Icon(
          Icons.fitness_center_rounded,
          size: 34,
          color: Color(0xFFD9DFEA),
        ),
        Transform.rotate(
          angle: math.pi / 4,
          child: Container(
            width: 7,
            height: 94,
            color: const Color(0xFFFF394B),
          ),
        ),
      ],
    ),
  );
}

class _ExhaustedScene extends StatelessWidget {
  const _ExhaustedScene({
    required this.width,
    required this.story,
    required this.reduceMotion,
  });

  final double width;
  final Animation<double> story;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(22),
    child: Container(
      width: width,
      height: math.min(width / 2.55, 320),
      decoration: BoxDecoration(
        color: const Color(0xFF101521),
        border: Border.all(color: const Color(0xFF293246)),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 30,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: story,
        builder: (context, _) {
          final t = story.value;
          final effort = _smoothBand(t, .16, .32);
          final drop = _smoothBand(t, .36, .405);
          final settle = _smoothBand(t, .405, .51);
          final breath =
              math.sin((t - .62) * math.pi * 8) * (t > .62 ? 1.1 : 0);
          final tremble = !reduceMotion && t >= .17 && t <= .40
              ? math.sin(t * math.pi * 146) * 2.2 * effort
              : 0.0;
          final impact = !reduceMotion && t > .39 && t < .59
              ? _smoothBand(t, .39, .42) * (1 - _smoothBand(t, .50, .59))
              : 0.0;
          final dy = -effort * 4 + drop * 5 - settle * 5 + breath;
          final scale =
              1.035 +
              effort * .012 -
              drop * .012 +
              (t > .62 ? breath * .0008 : 0);
          return Stack(
            fit: StackFit.expand,
            children: [
              Transform.translate(
                offset: Offset(tremble, dy),
                child: Transform.scale(
                  scale: scale,
                  child: Image.asset(
                    'assets/images/admin_stopped_scene.jpg',
                    fit: BoxFit.cover,
                    alignment: Alignment.bottomCenter,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x66394156),
                      Color(0x00070A12),
                      Color(0x99070A12),
                    ],
                    stops: [0, .38, 1],
                  ),
                ),
              ),
              CustomPaint(
                painter: _SceneEffectsPainter(progress: t, impact: impact),
              ),
              Positioned(
                left: width * .355,
                top: 4,
                child: Transform.rotate(
                  angle: reduceMotion ? 0 : t * math.pi * 2,
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: CustomPaint(painter: _DizzySpiralPainter()),
                  ),
                ),
              ),
              Positioned(
                top: 13,
                right: 14,
                child: Opacity(
                  opacity: .75 + .2 * math.sin(t * math.pi * 2).abs(),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: Color(0xFFFF5361),
                    size: 21,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  static double _smoothBand(double value, double start, double end) {
    final t = ((value - start) / (end - start)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}

class _DizzySpiralPainter extends CustomPainter {
  const _DizzySpiralPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final path = Path();
    for (var i = 0; i <= 90; i++) {
      final t = i / 90;
      final angle = t * math.pi * 4.2;
      final radius = 1.5 + t * size.width * .37;
      final point =
          center + Offset(math.cos(angle) * radius, math.sin(angle) * radius);
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFD6D9E3).withValues(alpha: .82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      center + const Offset(15, -15),
      2,
      Paint()..color = const Color(0xFFFF4353),
    );
  }

  @override
  bool shouldRepaint(covariant _DizzySpiralPainter oldDelegate) => false;
}

class _SceneEffectsPainter extends CustomPainter {
  const _SceneEffectsPainter({required this.progress, required this.impact});

  final double progress;
  final double impact;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 22; i++) {
      final seed = i * 17.31;
      final x = (math.sin(seed) * .5 + .5) * size.width;
      final travel = (progress * (size.height * .36) + i * 19) % size.height;
      final y = size.height - travel;
      final alpha =
          (.16 + (math.cos(seed) * .5 + .5) * .28) *
          (y < size.height * .48 ? .55 : 1);
      canvas.drawCircle(
        Offset(x, y),
        1.1 + (i % 3) * .45,
        Paint()..color = const Color(0xFFC7CFDE).withValues(alpha: alpha),
      );
    }

    if (impact > 0) {
      final center = Offset(size.width * .25, size.height * .84);
      final radius = 8 + impact * 37;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = const Color(0xFFFF4555).withValues(alpha: .62 * impact)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
      for (var i = 0; i < 8; i++) {
        final angle = i * math.pi / 4;
        final start =
            center + Offset(math.cos(angle), math.sin(angle)) * (radius * .55);
        final end =
            center + Offset(math.cos(angle), math.sin(angle)) * (radius * .9);
        canvas.drawLine(
          start,
          end,
          Paint()
            ..color = const Color(0xFFFF7983).withValues(alpha: .7 * impact)
            ..strokeWidth = 1.4,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SceneEffectsPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.impact != impact;
}

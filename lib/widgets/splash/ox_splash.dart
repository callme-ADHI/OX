import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/ox_theme.dart';

/// One-time cold-start "Ox" wordmark -> vinyl disk morph splash animation (~2000ms).
class OxSplash extends StatefulWidget {
  const OxSplash({
    super.key,
    required this.onCompleted,
  });

  final VoidCallback onCompleted;

  @override
  State<OxSplash> createState() => _OxSplashState();
}

class _OxSplashState extends State<OxSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Morph progress of O -> circular vinyl disk silhouette + groove fade-in.
  late final Animation<double> _morphProgress;

  /// Groove rings fade-in during second half of Frame 2.
  late final Animation<double> _grooveOpacity;

  /// 'x' travel & shrink toward the center of the emerging disk.
  late final Animation<double> _xTravel;

  /// Pulsing accent glow once 'x' reaches center (Frame 3).
  late final Animation<double> _glowPulse;

  /// Final settled vinyl center label with spindle & accent ring (Frame 4).
  late final Animation<double> _labelSettle;

  bool _didNotifyComplete = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );

    // Frame 1: 0.00 - 0.22 (0-440ms) centered "Ox" wordmark matching native launch icon
    // Frame 2: 0.22 - 0.56 (440-1120ms) O expands into pressed vinyl LP, x shrinks to center
    // Frame 3: 0.56 - 0.80 (1120-1600ms) #E43415 power-on center glow pulse
    // Frame 4: 0.80 - 1.00 (1600-2000ms) settles into vinyl center label + metallic spindle

    _morphProgress = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 22),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 34,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 44),
    ]).animate(_controller);

    _grooveOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 28),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 28,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 44),
    ]).animate(_controller);

    _xTravel = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 22),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 34,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 44),
    ]).animate(_controller);

    _glowPulse = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 56),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.65)
            .chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.65, end: 0.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
    ]).animate(_controller);

    _labelSettle = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 78),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 22,
      ),
    ]).animate(_controller);

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_didNotifyComplete) {
        _didNotifyComplete = true;
        widget.onCompleted();
      }
    });

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: OxColors.background,
      child: Center(
        child: Semantics(
          label: 'Ox',
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              const canvasSize = 240.0;
              const diskCenter = Offset(canvasSize / 2, canvasSize / 2);

              // Frame 1 aligns optical "Ox" lockup matching native launch_background.xml.
              const oStartCenter = Offset(canvasSize / 2 - 24, canvasSize / 2);
              const xStartCenter = Offset(canvasSize / 2 + 26, canvasSize / 2 + 8);

              final xCurrentPos = Offset.lerp(
                xStartCenter,
                diskCenter,
                _xTravel.value,
              )!;
              final xScale = lerpDouble(1.0, 0.24, _xTravel.value)!;
              final xOpacity = (1.0 - (_glowPulse.value * 1.4)).clamp(0.0, 1.0) *
                  (1.0 - _labelSettle.value);

              return SizedBox(
                width: canvasSize,
                height: canvasSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(canvasSize, canvasSize),
                      painter: _OxVinylMorphPainter(
                        morph: _morphProgress.value,
                        grooveOpacity: _grooveOpacity.value,
                        glow: _glowPulse.value,
                        settle: _labelSettle.value,
                        oStartCenter: oStartCenter,
                        diskCenter: diskCenter,
                      ),
                    ),
                    if (xOpacity > 0.01)
                      Positioned(
                        left: xCurrentPos.dx - 18,
                        top: xCurrentPos.dy - 18,
                        child: Transform.scale(
                          scale: xScale,
                          child: Opacity(
                            opacity: xOpacity,
                            child: CustomPaint(
                              size: const Size(36, 36),
                              painter: const _GeometricXGlyphPainter(),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _GeometricXGlyphPainter extends CustomPainter {
  const _GeometricXGlyphPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2.0;
    final cy = size.height / 2.0;
    final half = size.width * 0.34;
    final paint = Paint()
      ..color = OxColors.textPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(cx - half, cy - half),
      Offset(cx + half, cy + half),
      paint,
    );
    canvas.drawLine(
      Offset(cx + half, cy - half),
      Offset(cx - half, cy + half),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _OxVinylMorphPainter extends CustomPainter {
  _OxVinylMorphPainter({
    required this.morph,
    required this.grooveOpacity,
    required this.glow,
    required this.settle,
    required this.oStartCenter,
    required this.diskCenter,
  });

  final double morph;
  final double grooveOpacity;
  final double glow;
  final double settle;
  final Offset oStartCenter;
  final Offset diskCenter;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset.lerp(oStartCenter, diskCenter, morph)!;
    final radius = lerpDouble(22.0, 96.0, morph)!;

    // Pressed black disc interior fades in as "O" expands into a real vinyl disk.
    if (morph > 0.02) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = const Color(0xFF0A0A0A).withValues(alpha: morph),
      );
    }

    // Frame 1 "O" center accent dot fades out cleanly as "x" enters the center.
    final initialDotOpacity = (1.0 - (morph * 2.2)).clamp(0.0, 1.0);
    if (initialDotOpacity > 0.01) {
      canvas.drawCircle(
        center,
        5.0,
        Paint()..color = OxColors.accent.withValues(alpha: initialDotOpacity),
      );
    }

    // Outer stroke transitions from crisp white "O" ring to dark beveled vinyl lip.
    final rimColor = Color.lerp(
      OxColors.textPrimary,
      const Color(0xFF282828),
      morph,
    )!;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = rimColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerpDouble(4.6, 1.6, morph)!,
    );

    // Subtle concentric vinyl micro-grooves fading in during Frame 2.
    if (grooveOpacity > 0.01) {
      const grooveCount = 16;
      for (var i = 0; i < grooveCount; i++) {
        final frac = 0.44 + (i / (grooveCount - 1)) * 0.50;
        canvas.drawCircle(
          center,
          radius * frac,
          Paint()
            ..color = const Color(0xFF202020).withValues(alpha: 0.75 * grooveOpacity)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.75,
        );
      }
    }

    // Frame 3: glowing circular #E43415 power-on dot at center.
    if (glow > 0.01) {
      final glowRadius = 13.0 + (glow * 3.0);
      canvas.drawCircle(
        diskCenter,
        glowRadius * 1.45,
        Paint()
          ..color = OxColors.accent.withValues(alpha: 0.42 * glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
      );

      canvas.drawCircle(
        diskCenter,
        glowRadius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              OxColors.textPrimary.withValues(alpha: 0.85 * glow),
              OxColors.accent.withValues(alpha: glow),
              OxColors.accent.withValues(alpha: 0.1 * glow),
            ],
          ).createShader(Rect.fromCircle(center: diskCenter, radius: glowRadius)),
      );
    }

    // Frame 4: settled LP center label (#0D0D0D + #E43415 accent ring + brushed spindle).
    if (settle > 0.01) {
      final labelRadius = lerpDouble(16.0, 38.0, settle)!;
      canvas.drawCircle(
        diskCenter,
        labelRadius,
        Paint()
          ..color = OxColors.surface.withValues(alpha: settle)
          ..style = PaintingStyle.fill,
      );

      canvas.drawCircle(
        diskCenter,
        labelRadius,
        Paint()
          ..color = OxColors.accent.withValues(alpha: settle)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );

      canvas.drawCircle(
        diskCenter,
        4.0 * settle,
        Paint()
          ..color = Color.lerp(OxColors.textSecondary, OxColors.textPrimary, settle)!
              .withValues(alpha: settle),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OxVinylMorphPainter oldDelegate) {
    return oldDelegate.morph != morph ||
        oldDelegate.grooveOpacity != grooveOpacity ||
        oldDelegate.glow != glow ||
        oldDelegate.settle != settle;
  }
}

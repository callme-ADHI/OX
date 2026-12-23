import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/ox_theme.dart';

/// One-time cold-start "Ox" emblem -> vinyl disk morph splash animation (~2000ms).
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

  /// Center X emblem scale settle during vinyl expansion.
  late final Animation<double> _xSettleScale;

  /// Pulsing accent glow around center X (Frame 3).
  late final Animation<double> _glowPulse;

  /// Final settled vinyl center label ringed in accent (Frame 4).
  late final Animation<double> _labelSettle;

  bool _didNotifyComplete = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );

    // Frame 1: 0.00 - 0.22 (0-440ms) centered O + x mark matching native icon/splash
    // Frame 2: 0.22 - 0.56 (440-1120ms) O expands into pressed vinyl LP with grooves
    // Frame 3: 0.56 - 0.80 (1120-1600ms) #E43415 power-on glow pulse behind centered x
    // Frame 4: 0.80 - 1.00 (1600-2000ms) settles into vinyl center label with centered x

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

    _xSettleScale = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 22),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.18)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 34,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.18, end: 0.92)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 44,
      ),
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
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 74),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 26,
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
                        diskCenter: diskCenter,
                      ),
                    ),
                    Transform.scale(
                      scale: _xSettleScale.value,
                      child: CustomPaint(
                        size: const Size(32, 32),
                        painter: _GeometricXGlyphPainter(
                          color: Color.lerp(
                            OxColors.accent,
                            OxColors.textPrimary,
                            _glowPulse.value * 0.45,
                          )!,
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
  const _GeometricXGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2.0;
    final cy = size.height / 2.0;
    final half = size.width * 0.32;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.8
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
  bool shouldRepaint(covariant _GeometricXGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _OxVinylMorphPainter extends CustomPainter {
  _OxVinylMorphPainter({
    required this.morph,
    required this.grooveOpacity,
    required this.glow,
    required this.settle,
    required this.diskCenter,
  });

  final double morph;
  final double grooveOpacity;
  final double glow;
  final double settle;
  final Offset diskCenter;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = lerpDouble(46.0, 96.0, morph)!;

    // Pressed black disc interior fades in cleanly inside the O.
    canvas.drawCircle(
      diskCenter,
      radius,
      Paint()..color = Color.lerp(const Color(0xFF090909), const Color(0xFF0A0A0A), morph)!,
    );

    // Subtle inner groove inside the initial O matching the app launcher icon.
    if (morph < 0.5) {
      final initGrooveAlpha = (1.0 - (morph * 2.0)).clamp(0.0, 1.0);
      canvas.drawCircle(
        diskCenter,
        radius * 0.58,
        Paint()
          ..color = const Color(0xFF222222).withValues(alpha: initGrooveAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // Outer stroke transitions from crisp white "O" ring to dark beveled vinyl lip.
    final rimColor = Color.lerp(
      OxColors.textPrimary,
      const Color(0xFF282828),
      morph,
    )!;
    canvas.drawCircle(
      diskCenter,
      radius,
      Paint()
        ..color = rimColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerpDouble(9.5, 1.6, morph)!,
    );

    // Subtle concentric vinyl micro-grooves fading in during Frame 2.
    if (grooveOpacity > 0.01) {
      const grooveCount = 16;
      for (var i = 0; i < grooveCount; i++) {
        final frac = 0.44 + (i / (grooveCount - 1)) * 0.50;
        canvas.drawCircle(
          diskCenter,
          radius * frac,
          Paint()
            ..color = const Color(0xFF202020).withValues(alpha: 0.75 * grooveOpacity)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.75,
        );
      }
    }

    // Frame 4: settled LP center label (#0D0D0D + #E43415 accent ring framing centered x).
    if (settle > 0.01) {
      final labelRadius = lerpDouble(24.0, 38.0, settle)!;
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
    }

    // Frame 3: glowing #E43415 power-on halo around the centered x.
    if (glow > 0.01) {
      final glowRadius = 22.0 + (glow * 6.0);
      canvas.drawCircle(
        diskCenter,
        glowRadius * 1.45,
        Paint()
          ..color = OxColors.accent.withValues(alpha: 0.42 * glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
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

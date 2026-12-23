import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/audio/radial_tick_player.dart';
import '../core/constants/ox_constants.dart';
import '../core/providers/providers.dart';
import '../core/theme/ox_theme.dart';

/// Ox radial gesture navigation overlay.
/// Adapted from the provided RadialNavOverlay (150ms hold in bottom 80px zone,
/// 160-degree arc, drag-angle selection, haptics via `profileProvider.hapticsEnabled`),
/// tailored to Ox's 6 destinations (Home, All Songs, Playlists, Download, All MP3, Settings).
class RadialNavOverlay extends ConsumerStatefulWidget {
  const RadialNavOverlay({
    super.key,
    this.onDestinationSelected,
  });

  final ValueChanged<int>? onDestinationSelected;

  @override
  ConsumerState<RadialNavOverlay> createState() => _RadialNavOverlayState();
}

class _RadialNavOverlayState extends ConsumerState<RadialNavOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _expandAnim;

  bool _active = false;
  Offset _centerPos = Offset.zero;
  int _selectedIndex = -1;

  Offset? _initialTouchPos;
  bool _timerActive = false;
  int? _activePointer;

  final List<_NavTarget> _targets = const [
    _NavTarget(icon: Icons.home_outlined, label: 'HOME'),
    _NavTarget(icon: Icons.music_note_outlined, label: 'ALL SONGS'),
    _NavTarget(icon: Icons.queue_music_outlined, label: 'PLAYLISTS'),
    _NavTarget(icon: Icons.download_outlined, label: 'DOWNLOAD'),
    _NavTarget(icon: Icons.library_music_outlined, label: 'ALL MP3'),
    _NavTarget(icon: Icons.tune_rounded, label: 'SETTINGS'),
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _expandAnim = CurvedAnimation(
      parent: _ctrl,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _timerActive = false;
    RadialTickPlayer.coolDown();
    _ctrl.dispose();
    super.dispose();
  }

  void _startTimer(int pointer, Offset pos) {
    _activePointer = pointer;
    _initialTouchPos = pos;
    _timerActive = true;
    Future.delayed(OxConstants.radialHoldDuration, () {
      if (!mounted) return;
      if (_timerActive &&
          _activePointer == pointer &&
          _initialTouchPos != null &&
          !_active) {
        final mq = MediaQuery.of(context);
        if (mq.viewInsets.bottom > 40) {
          _cancelTimer();
          return;
        }
        final size = mq.size;
        final bottomPad = mq.padding.bottom;
        setState(() {
          _active = true;
          ref.read(navActiveProvider.notifier).setActive(true);
          _centerPos = Offset(size.width / 2, size.height - 40 - bottomPad * 0.4);
          _selectedIndex = -1;
        });
        _ctrl.forward();
        final profile = ref.read(profileProvider);
        if (profile.hapticsEnabled) {
          HapticFeedback.heavyImpact();
        }
        if (profile.radialSoundEnabled) {
          RadialTickPlayer.warmUp();
        }
      }
    });
  }

  void _cancelTimer() {
    _timerActive = false;
    _initialTouchPos = null;
    if (!_active) {
      _activePointer = null;
    }
  }

  void _handleGlobalPointerDown(PointerDownEvent event) {
    if (_active || _activePointer != null) return;
    final mq = MediaQuery.of(context);
    if (mq.viewInsets.bottom > 40) return;
    final zoneHeight = OxConstants.radialBottomZoneHeight + mq.padding.bottom;
    if (event.position.dy > mq.size.height - zoneHeight) {
      _startTimer(event.pointer, event.position);
    }
  }

  void _handleGlobalPointerMove(PointerMoveEvent event) {
    if (_activePointer != null && event.pointer != _activePointer) return;
    if (!_active) {
      if (_initialTouchPos != null) {
        if ((event.position - _initialTouchPos!).distance >
            OxConstants.radialMoveCancelDistance) {
          _cancelTimer();
        }
      }
      return;
    }

    final delta = event.position - _centerPos;
    final dist = delta.distance;

    if (dist < OxConstants.radialDeadzoneRadius) {
      if (_selectedIndex != -1) setState(() => _selectedIndex = -1);
      return;
    }

    double angle = math.atan2(delta.dy, delta.dx) * 180 / math.pi;
    angle = (angle + 360) % 360;

    const arcWidth = OxConstants.radialArcDegrees;
    const startAngle = 270.0 - (arcWidth / 2);
    const endAngle = 270.0 + (arcWidth / 2);

    int newIndex = -1;
    if (angle >= startAngle && angle <= endAngle) {
      final relativePos = (angle - startAngle) / arcWidth;
      newIndex = (relativePos * _targets.length).floor();
      newIndex = newIndex.clamp(0, _targets.length - 1);
    }

    if (newIndex != _selectedIndex) {
      setState(() => _selectedIndex = newIndex);
      if (newIndex != -1) {
        final profile = ref.read(profileProvider);
        if (profile.hapticsEnabled) {
          HapticFeedback.selectionClick();
        }
        if (profile.radialSoundEnabled) {
          RadialTickPlayer.playTick();
        }
      }
    }
  }

  void _finishGesture(int pointer) {
    if (_activePointer != null && pointer != _activePointer) return;
    _cancelTimer();
    if (!_active) return;

    if (ref.read(profileProvider).radialSoundEnabled) {
      RadialTickPlayer.coolDown();
    }
    if (_selectedIndex != -1) {
      final targetIndex = _selectedIndex;
      ref.read(pageIndexProvider.notifier).setPage(targetIndex);
      widget.onDestinationSelected?.call(targetIndex);
    }

    _ctrl.reverse().then((_) {
      if (mounted) {
        setState(() {
          _active = false;
          _activePointer = null;
          ref.read(navActiveProvider.notifier).setActive(false);
          _selectedIndex = -1;
        });
      }
    });
  }

  void _handleGlobalPointerUp(PointerUpEvent event) =>
      _finishGesture(event.pointer);

  void _handleGlobalPointerCancel(PointerCancelEvent event) =>
      _finishGesture(event.pointer);

  @override
  Widget build(BuildContext context) {
    final currentPageIndex = ref.watch(pageIndexProvider);
    ref.watch(profileProvider);
    final mq = MediaQuery.of(context);
    final bottomPad = mq.padding.bottom;
    final keyboardVisible = mq.viewInsets.bottom > 40;

    return Positioned.fill(
      child: Listener(
        onPointerDown: _handleGlobalPointerDown,
        onPointerMove: _handleGlobalPointerMove,
        onPointerUp: _handleGlobalPointerUp,
        onPointerCancel: _handleGlobalPointerCancel,
        behavior: HitTestBehavior.translucent,
        child: Stack(
          children: [
            // Minimal subtle bottom-zone handle pill when idle (hidden under keyboard).
            if (!_active && !keyboardVisible)
              Positioned(
                left: 0,
                right: 0,
                bottom: math.max(12.0, bottomPad + 4.0),
                child: IgnorePointer(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _targets[currentPageIndex].label,
                        style: const TextStyle(
                          color: OxColors.textMuted,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        width: 38,
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: OxColors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            if (_active) ...[
              FadeTransition(
                opacity: _ctrl,
                child: GestureDetector(
                  onVerticalDragUpdate: (_) {},
                  onHorizontalDragUpdate: (_) {},
                  child: Container(
                    color: OxColors.background.withValues(alpha: 0.82),
                  ),
                ),
              ),
              Positioned(
                left: _centerPos.dx - 2,
                top: _centerPos.dy - 2,
                child: FadeTransition(
                  opacity: _ctrl,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: const BoxDecoration(
                      color: OxColors.textSecondary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              AnimatedBuilder(
                animation: _expandAnim,
                builder: (context, _) {
                  return Stack(
                    children: List.generate(_targets.length, (i) {
                      const arcRad =
                          OxConstants.radialArcDegrees * (math.pi / 180);
                      const startRad =
                          (270.0 - OxConstants.radialArcDegrees / 2) *
                              (math.pi / 180);
                      final angle =
                          startRad + (i + 0.5) * (arcRad / _targets.length);

                      final radius =
                          OxConstants.radialMenuRadius * _expandAnim.value;
                      final dx = radius * math.cos(angle);
                      final dy = radius * math.sin(angle);

                      final isSelected = _selectedIndex == i;
                      final isCurrentPage = currentPageIndex == i;

                      return Positioned(
                        left: _centerPos.dx + dx - 32,
                        top: _centerPos.dy + dy - 26,
                        child: SizedBox(
                          width: 64,
                          child: _NavItem(
                            target: _targets[i],
                            isSelected: isSelected,
                            isCurrentPage: isCurrentPage,
                            expandValue: _expandAnim.value,
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.target,
    required this.isSelected,
    required this.isCurrentPage,
    required this.expandValue,
  });

  final _NavTarget target;
  final bool isSelected;
  final bool isCurrentPage;
  final double expandValue;

  @override
  Widget build(BuildContext context) {
    final iconColor = isSelected ? OxColors.accent : OxColors.textPrimary;

    return AnimatedScale(
      duration: const Duration(milliseconds: 180),
      scale: isSelected ? 1.25 : 1.0,
      curve: Curves.easeOutBack,
      child: Opacity(
        opacity: expandValue * (isSelected ? 1.0 : (isCurrentPage ? 0.9 : 0.62)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              target.icon,
              color: iconColor,
              size: 27,
            ),
            if (isCurrentPage && !isSelected)
              Container(
                margin: const EdgeInsets.only(top: 4),
                width: 4,
                height: 4,
                decoration: const BoxDecoration(
                  color: OxColors.accent,
                  shape: BoxShape.circle,
                ),
              ),
            if (isSelected)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  target.label,
                  maxLines: 1,
                  overflow: TextOverflow.visible,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: iconColor,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavTarget {
  const _NavTarget({required this.icon, required this.label});
  final IconData icon;
  final String label;
}

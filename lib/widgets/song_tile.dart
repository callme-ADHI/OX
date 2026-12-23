import 'package:material_ui/material_ui.dart';

import '../core/theme/ox_theme.dart';
import '../data/models/song.dart';
import 'artwork_view.dart';

/// Standard Ox track row: 48x48 artwork, title, artist, trailing duration or action,
/// with optional multi-select mode checkbox and highlight state.
class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    this.onTap,
    this.onLongPress,
    this.trailing,
    this.isActive = false,
    this.showDuration = true,
    this.selectable = false,
    this.selected = false,
  });

  final Song song;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final bool isActive;
  final bool showDuration;
  final bool selectable;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      splashColor: OxColors.surfaceElevated,
      highlightColor: Colors.transparent,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        color: (selectable && selected)
            ? OxColors.accent.withValues(alpha: 0.11)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        child: Row(
          children: [
            if (selectable) ...[
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selected ? OxColors.accent : Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? OxColors.accent : OxColors.textSecondary,
                    width: 1.6,
                  ),
                ),
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: OxColors.textPrimary,
                      )
                    : null,
              ),
              const SizedBox(width: 14),
            ],
            ArtworkView(
              artworkPath: song.artworkPath,
              size: 48,
              borderRadius: 8,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isActive ? OxColors.accent : OxColors.textPrimary,
                      fontSize: 15,
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: OxColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (trailing != null)
              trailing!
            else if (showDuration && song.duration > Duration.zero)
              Text(
                formatDuration(song.duration),
                style: const TextStyle(
                  color: OxColors.textSecondary,
                  fontSize: 12.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/series_item.dart';
import '../../../state/series_providers.dart';
import '../../../state/watch_progress_providers.dart';
import '../../common/error_retry.dart' show cleanError;
import '../../common/glass_dropdown.dart';
import '../../common/poster_image.dart';
import '../../common/tv_focusable.dart';
import '../../common/watch_bar.dart';
import 'player_row_list.dart';

/// Bottom-left overlay listing the episodes of the series being played, so you
/// can switch episode — or season — without leaving the player. The on-demand
/// twin of [ChannelListOverlay].
///
/// The season selector is the same glass dropdown as the channel list's
/// category picker; each row carries a watch bar (empty / partial / full) so
/// you can see, at a glance, what you've finished and where you left off.
///
/// Every stop is a [TvFocusable] (rows, dropdown, close button): the bare
/// ListTile/IconButton the first version used had invisible focus on TV
/// (the theme zeroes `highlightColor`), which read as "not selectable".
class EpisodeListOverlay extends ConsumerStatefulWidget {
  const EpisodeListOverlay({
    super.key,
    required this.seriesId,
    required this.currentEpisodeId,
    required this.fallbackImage,
    required this.onClose,
    required this.onSelect,
    this.onMenu,
  });

  final String seriesId;
  final String? currentEpisodeId;
  final String? fallbackImage;
  final VoidCallback onClose;
  final void Function(Episode episode) onSelect;

  /// Vedi [GlassMenu.onMenu].
  final ValueChanged<MenuController?>? onMenu;

  @override
  ConsumerState<EpisodeListOverlay> createState() => _EpisodeListOverlayState();
}

class _EpisodeListOverlayState extends ConsumerState<EpisodeListOverlay> {
  int? _season;

  int? _seasonOf(SeriesDetail detail, String? episodeId) {
    if (episodeId == null) return null;
    for (final entry in detail.episodesBySeason.entries) {
      if (entry.value.any((e) => e.id == episodeId)) return entry.key;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final panelW = (size.width * 0.9).clamp(260.0, 460.0);
    // Sit above the bottom controls (bottomOffset) and below the top bar.
    const bottomOffset = 140.0;
    final panelH = (size.height - bottomOffset - 96).clamp(220.0, 560.0);

    final detailAsync = ref.watch(seriesDetailProvider(widget.seriesId));
    // Rebuild the tiles' watch bars as progress is saved while playing.
    ref.watch(watchProgressProvider);
    final progressBy = ref.read(watchProgressProvider.notifier);

    return Positioned.fill(
      child: Stack(
        children: [
          // Tap outside the panel to dismiss.
          Positioned.fill(
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onClose),
          ),
          Positioned(
            left: 12,
            bottom: bottomOffset,
            width: panelW,
            height: panelH,
            child: detailAsync.when(
              loading: () => _panel(const Center(child: CircularProgressIndicator())),
              error: (e, _) => _panel(Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(cleanError(e),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSecondary)),
                ),
              )),
              data: (detail) {
                final seasons = detail.episodesBySeason.keys.toList()..sort();
                if (seasons.isEmpty) {
                  return _panel(const Center(
                    child: Text('Nessun episodio.',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ));
                }
                // Open on the season of the episode being watched; fall back to
                // the first if it's not found (or nothing is playing yet).
                _season ??= _seasonOf(detail, widget.currentEpisodeId) ?? seasons.first;
                final season = seasons.contains(_season) ? _season! : seasons.first;
                final episodes = detail.episodesBySeason[season] ?? const <Episode>[];

                return _panel(Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header: season dropdown (same as the channel list's) + close.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: GlassDropdown<int>(
                              value: season,
                              expand: true,
                              leadingIcon: Icons.subscriptions_outlined,
                              onMenu: widget.onMenu,
                              onChanged: (s) => setState(() => _season = s),
                              items: [
                                for (final s in seasons)
                                  GlassDropdownEntry<int>(
                                    value: s,
                                    label: 'Stagione $s',
                                    trailing: '${detail.episodesBySeason[s]!.length} ep.',
                                  ),
                              ],
                            ),
                          ),
                          TvIconButton(
                            tooltip: 'Chiudi',
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: widget.onClose,
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    if (episodes.isNotEmpty)
                      Expanded(
                        child: PlayerRowList(
                          key: ValueKey(season),
                          name: 'episodes',
                          count: episodes.length,
                          idAt: (i) => episodes[i].id,
                          currentId: widget.currentEpisodeId,
                          rowHeight: 88,
                          onTap: (i) => widget.onSelect(episodes[i]),
                          itemBuilder: (i, {required current}) =>
                              _row(episodes[i], progressBy, current: current),
                        ),
                      ),
                  ],
                ));
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(Episode e, WatchProgressNotifier progressBy, {required bool current}) {
    final progress = progressBy.forEpisode(widget.seriesId, e.id);
    return ListTile(
      // Uniform row height (and top-aligned thumbnail) whether or not there's a
      // "left off at" line.
      isThreeLine: true,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 64,
          height: 40,
          child: PosterImage(
            url: e.imageUrl ?? widget.fallbackImage,
            fallback: const ColoredBox(
              color: AppColors.surface,
              child: Icon(Icons.play_circle_outline, color: Colors.white54, size: 20),
            ),
          ),
        ),
      ),
      title: Text(
        '${e.episodeNum}. ${e.title}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: current ? Colors.white : AppColors.textPrimary,
          fontWeight: current ? FontWeight.w700 : FontWeight.normal,
        ),
      ),
      // "La classica barra sotto": how much of the episode you've watched, with
      // where you left off or "Visto".
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            WatchBar(fraction: progress?.fraction ?? 0),
            const SizedBox(height: 3),
            Text(
              current
                  ? 'In riproduzione'
                  : progress == null
                      ? ''
                      : progress.finished
                          ? 'Visto'
                          : 'Lasciato a ${formatHms(Duration(milliseconds: progress.positionMs))}',
              style: TextStyle(
                color: current ? Colors.white : AppColors.textSecondary,
                fontSize: 11,
                fontWeight: current ? FontWeight.w700 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
      trailing: current ? const Icon(Icons.equalizer, color: Colors.white, size: 18) : null,
    );
  }

  Widget _panel(Widget child) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      // ListTile paints its selected background on the nearest Material: give
      // it a transparent one INSIDE the decorated panel (without it, Flutter
      // asserts in debug and the selected highlight can vanish).
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

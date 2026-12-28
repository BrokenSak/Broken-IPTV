import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/xtream_category.dart';
import '../../../state/live_providers.dart';
import '../../../state/search_providers.dart';
import '../../common/error_retry.dart' show cleanError;
import '../../common/glass_dropdown.dart';
import '../../common/poster_image.dart';
import '../../common/tv_focusable.dart';
import 'player_row_list.dart';

/// Bottom-left overlay listing live channels so you can zap without leaving the
/// player. It also lets you navigate between categories. A tap on the dim area
/// closes it; picking a channel switches playback in place.
///
/// Every stop is a [TvFocusable] (rows, category dropdown, close button): the
/// bare ListTile/IconButton the first version used had invisible focus on TV
/// (the theme zeroes `highlightColor`), which read as "not selectable".
class ChannelListOverlay extends ConsumerStatefulWidget {
  const ChannelListOverlay({
    super.key,
    required this.currentStreamId,
    required this.onClose,
    required this.onSelect,
    this.onMenu,
  });

  final String? currentStreamId;
  final VoidCallback onClose;
  final void Function(String streamId, String name) onSelect;

  /// Vedi [GlassMenu.onMenu].
  final ValueChanged<MenuController?>? onMenu;

  @override
  ConsumerState<ChannelListOverlay> createState() => _ChannelListOverlayState();
}

class _ChannelListOverlayState extends ConsumerState<ChannelListOverlay> {
  // null = "Tutti i canali" (all channels across categories).
  String? _catId;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final panelW = (size.width * 0.9).clamp(260.0, 420.0);
    // Sit above the bottom controls (bottomOffset) and below the top bar.
    const bottomOffset = 140.0;
    final panelH = (size.height - bottomOffset - 96).clamp(220.0, 560.0);

    // Always read the full channel list and filter by category on the device:
    // some panels ignore category_id and return an empty per-category list (see
    // the note in live_tv's _ChannelGrid), which left the overlay blank.
    final channelsAsync = ref.watch(allChannelsProvider);
    final hidden = ref.watch(hiddenLiveCategoriesProvider);
    final cats = [
      if (hidden != null)
        for (final c
            in ref.watch(liveCategoriesProvider).value ?? const <XtreamCategory>[])
          if (!hidden.contains(c.id)) c,
    ];
    // Una categoria nascosta mentre l'elenco è aperto (il gruppo adulti si è
    // richiuso) non resta a schermo.
    final catId = cats.any((c) => c.id == _catId) ? _catId : null;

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
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
              ),
              // ListTile paints its selected background on the nearest
              // Material: give it a transparent one INSIDE the decorated panel
              // (without it, Flutter asserts in debug and the selected
              // highlight can vanish).
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header: category dropdown (categories can be many) + close.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: GlassDropdown<String?>(
                              value: catId,
                              expand: true,
                              onMenu: widget.onMenu,
                              onChanged: (id) => setState(() => _catId = id),
                              items: [
                                const GlassDropdownEntry<String?>(
                                  value: null,
                                  label: 'Tutti i canali',
                                ),
                                for (final c in cats)
                                  GlassDropdownEntry<String?>(value: c.id, label: c.name),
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
                    Expanded(
                      child: channelsAsync.when(
                        data: (all) {
                          // Finché non si sa cosa nascondere non si mostra niente.
                          if (hidden == null) {
                            return const Center(child: CircularProgressIndicator());
                          }
                          final list = all
                              .where((c) =>
                                  !hidden.contains(c.categoryId) &&
                                  (catId == null || c.categoryId == catId))
                              .toList();
                          if (list.isEmpty) {
                            return const Center(
                              child: Text('Nessun canale.',
                                  style: TextStyle(color: AppColors.textSecondary)),
                            );
                          }
                          return PlayerRowList(
                            key: ValueKey(catId),
                            name: 'channels',
                            count: list.length,
                            idAt: (i) => list[i].streamId,
                            currentId: widget.currentStreamId,
                            rowHeight: 56,
                            onTap: (i) => widget.onSelect(list[i].streamId, list[i].name),
                            itemBuilder: (i, {required current}) => ListTile(
                              dense: true,
                              leading: SizedBox(
                                width: 42,
                                height: 42,
                                child: PosterImage(
                                  url: list[i].logoUrl,
                                  fit: BoxFit.contain,
                                  loading: const SizedBox.shrink(),
                                  fallback: const Icon(Icons.tv, color: Colors.white54),
                                ),
                              ),
                              title: Text(
                                list[i].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: current ? Colors.white : AppColors.textPrimary,
                                  fontWeight: current ? FontWeight.w700 : FontWeight.normal,
                                ),
                              ),
                              subtitle: current
                                  ? const Text(
                                      'In riproduzione',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )
                                  : null,
                              trailing: current
                                  ? const Icon(Icons.equalizer, color: Colors.white, size: 18)
                                  : null,
                            ),
                          );
                        },
                        loading: () => const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(cleanError(e),
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppColors.textSecondary)),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

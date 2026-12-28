import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui_mode.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../data/models/favorite_item.dart';
import '../../../state/adult_gate.dart';
import '../../../state/favorites_providers.dart';
import '../../../state/live_providers.dart';
import '../../../state/search_providers.dart';
import '../../../state/profile_providers.dart';
import '../../common/catalog_scaffold.dart';
import '../../common/error_retry.dart';
import '../../common/favorite_button.dart';
import '../../common/grid_metrics.dart';
import '../../common/lista_in_attesa.dart';
import '../../common/poster_image.dart';
import '../../common/tv_focusable.dart';

class LiveTvScreen extends ConsumerStatefulWidget {
  const LiveTvScreen({super.key});

  @override
  ConsumerState<LiveTvScreen> createState() => _LiveTvScreenState();
}

class _LiveTvScreenState extends ConsumerState<LiveTvScreen> {
  // Live TV opens on Preferiti by default (user request).
  String? _selectedCategoryId = kFavoritesCategoryId;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final profileId = ref.watch(selectedProfileIdProvider);
    if (profileId == null) {
      return CatalogScaffold(
        title: 'TV',
        onSearch: (q) {},
        body: Center(
          // One D-pad stop with a visible (black-on-white) ring; the inner
          // button is not a second focus stop.
          child: TvFocusable(
            borderRadius: 14,
            autofocus: true,
            onTap: () => context.push('/settings'),
            child: ExcludeFocus(
              child: ElevatedButton(
                onPressed: () => context.push('/settings'),
                child: const Text('Seleziona una playlist dalle Impostazioni'),
              ),
            ),
          ),
        ),
      );
    }

    if (_query.isNotEmpty) {
      return CatalogScaffold(
        title: 'TV',
        initialQuery: _query,
        onSearch: (q) => setState(() => _query = q),
        body: _SearchResults(query: _query),
      );
    }

    final categories = ref.watch(liveCategoriesProvider);
    // Il conteggio passa dal cancello come la lista: il numero scritto nella
    // barra non deve tradire quello che il filtro sta nascondendo.
    final gate = ref.watch(liveGateProvider);
    final nPreferiti = ref
        .watch(favoritesProvider)
        .where((f) => f.type == FavoriteType.live && gate.ammette(f.id))
        .length;
    final selected = visibleCategory(
        ref, _selectedCategoryId, categories.value ?? const [], fallback: kFavoritesCategoryId);
    return CatalogScaffold(
      title: 'TV',
      onSearch: (q) => setState(() => _query = q),
      categoria: categoriaScelta(
        id: selected,
        categorie: categories.value ?? const [],
        conteggi: ref.watch(liveCategoryCountsProvider).value ?? const {},
        preferiti: nPreferiti,
      ),
      body: categories.when(
        data: (cats) {
          final counts = ref.watch(liveCategoryCountsProvider).value ?? const {};
          return Row(
            children: [
              CategorySidebar(
                categories: cats,
                selectedId: selected,
                counts: counts,
                favoritesCount: nPreferiti,
                onSelect: (id) => setState(() => _selectedCategoryId = id),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: selected == kFavoritesCategoryId
                    ? const _LiveFavorites()
                    : _ChannelGrid(categoryId: selected),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => ErrorRetry(
          message: cleanError(error),
          onRetry: () => ref.invalidate(xtreamSessionProvider),
        ),
      ),
    );
  }
}

/// Shared channel grid (tile size from [GridMetrics]: denser on Android).
GridView _channelGridView({
  required int itemCount,
  required Widget Function(BuildContext, int) itemBuilder,
}) {
  return GridView.builder(
    padding: EdgeInsets.all(GridMetrics.gridPadding),
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: GridMetrics.channelExtent,
      mainAxisSpacing: GridMetrics.spacing,
      crossAxisSpacing: GridMetrics.spacing,
      childAspectRatio: GridMetrics.channelRatio,
    ),
    itemCount: itemCount,
    itemBuilder: itemBuilder,
  );
}

class _LiveFavorites extends ConsumerWidget {
  const _LiveFavorites();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gate = ref.watch(liveGateProvider);
    final tutti =
        ref.watch(favoritesProvider).where((f) => f.type == FavoriteType.live).toList();
    final favs = tutti.where((f) => gate.ammette(f.id)).toList();
    if (favs.isEmpty) {
      // Vuoto perché non c'è niente, o perché non sappiamo ancora cosa sono?
      if (tutti.any((f) => gate.incerto(f.id))) {
        return ListaInAttesa(fallito: gate.catalogoFallito);
      }
      return Center(
        child: Text(isTvMode()
            ? 'Nessun canale preferito. Tieni premuto OK su un canale per aggiungerlo.'
            : 'Nessun canale preferito. Tocca il cuore su un canale.'),
      );
    }
    return _channelGridView(
      itemCount: favs.length,
      itemBuilder: (context, index) {
        final f = favs[index];
        return _ChannelTile(
          channel: Channel(streamId: f.id, name: f.name, categoryId: '', logoUrl: f.imageUrl),
        );
      },
    );
  }
}

class _SearchResults extends ConsumerWidget {
  const _SearchResults({required this.query});
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(channelSearchProvider(query)).when(
      data: (found) {
        if (found.isEmpty) return const Center(child: Text('Nessun canale trovato.'));
        return _channelGridView(
          itemCount: found.length,
          itemBuilder: (context, index) => _ChannelTile(channel: found[index]),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetry(
        message: cleanError(error),
        onRetry: () => ref.invalidate(xtreamSessionProvider),
      ),
    );
  }
}

class _ChannelGrid extends ConsumerWidget {
  const _ChannelGrid({required this.categoryId});

  final String categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Filter the full channel list (already fetched for counts/search) by
    // category ON THE DEVICE, instead of asking the panel for
    // get_live_streams&category_id=X. Some panels serve the category list and
    // the full stream list fine but answer that per-category call with an empty
    // (or blocked) response — which showed up as "categories load but no
    // channels". Client-side filtering is also one network call fewer, and an
    // error now surfaces a retry instead of a silent empty grid.
    final channels = ref.watch(allChannelsProvider);

    return channels.when(
      data: (all) {
        final list = all.where((c) => c.categoryId == categoryId).toList();
        if (list.isEmpty) {
          return const Center(child: Text('Nessun canale in questa categoria.'));
        }
        return _channelGridView(
          itemCount: list.length,
          itemBuilder: (context, index) => _ChannelTile(channel: list[index]),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetry(
        message: cleanError(error),
        onRetry: () => ref.invalidate(xtreamSessionProvider),
      ),
    );
  }
}

class _ChannelTile extends ConsumerWidget {
  const _ChannelTile({required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TvFocusable(
      onLongPress: longPressFavorite(
        ref,
        FavoriteItem(
          type: FavoriteType.live,
          id: channel.streamId,
          name: channel.name,
          imageUrl: channel.logoUrl,
        ),
      ),
      onTap: () {
        final url = ref.read(liveRepositoryProvider).value?.streamUrl(channel.streamId);
        context.push(
          Uri(path: '/player', queryParameters: {
            'url': ?url,
            'isLive': '1',
            'streamId': channel.streamId,
            'name': channel.name,
          }).toString(),
        );
      },
      child: Card(
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: PosterImage(
                      url: channel.logoUrl,
                      fit: BoxFit.contain,
                      loading: const SizedBox.shrink(),
                      fallback:
                          const Icon(Icons.tv, size: 40, color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  _ChannelEpg(streamId: channel.streamId, channelName: channel.name),
                ],
              ),
            ),
            // On TV this renders as a non-focusable badge (see FavoriteButton).
            Positioned(
              top: 0,
              right: 0,
              child: FavoriteButton(
                type: FavoriteType.live,
                id: channel.streamId,
                name: channel.name,
                imageUrl: channel.logoUrl,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Current EPG program shown under a live channel (o il prossimo, se in questo
/// momento la guida non dà niente).
class _ChannelEpg extends ConsumerWidget {
  const _ChannelEpg({required this.streamId, required this.channelName});

  final String streamId;
  final String channelName;


  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final epg = ref.watch(shortEpgProvider(streamId)).value;
    // No EPG available (or still loading): don't reserve any empty space below.
    if (epg == null || epg.isEmpty) return const SizedBox.shrink();
    ref.watch(minuteProvider);
    final current = programNow(epg, channelName, orNext: true);
    if (current == null) return const SizedBox.shrink();

    String two(int n) => n.toString().padLeft(2, '0');
    String time(DateTime t) => '${two(t.hour)}:${two(t.minute)}';
    final total = current.end.difference(current.start).inSeconds;
    final elapsed = DateTime.now().difference(current.start).inSeconds;
    final fraction = total > 0 ? (elapsed / total).clamp(0.0, 1.0) : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          current.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textPrimary, fontSize: 11, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(
          '${time(current.start)} - ${time(current.end)}',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 10),
        ),
        const SizedBox(height: 3),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 3,
            backgroundColor: Colors.white.withValues(alpha: 0.15),
            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
          ),
        ),
      ],
    );
  }
}

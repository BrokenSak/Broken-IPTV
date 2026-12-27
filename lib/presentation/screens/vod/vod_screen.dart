import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui_mode.dart';
import '../../../data/models/xtream_category.dart';
import '../../../data/models/favorite_item.dart';
import '../../../data/models/vod_item.dart';
import '../../../state/favorites_providers.dart';
import '../../../state/live_providers.dart' show xtreamSessionProvider;
import '../../../state/adult_gate.dart';
import '../../../state/catalog_sort.dart';
import '../../../state/search_providers.dart';
import '../../../state/resume.dart';
import '../../../state/vod_providers.dart';
import '../../../state/watch_progress_providers.dart';
import '../../common/poster_image.dart';
import '../../common/app_dialogs.dart';
import '../../common/catalog_scaffold.dart';
import '../../common/error_retry.dart';
import '../../common/favorite_button.dart';
import '../../common/grid_metrics.dart';
import '../../common/lista_in_attesa.dart';
import '../../common/remove_button.dart';
import '../../common/sort_button.dart';
import '../../common/tv_focusable.dart';
import '../../common/watch_bar.dart';
import '../../common/watched_badge.dart';

class VodScreen extends ConsumerStatefulWidget {
  const VodScreen({super.key});

  @override
  ConsumerState<VodScreen> createState() => _VodScreenState();
}

class _VodScreenState extends ConsumerState<VodScreen> {
  // Film opens on "Continua a guardare" by default (user request).
  String? _selectedCategoryId = kContinueCategoryId;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    if (_query.isNotEmpty) {
      return CatalogScaffold(
        title: 'Film',
        initialQuery: _query,
        onSearch: (q) => setState(() => _query = q),
        body: _VodSearchResults(query: _query),
      );
    }

    final categories = ref.watch(vodCategoriesProvider);
    // Serve anche FUORI dal body: la riga in alto vive nella barra, non nel
    // corpo, e deve sapere su cosa siamo fermi.
    final catsOra = categories.value ?? const <XtreamCategory>[];
    final contiOra = ref.watch(vodCategoryCountsProvider).value ?? const {};
    final adultiOra = {for (final c in catsOra) if (isAdultCategory(c.name)) c.id};
    final totaleOra = contiOra.entries
        .where((e) => !adultiOra.contains(e.key))
        .fold<int>(0, (a, e) => a + e.value);
    // I due conteggi passano dal cancello come le liste: il numero scritto
    // nella barra non deve tradire quello che il filtro sta nascondendo.
    final gate = ref.watch(vodGateProvider);
    final nPreferiti = ref
        .watch(favoritesProvider)
        .where((f) => f.type == FavoriteType.vod && gate.ammette(f.id))
        .length;
    final nContinua = ref.watch(watchProgressProvider).isEmpty
        ? 0
        : ref
            .read(watchProgressRepositoryProvider)
            .continueMovies()
            .where((p) => gate.ammette(p.vodId))
            .length;
    final selected =
        visibleCategory(ref, _selectedCategoryId, catsOra, fallback: kContinueCategoryId);
    return CatalogScaffold(
      title: 'Film',
      onSearch: (q) => setState(() => _query = q),
      action: SortButton(provider: vodSortProvider),
      categoria: categoriaScelta(
        id: selected,
        categorie: catsOra,
        conteggi: contiOra,
        preferiti: nPreferiti,
        continua: nContinua,
        tutti: totaleOra,
        recenti: totaleOra > 100 ? 100 : totaleOra,
      ),
      body: categories.when(
        data: (cats) {
          final counts = ref.watch(vodCategoryCountsProvider).value ?? const {};
          final adultCatIds = {for (final c in cats) if (isAdultCategory(c.name)) c.id};
          final total = counts.entries
              .where((e) => !adultCatIds.contains(e.key))
              .fold<int>(0, (a, e) => a + e.value);
          return Row(
            children: [
              CategorySidebar(
                categories: cats,
                selectedId: selected,
                counts: counts,
                showContinue: true,
                showAll: true,
                showRecent: true,
                allCount: total,
                recentCount: total > 100 ? 100 : total,
                favoritesCount: nPreferiti,
                continueCount: nContinua,
                onSelect: (id) => setState(() => _selectedCategoryId = id),
              ),
              const VerticalDivider(width: 1),
              // adultCatIds arriva da qui, già pronto: se le viste d'insieme
              // se lo andassero a prendere da sole ci sarebbe un fotogramma
              // in cui non lo sanno ancora, e in quel fotogramma c'è il porno.
              Expanded(child: _content(selected, adultCatIds)),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => ErrorRetry(
          message: cleanError(error),
          onRetry: () {
            ref.invalidate(xtreamSessionProvider);
            ref.invalidate(vodRepositoryProvider);
            ref.invalidate(vodCategoriesProvider);
          },
        ),
      ),
    );
  }

  Widget _content(String selected, Set<String> adultCatIds) {
    switch (selected) {
      case kContinueCategoryId:
        return const _VodContinue();
      case kFavoritesCategoryId:
        return const _VodFavorites();
      case kAllCategoryId:
        return _VodAll(adultCats: adultCatIds);
      case kRecentCategoryId:
        return _VodRecent(adultCats: adultCatIds);
      default:
        return _VodGrid(categoryId: selected);
    }
  }

}

Widget _posterGrid(List<VodItem> items) {
  return GridView.builder(
    padding: EdgeInsets.all(GridMetrics.gridPadding),
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: GridMetrics.posterExtent,
      mainAxisSpacing: GridMetrics.spacing,
      crossAxisSpacing: GridMetrics.spacing,
      childAspectRatio: GridMetrics.posterRatio,
    ),
    itemCount: items.length,
    itemBuilder: (context, index) => _VodPoster(item: items[index]),
  );
}

class _VodContinue extends ConsumerWidget {
  const _VodContinue();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(watchProgressProvider);
    final gate = ref.watch(vodGateProvider);
    final tutti = ref.read(watchProgressRepositoryProvider).continueMovies();
    final items = tutti.where((p) => gate.ammette(p.vodId)).toList();
    if (items.isEmpty) {
      // Vuoto perché non c'è niente, o vuoto perché non sappiamo ancora cosa
      // sono? Nel dubbio si aspetta invece di dire una bugia.
      if (tutti.any((p) => gate.incerto(p.vodId))) {
        return ListaInAttesa(fallito: gate.catalogoFallito);
      }
      return const Center(child: Text('Niente da riprendere. Guarda un film per vederlo qui.'));
    }
    return GridView.builder(
      padding: EdgeInsets.all(GridMetrics.gridPadding),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: GridMetrics.posterExtent,
        mainAxisSpacing: GridMetrics.spacing,
        crossAxisSpacing: GridMetrics.spacing,
        childAspectRatio: GridMetrics.continueVodRatio,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final p = items[index];
        return TvFocusable(
          // Android/TV: long-press opens the add-to-favorites / remove sheet.
          // Windows: disabled (null) — the × button removes instead.
          onLongPress: longPressContinueOptions(
            context,
            ref,
            FavoriteItem(type: FavoriteType.vod, id: p.vodId!, name: p.name, imageUrl: p.imageUrl),
            () => ref.read(watchProgressProvider.notifier).remove(p.key),
          ),
          onTap: () => openResume(context, ref, p),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox.expand(
                        child: PosterImage(
                          url: p.imageUrl,
                          fallback: const _PosterFallback(),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: RemoveButton(
                        onRemove: () => _confirmRemoveVod(context, ref, p.key, p.name),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              WatchBar(fraction: p.fraction),
              const SizedBox(height: 4),
              Text(
                p.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
              ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> _confirmRemoveVod(BuildContext context, WidgetRef ref, String key, String name) async {
  final ok = await showAppConfirmDialog(
    context,
    title: 'Rimuovere da Continua a guardare?',
    message: '"$name" verrà rimosso da Continua a guardare.',
    confirmLabel: 'Rimuovi',
  );
  if (ok) {
    await ref.read(watchProgressProvider.notifier).remove(key);
  }
}

class _VodFavorites extends ConsumerWidget {
  const _VodFavorites();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gate = ref.watch(vodGateProvider);
    final tutti =
        ref.watch(favoritesProvider).where((f) => f.type == FavoriteType.vod).toList();
    final favs = tutti.where((f) => gate.ammette(f.id)).toList();
    if (favs.isEmpty) {
      if (tutti.any((f) => gate.incerto(f.id))) {
        return ListaInAttesa(fallito: gate.catalogoFallito);
      }
      return Center(
        child: Text(isTvMode()
            ? 'Nessun film preferito. Tieni premuto OK su un film per aggiungerlo.'
            : 'Nessun film preferito. Tocca il cuore su un film.'),
      );
    }
    return _posterGrid(
      favs.map((f) => VodItem(streamId: f.id, name: f.name, categoryId: '', posterUrl: f.imageUrl)).toList(),
    );
  }
}

class _VodAll extends ConsumerWidget {
  const _VodAll({required this.adultCats});

  final Set<String> adultCats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(sortedVodProvider);
    return all.when(
      data: (items) {
        final visible = items.where((i) => !adultCats.contains(i.categoryId)).toList();
        return visible.isEmpty
            ? const Center(child: Text('Nessun film.'))
            : _posterGrid(visible);
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetry(
        message: cleanError(error),
        onRetry: () => ref.invalidate(allVodProvider),
      ),
    );
  }
}

class _VodRecent extends ConsumerWidget {
  const _VodRecent({required this.adultCats});

  final Set<String> adultCats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(allVodProvider);
    return all.when(
      data: (items) {
        final sorted = items.where((i) => !adultCats.contains(i.categoryId)).toList()
          ..sort((a, b) {
            final byAdded = b.added.compareTo(a.added);
            if (byAdded != 0) return byAdded;
            return (int.tryParse(b.streamId) ?? 0).compareTo(int.tryParse(a.streamId) ?? 0);
          });
        final recent = sorted.take(100).toList();
        if (recent.isEmpty) return const Center(child: Text('Nessun film.'));
        return _posterGrid(recent);
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetry(
        message: cleanError(error),
        onRetry: () => ref.invalidate(allVodProvider),
      ),
    );
  }
}

class _VodSearchResults extends ConsumerWidget {
  const _VodSearchResults({required this.query});
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(sortedVodProvider);
    final hidden = ref.watch(hiddenVodCategoriesProvider);
    return all.when(
      data: (items) {
        final q = query.toLowerCase();
        final filtered = items.where((m) => !hidden.contains(m.categoryId) && m.name.toLowerCase().contains(q)).toList();
        if (filtered.isEmpty) return const Center(child: Text('Nessun film trovato.'));
        return _posterGrid(filtered);
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetry(
        message: cleanError(error),
        onRetry: () => ref.invalidate(allVodProvider),
      ),
    );
  }
}

class _VodGrid extends ConsumerWidget {
  const _VodGrid({required this.categoryId});

  final String categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Filter the full catalog client-side (see the note in live_tv's
    // _ChannelGrid): panels that ignore category_id on get_vod_streams return
    // an empty per-category list, so the category looked empty. The full list
    // is already fetched for the counts.
    final all = ref.watch(sortedVodProvider);

    return all.when(
      data: (items) {
        final list = items.where((i) => i.categoryId == categoryId).toList();
        if (list.isEmpty) {
          return const Center(child: Text('Nessun film in questa categoria.'));
        }
        return _posterGrid(list);
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ErrorRetry(
        message: cleanError(error),
        onRetry: () => ref.invalidate(allVodProvider),
      ),
    );
  }
}

class _VodPoster extends ConsumerWidget {
  const _VodPoster({required this.item});

  final VodItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TvFocusable(
      onLongPress: longPressFavorite(
        ref,
        FavoriteItem(type: FavoriteType.vod, id: item.streamId, name: item.name, imageUrl: item.posterUrl),
      ),
      onTap: () => context.push('/vod/${item.streamId}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.expand(
                    child: item.posterUrl != null
                        ? CachedNetworkImage(
                            imageUrl: item.posterUrl!,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) => const _PosterFallback(),
                          )
                        : const _PosterFallback(),
                  ),
                ),
                Positioned(top: 0, left: 0, child: WatchedBadge(vodId: item.streamId)),
                // On TV this renders as a non-focusable badge (see FavoriteButton).
                Positioned(
                  top: 0,
                  right: 0,
                  child: FavoriteButton(
                    type: FavoriteType.vod,
                    id: item.streamId,
                    name: item.name,
                    imageUrl: item.posterUrl,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
          ),
        ],
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      alignment: Alignment.center,
      child: const Icon(Icons.movie_outlined, size: 32, color: AppColors.textSecondary),
    );
  }
}

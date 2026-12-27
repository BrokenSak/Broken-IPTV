import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/favorite_item.dart';
import '../../../data/models/watch_progress.dart';
import '../../../state/adult_gate.dart';
import '../../../state/home_providers.dart';
import '../../../state/resume.dart';
import '../../../state/watch_progress_providers.dart';
import '../../common/favorite_button.dart';
import '../../common/grid_metrics.dart';
import '../../common/poster_image.dart';
import '../../common/tv_focusable.dart';
import '../../common/watch_bar.dart';

/// "Continua a guardare", film e serie insieme, dal più recente.
class ContinueRow extends ConsumerWidget {
  const ContinueRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(watchProgressProvider);
    final vodGate = ref.watch(vodGateProvider);
    final seriesGate = ref.watch(seriesGateProvider);
    final repo = ref.read(watchProgressRepositoryProvider);
    final items = [
      ...repo.continueMovies().where((p) => vodGate.ammette(p.vodId)),
      ...repo.continueSeries().where((p) => seriesGate.ammette(p.seriesId)),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (items.isEmpty) return const SizedBox.shrink();

    return _PosterRow(
      title: 'Continua a guardare',
      count: items.length < kHomeRowMax ? items.length : kHomeRowMax,
      itemBuilder: (context, index) {
        final p = items[index];
        final isSeries = p.kind == WatchKind.series;
        return _PosterTile(
          isSeries: isSeries,
          title: p.name,
          posterUrl: p.imageUrl,
          progress: p.fraction,
          onTap: () => openResume(context, ref, p),
          onLongPress: longPressContinueOptions(
            context,
            ref,
            FavoriteItem(
              type: isSeries ? FavoriteType.series : FavoriteType.vod,
              id: isSeries ? p.seriesId! : p.vodId!,
              name: p.name,
              imageUrl: p.imageUrl,
            ),
            () => isSeries
                ? ref.read(watchProgressProvider.notifier).removeSeries(p.seriesId!)
                : ref.read(watchProgressProvider.notifier).remove(p.key),
          ),
        );
      },
    );
  }
}

/// Una riga di consigli.
class RecommendationRow extends ConsumerWidget {
  const RecommendationRow({super.key, required this.row});

  final HomeRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _PosterRow(
      title: row.title,
      count: row.cards.length,
      itemBuilder: (context, index) {
        final card = row.cards[index];
        return _PosterTile(
          isSeries: card.isSeries,
          title: card.title,
          posterUrl: card.posterUrl,
          onTap: () => context.push('/${card.isSeries ? 'series' : 'vod'}/${card.id}'),
          onLongPress: longPressFavorite(
            ref,
            FavoriteItem(
              type: card.isSeries ? FavoriteType.series : FavoriteType.vod,
              id: card.id,
              name: card.title,
              imageUrl: card.posterUrl,
            ),
          ),
        );
      },
    );
  }
}

class _PosterRow extends StatelessWidget {
  const _PosterRow({required this.title, required this.count, required this.itemBuilder});

  final String title;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  /// Lo spazio dell'anello del telecomando, che sporge dal riquadro.
  static double get _margin => TvFocusable.ringSpace + 6;

  @override
  Widget build(BuildContext context) {
    final width = GridMetrics.posterExtent;
    // Copertina 2:3, poi barra e una riga di titolo (che cresce col testo).
    final height = width * 1.5 + 14 + MediaQuery.textScalerOf(context).scale(20);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        SizedBox(
          height: height + _margin * 2,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: _margin),
            itemCount: count,
            separatorBuilder: (_, _) => SizedBox(width: GridMetrics.spacing),
            itemBuilder: (context, index) =>
                SizedBox(width: width, child: itemBuilder(context, index)),
          ),
        ),
      ],
    );
  }
}

class _PosterTile extends StatelessWidget {
  const _PosterTile({
    required this.isSeries,
    required this.title,
    required this.posterUrl,
    required this.onTap,
    this.onLongPress,
    this.progress,
  });

  final bool isSeries;
  final String title;
  final String? posterUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.expand(
                child: PosterImage(
                  url: posterUrl,
                  fallback: Container(
                    color: AppColors.surface,
                    alignment: Alignment.center,
                    child: Icon(
                      isSeries ? Icons.video_library_outlined : Icons.movie_outlined,
                      size: 32,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 4),
            WatchBar(fraction: progress!),
          ],
          const SizedBox(height: 4),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

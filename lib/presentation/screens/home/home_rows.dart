import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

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
            announce: context,
          ),
        );
      },
    );
  }
}

class _PosterRow extends StatefulWidget {
  const _PosterRow({required this.title, required this.count, required this.itemBuilder});

  final String title;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_PosterRow> createState() => _PosterRowState();
}

class _PosterRowState extends State<_PosterRow> {
  final _scroll = ScrollController();

  /// Lo spazio dell'anello del telecomando, che sporge dal riquadro.
  static double get _margin => TvFocusable.ringSpace + 6;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _page(int direction) {
    final p = _scroll.position;
    _scroll.animateTo(
      (p.pixels + direction * p.viewportDimension * 0.8).clamp(0.0, p.maxScrollExtent),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = GridMetrics.posterExtent;
    // Copertina 2:3, poi barra e una riga di titolo (che cresce col testo).
    final height = width * 1.5 + 14 + MediaQuery.textScalerOf(context).scale(20);
    final row = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
              ),
              // Col mouse una riga orizzontale non scorre: la rotella muove la
              // pagina.
              if (Platform.isWindows)
                for (final (icon, name, direction) in const [
                  (Icons.chevron_left, 'Precedenti', -1),
                  (Icons.chevron_right, 'Successivi', 1),
                ])
                  ExcludeFocus(
                    child: IconButton(
                      icon: Icon(icon),
                      tooltip: name,
                      color: AppColors.textSecondary,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _page(direction),
                    ),
                  ),
            ],
          ),
        ),
        SizedBox(
          height: height + _margin * 2,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: _margin),
              itemCount: widget.count,
              separatorBuilder: (_, _) => SizedBox(width: GridMetrics.spacing),
              itemBuilder: (context, index) =>
                  SizedBox(width: width, child: widget.itemBuilder(context, index)),
            ),
          ),
        ),
      ],
    );
    // Risalendo col telecomando si scorre quanto basta a vedere il riquadro, e
    // il titolo della riga resterebbe fuori.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (inside) {
        if (inside) {
          Scrollable.ensureVisible(context,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }
      },
      child: row,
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

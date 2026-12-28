import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../state/live_providers.dart';
import '../../../state/search_providers.dart';
import '../../common/error_retry.dart';
import '../../common/poster_image.dart';
import '../../common/tv_focusable.dart';
import '../../common/tv_text_field.dart';

/// Quanti risultati per tipo si vedono subito: cercando "sport" i canali sono
/// migliaia, e col telecomando i film sotto non si raggiungerebbero mai.
const _kFirst = 20;

class _Result extends StatelessWidget {
  const _Result({
    required this.title,
    required this.imageUrl,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String? imageUrl;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 46,
            height: 46,
            child: PosterImage(
              url: imageUrl,
              loading: const ColoredBox(color: AppColors.surface),
              fallback: Container(
                color: AppColors.surface,
                alignment: Alignment.center,
                child: Icon(icon, color: AppColors.textSecondary, size: 22),
              ),
            ),
          ),
        ),
        title: Text(title),
      ),
    );
  }
}

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';

  /// Le sezioni aperte per intero.
  final _whole = <String>{};

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      setState(() {
        _query = value;
        _whole.clear();
      });
    });
  }

  List<Widget> _section<T>(String title, List<T> items, Widget Function(T) row) {
    if (items.isEmpty) return const [];
    final cut = items.length > _kFirst + 1 && !_whole.contains(title);
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        sliver: SliverToBoxAdapter(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverList.builder(
          itemCount: cut ? _kFirst + 1 : items.length,
          // ⚠️ Aprendo la sezione, al posto di "Mostra tutti" compare un altro
          // risultato: stessa riga, quindi il telecomando resta lì.
          itemBuilder: (context, i) => cut && i == _kFirst
              ? TvFocusable(
                  onTap: () => setState(() => _whole.add(title)),
                  child: ListTile(
                    leading: const SizedBox(width: 46, child: Icon(Icons.expand_more)),
                    title: Text('Mostra tutti (${items.length})'),
                  ),
                )
              : row(items[i]),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(searchProvider(_query));

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: tvBackButton(context),
        title: TvTextFormField(
          controller: _controller,
          autofocus: true,
          onChanged: _onChanged,
          decoration: const InputDecoration(
            hintText: 'Cerca canali, film, serie...',
            border: InputBorder.none,
          ),
          style: const TextStyle(color: AppColors.textPrimary),
        ),
      ),
      body: _query.trim().isEmpty
          ? const Center(child: Text('Digita per cercare nel catalogo.'))
          : results.when(
              data: (r) {
                if (r.isEmpty) return const Center(child: Text('Nessun risultato.'));
                return CustomScrollView(
                  slivers: [
                    ..._section(
                      'Canali',
                      r.channels,
                      (c) => _Result(
                        title: c.name,
                        imageUrl: c.logoUrl,
                        icon: Icons.tv,
                        onTap: () {
                          final url = ref.read(liveRepositoryProvider).value?.streamUrl(c.streamId);
                          context.push(Uri(path: '/player', queryParameters: {
                            'url': ?url,
                            'streamId': c.streamId,
                            'name': c.name,
                            'isLive': '1',
                          }).toString());
                        },
                      ),
                    ),
                    ..._section(
                      'Film',
                      r.movies,
                      (m) => _Result(
                        title: m.name,
                        imageUrl: m.posterUrl,
                        icon: Icons.movie_outlined,
                        onTap: () => context.push('/vod/${m.streamId}'),
                      ),
                    ),
                    ..._section(
                      'Serie TV',
                      r.series,
                      (s) => _Result(
                        title: s.name,
                        imageUrl: s.coverUrl,
                        icon: Icons.video_library_outlined,
                        onTap: () => context.push('/series/${s.seriesId}'),
                      ),
                    ),
                    if (r.partial)
                      const SliverPadding(
                        padding: EdgeInsets.fromLTRB(20, 20, 20, 0),
                        sliver: SliverToBoxAdapter(
                          child: Text(
                            'Una parte della lista non ha risposto: può mancare qualcosa.',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ),
                      ),
                    const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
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

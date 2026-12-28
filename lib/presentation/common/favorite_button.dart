import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui_mode.dart';
import '../../data/models/favorite_item.dart';
import '../../state/favorites_providers.dart';
import 'tv_focusable.dart';

/// On Android, tiles support long-press to toggle a favorite (there is no
/// hover to reveal the heart). Returns null on desktop, where the heart
/// button is always visible.
///
/// [announce]: dove il cuore sul riquadro non c'è, lo dice con un messaggio.
VoidCallback? longPressFavorite(WidgetRef ref, FavoriteItem item,
    {BuildContext? announce}) {
  if (!isAndroidLike) return null;
  return () {
    final favorites = ref.read(favoritesProvider.notifier);
    if (announce != null) {
      final removed = favorites.isFavorite(item.type, item.id);
      ScaffoldMessenger.of(announce)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(removed ? 'Tolto dai preferiti' : 'Aggiunto ai preferiti'),
        ));
    }
    favorites.toggle(item);
  };
}

/// Long-press action for a "Continua a guardare" tile: opens a small sheet to
/// toggle the favorite or remove the item from continue-watching. Returns null
/// on desktop (Windows), where long-press is disabled — the on-tile × button is
/// used to remove instead.
VoidCallback? longPressContinueOptions(
  BuildContext context,
  WidgetRef ref,
  FavoriteItem favorite,
  Future<void> Function() onRemoveFromContinue,
) {
  if (!isAndroidLike) return null;
  return () => _showContinueOptions(context, ref, favorite, onRemoveFromContinue);
}

Future<void> _showContinueOptions(
  BuildContext context,
  WidgetRef ref,
  FavoriteItem favorite,
  Future<void> Function() onRemoveFromContinue,
) async {
  final isFav = ref.read(favoritesProvider.notifier).isFavorite(favorite.type, favorite.id);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) => SafeArea(
      // Sulla TV l'ultima voce, ingrandita dal fuoco, usciva dal bordo.
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                favorite.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                ),
              ),
            ),
          ),
          // TvFocusable rows (not bare ListTiles with onTap): on TV the theme
          // makes the ListTile focus invisible, so the remote had no way to
          // see which row it was on. The first row autofocuses (policy-gated)
          // so OK works right away.
          TvFocusable(
            borderRadius: 12,
            autofocus: true,
            onTap: () {
              ref.read(favoritesProvider.notifier).toggle(favorite);
              Navigator.pop(sheetContext);
            },
            child: ListTile(
              leading:
                  Icon(isFav ? Icons.favorite : Icons.favorite_border, color: Colors.white),
              title: Text(isFav ? 'Rimuovi dai preferiti' : 'Aggiungi ai preferiti'),
            ),
          ),
          TvFocusable(
            borderRadius: 12,
            onTap: () async {
              Navigator.pop(sheetContext);
              await onRemoveFromContinue();
            },
            child: const ListTile(
              leading: Icon(Icons.delete_outline, color: Colors.white),
              title: Text('Rimuovi da Continua a guardare'),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The heart on a tile.
///
/// On TV it is a **badge, not a button**: a remote must not have to aim at it
/// (you toggle a favourite by holding OK on the tile itself), but it still has
/// to show *that* the item is a favourite. So there it renders as a plain
/// non-interactive, non-focusable icon, and only when the item actually is a
/// favourite. On phone/desktop it stays the tappable button it always was.
class FavoriteButton extends ConsumerWidget {
  const FavoriteButton({
    super.key,
    required this.type,
    required this.id,
    required this.name,
    this.imageUrl,
  });

  final FavoriteType type;
  final String id;
  final String name;
  final String? imageUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(favoritesProvider);
    final isFav = ref.read(favoritesProvider.notifier).isFavorite(type, id);

    if (isTvMode()) {
      // Nothing to indicate when it isn't a favourite.
      if (!isFav) return const SizedBox.shrink();
      return const IgnorePointer(
        child: ExcludeFocus(
          child: Padding(
            padding: EdgeInsets.all(6),
            child: DecoratedBox(
              decoration: BoxDecoration(color: Color(0x8C000000), shape: BoxShape.circle),
              child: Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.favorite, color: Colors.white, size: 20),
              ),
            ),
          ),
        ),
      );
    }

    // ExcludeFocus: pointer-only control. On Android the InkWell would be a
    // focusable-but-invisible D-pad stop layered over the tile; a remote
    // toggles favourites by holding OK on the tile itself.
    return ExcludeFocus(
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Material(
          color: Colors.black.withValues(alpha: 0.55),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => ref.read(favoritesProvider.notifier).toggle(
                  FavoriteItem(type: type, id: id, name: name, imageUrl: imageUrl),
                ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                isFav ? Icons.favorite : Icons.favorite_border,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/catalog_sort.dart';
import '../screens/player/player_controls.dart' show PlayerMenuButton;
import 'glass_dropdown.dart';

/// "Ordina" nella barra dei cataloghi.
class SortButton extends ConsumerWidget {
  const SortButton({super.key, required this.provider});

  final NotifierProvider<CatalogSortNotifier, CatalogSort> provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PlayerMenuButton<CatalogSort>(
        tooltip: 'Ordina',
        value: ref.watch(provider),
        onSelected: ref.read(provider.notifier).set,
        entries: [
          for (final s in CatalogSort.values) GlassDropdownEntry(value: s, label: s.label),
        ],
        child: const Icon(Icons.sort, color: Colors.white),
      );
}

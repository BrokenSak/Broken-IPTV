import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/watch_progress_providers.dart';

/// La spunta sui film già visti. Solo un segno: non si preme.
class WatchedBadge extends ConsumerWidget {
  const WatchedBadge({super.key, required this.vodId});

  final String vodId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seen = ref.watch(watchedVodIdsProvider.select((ids) => ids.contains(vodId)));
    if (!seen) return const SizedBox.shrink();
    return Semantics(
      label: 'Visto',
      child: const Padding(
        padding: EdgeInsets.all(6),
        child: DecoratedBox(
          decoration: BoxDecoration(color: Color(0x8C000000), shape: BoxShape.circle),
          child: Padding(
            padding: EdgeInsets.all(5),
            child: Icon(Icons.check, color: Colors.white, size: 16),
          ),
        ),
      ),
    );
  }
}

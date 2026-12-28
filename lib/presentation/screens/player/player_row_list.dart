import 'dart:math' as math;

import 'package:flutter/material.dart';
// ScrollCacheExtent lives in rendering, not re-exported by material.
import 'package:flutter/rendering.dart';

import '../../common/tv_focusable.dart';

/// Le righe dei due elenchi sopra il video (canali ed episodi).
///
/// Si apre **sulla riga in riproduzione** e ci porta il telecomando. Con
/// un'altra chiave (altra categoria, altra stagione) è un elenco nuovo, e
/// ricomincia da lì.
///
/// ⚠️ Righe tutte alte uguali: è ciò che permette di aprirsi sul canale 8.000
/// senza costruire quelli prima. Il fuoco chiesto a una riga non ancora
/// costruita andava perso, e il telecomando restava muto.
class PlayerRowList extends StatefulWidget {
  const PlayerRowList({
    super.key,
    required this.name,
    required this.count,
    required this.idAt,
    required this.currentId,
    required this.rowHeight,
    required this.onTap,
    required this.itemBuilder,
  });

  /// Prefisso dei nomi dei nodi del fuoco (li leggono le prove).
  final String name;
  final int count;
  final String Function(int index) idAt;

  /// Ciò che si sta guardando, se è in questo elenco.
  final String? currentId;

  /// Con il testo a grandezza normale: cresce con quella del dispositivo.
  final double rowHeight;
  final ValueChanged<int> onTap;
  final Widget Function(int index, {required bool current}) itemBuilder;

  @override
  State<PlayerRowList> createState() => _PlayerRowListState();
}

class _PlayerRowListState extends State<PlayerRowList> {
  static const _padding = 4.0;

  /// ⚠️ Un nodo per riga, **tenuto qui**: ListView.builder distrugge le righe che
  /// escono dallo schermo insieme ai nodi creati da loro, e scorrendo col
  /// telecomando il fuoco spariva a metà elenco. Così una riga che torna si
  /// riattacca al suo.
  final _nodes = <String, FocusNode>{};
  ScrollController? _scroll;
  late final int _start;

  @override
  void initState() {
    super.initState();
    var start = 0;
    for (var i = 0; i < widget.count; i++) {
      if (widget.idAt(i) == widget.currentId) {
        start = i;
        break;
      }
    }
    _start = start;
    // ⚠️ `autofocus` non basta: il pulsante dietro ("Canali") ha ancora il
    // fuoco, e Flutter lo rispetta solo se nessuno ce l'ha.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node(_start).requestFocus();
    });
  }

  @override
  void dispose() {
    _scroll?.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _node(int index) {
    final id = widget.idAt(index);
    return _nodes.putIfAbsent(
      id,
      () => FocusNode(
        debugLabel: '${widget.name}.${id == widget.currentId ? 'current' : id}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = widget.rowHeight * math.max(1, text);
    return LayoutBuilder(
      builder: (context, box) {
        final overflow = widget.count * height + 2 * _padding - box.maxHeight;
        // Una riga di contesto sopra, quando c'è.
        _scroll ??= ScrollController(
          initialScrollOffset: ((_start - 1) * height).clamp(0, math.max(0, overflow)),
        );
        return ListTileTheme.merge(
          minTileHeight: height,
          child: ListView.builder(
            controller: _scroll,
            itemExtent: height,
            padding: const EdgeInsets.symmetric(vertical: _padding, horizontal: 6),
            // Build past the viewport: directional focus can only reach rows
            // that exist.
            scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
            itemCount: widget.count,
            itemBuilder: (context, index) {
              final id = widget.idAt(index);
              final current = id == widget.currentId;
              return TvFocusable(
                // Stable key: a recycled row must keep its state (and stay
                // attached to its own focus node).
                key: ValueKey(id),
                borderRadius: 12,
                focusNode: _node(index),
                onTap: () => widget.onTap(index),
                // What is PLAYING right now: a solid white bar down the left
                // edge. The focus ring says "where the remote is"; this says
                // "where you are" — two different questions, so they must look
                // different.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: current
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.transparent,
                    border: current
                        ? const Border(left: BorderSide(color: Colors.white, width: 4))
                        : null,
                  ),
                  child: widget.itemBuilder(index, current: current),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

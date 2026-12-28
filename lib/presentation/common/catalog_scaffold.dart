import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/adult_filter.dart';
import '../../core/fullscreen.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/xtream_category.dart';
import '../../state/adult_lock_provider.dart';
import 'grid_metrics.dart';
import 'pin_dialog.dart';
import 'tv_focusable.dart';
import 'tv_text_field.dart';

// Re-exported so catalog screens (which already import this file) can reuse it.
export '../../core/adult_filter.dart' show isAdultCategory;

const kFavoritesCategoryId = '__favorites__';
const kContinueCategoryId = '__continue__';
const kAllCategoryId = '__all__';
const kRecentCategoryId = '__recent__';

/// Shared chrome for the TV / Series / Film catalog screens: back button,
/// title, an in-catalog search field toggle, a fullscreen button and an
/// always-available settings button.
class CatalogScaffold extends ConsumerStatefulWidget {
  const CatalogScaffold({
    super.key,
    required this.title,
    required this.onSearch,
    required this.body,
    this.initialQuery = '',
    this.categoria,
    this.action,
  });

  final String title;
  final ValueChanged<String> onSearch;
  final Widget body;
  final String initialQuery;

  /// La categoria scelta in questo momento, scritta **per intero** in alto al
  /// centro (richiesta dell'utente).
  ///
  /// Nell'elenco a sinistra i nomi lunghi finiscono tagliati e il conteggio è
  /// minuscolo: scorrendo col telecomando non sai bene dove sei. Qui invece
  /// c'è spazio per il nome intero e per quante cose contiene.
  final CategoriaScelta? categoria;

  /// Un pulsante in più nella barra ("Ordina").
  final Widget? action;

  @override
  ConsumerState<CatalogScaffold> createState() => _CatalogScaffoldState();
}

class _CatalogScaffoldState extends ConsumerState<CatalogScaffold> {
  late final TextEditingController _controller;
  late bool _searching;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _searching = widget.initialQuery.isNotEmpty;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _controller.clear();
    widget.onSearch('');
    setState(() => _searching = false);
  }

  @override
  Widget build(BuildContext context) {
    final isFullscreen = ref.watch(fullscreenProvider);
    final page = Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: tvBackButton(context),
        title: _searching
            ? TvTextFormField(
                controller: _controller,
                autofocus: true,
                onChanged: widget.onSearch,
                decoration: InputDecoration(
                  hintText: 'Cerca in ${widget.title}...',
                  border: InputBorder.none,
                ),
                style: const TextStyle(color: AppColors.textPrimary),
              )
            : _TitoloConCategoria(
                sezione: widget.title,
                categoria: widget.categoria,
              ),
        centerTitle: true,
        // Due righe stanno strette nei 56 di default.
        toolbarHeight: widget.categoria == null ? kToolbarHeight : 74,
        actions: [
          if (_searching)
            TvIconButton(icon: const Icon(Icons.close), onPressed: _closeSearch)
          else
            TvIconButton(
              tooltip: 'Cerca',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _searching = true),
            ),
          ?widget.action,
          // Windows only: on Android the app is permanently fullscreen.
          if (fullscreenToggleAvailable)
            TvIconButton(
              tooltip: isFullscreen ? 'Esci da schermo intero' : 'Schermo intero',
              icon: Icon(isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
              onPressed: () => ref.read(fullscreenProvider.notifier).toggle(),
            ),
          TvIconButton(
            tooltip: 'Impostazioni',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: widget.body,
    );
    // Indietro chiude prima la ricerca, poi la sezione.
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeSearch();
      },
      child: page,
    );
  }
}

/// La categoria da mostrare: se è per adulti e il PIN si è richiuso (l'app era
/// finita in secondo piano) si torna a [fallback].
String visibleCategory(
  WidgetRef ref,
  String? selected,
  List<XtreamCategory> categories, {
  required String fallback,
}) {
  final hidden = ref.watch(adultLockProvider).locked &&
      categories.any((c) => c.id == selected && isAdultCategory(c.name));
  return hidden ? fallback : selected ?? fallback;
}

/// Left-hand category list. Pins "CONTINUA A GUARDARE" (only when
/// [showContinue]), "PREFERITI", and optionally "TUTTI"/"ULTIMI AGGIUNTI"
/// ([showAll]/[showRecent]) on top, lists the normal categories, and groups all
/// adult categories under a single collapsible "ADULTI" entry at the bottom.
class CategorySidebar extends ConsumerStatefulWidget {
  const CategorySidebar({
    super.key,
    required this.categories,
    required this.selectedId,
    required this.onSelect,
    this.counts = const {},
    this.showContinue = false,
    this.showAll = false,
    this.showRecent = false,
    this.favoritesCount = 0,
    this.continueCount = 0,
    this.allCount = 0,
    this.recentCount = 0,
  });

  final List<XtreamCategory> categories;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final Map<String, int> counts;
  final bool showContinue;
  final bool showAll;
  final bool showRecent;
  final int favoritesCount;
  final int continueCount;
  final int allCount;
  final int recentCount;

  @override
  ConsumerState<CategorySidebar> createState() => _CategorySidebarState();
}

class _CategorySidebarState extends ConsumerState<CategorySidebar> {
  bool _adultExpanded = false;

  Future<void> _toggleAdult(bool open) async {
    if (open) {
      setState(() => _adultExpanded = false);
    } else if (await askAdultPin(context, ref) && mounted) {
      setState(() => _adultExpanded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final normal = <XtreamCategory>[];
    final adult = <XtreamCategory>[];
    for (final c in widget.categories) {
      (isAdultCategory(c.name) ? adult : normal).add(c);
    }

    // If the currently selected category is an adult one, keep the group open.
    final selectedIsAdult = adult.any((c) => c.id == widget.selectedId);
    final locked = ref.watch(adultLockProvider).locked;
    final adultOpen = !locked && (_adultExpanded || selectedIsAdult);

    final rows = <Widget>[];
    var first = true;

    void addRow(String id, String label, IconData? icon, int? count,
        {bool indent = false, VoidCallback? onTapOverride, bool bold = false}) {
      final selected = id == widget.selectedId;
      final autofocus = first;
      first = false;
      rows.add(TvFocusable(
        autofocus: autofocus,
        borderRadius: 14,
        onTap: onTapOverride ?? () => widget.onSelect(id),
        child: Container(
          // Selected = rounded dark box with a white outline, matching the
          // app's rounded style (not a bare rectangle). A small vertical margin
          // keeps consecutive rounded boxes from touching.
          margin: const EdgeInsets.symmetric(vertical: 2),
          decoration: BoxDecoration(
            color: selected ? AppColors.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: selected ? Border.all(color: Colors.white, width: 1.5) : null,
          ),
          padding: EdgeInsets.fromLTRB(indent ? 26 : 12, 12, 12, 12),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: selected ? Colors.white : AppColors.textSecondary),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  // Due righe, non una (79° giro, segnalato: "molte cose sono
                  // tagliate"): in 230px di barra "CONTINUA A GUARDARE" e mezza
                  // lista di categorie finivano in "CONTINUA A GU…". La riga
                  // cresce solo quando serve davvero, e il nome intero resta
                  // anche in alto al centro (73° giro).
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : AppColors.textPrimary,
                    fontWeight: (selected || bold) ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 8),
                Text('$count',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
              ],
            ],
          ),
        ),
      ));
    }

    if (widget.showContinue) {
      addRow(kContinueCategoryId, 'CONTINUA A GUARDARE', Icons.live_tv, widget.continueCount);
    }
    addRow(kFavoritesCategoryId, 'PREFERITI', Icons.favorite, widget.favoritesCount);
    if (widget.showAll) {
      addRow(kAllCategoryId, 'TUTTI', Icons.grid_view, widget.allCount);
    }
    if (widget.showRecent) {
      addRow(kRecentCategoryId, 'ULTIMI AGGIUNTI', Icons.fiber_new, widget.recentCount);
    }
    for (final c in normal) {
      addRow(c.id, c.name, null, widget.counts[c.id]);
    }

    // Collapsible "ADULTI" group at the very bottom.
    if (adult.isNotEmpty) {
      rows.add(_AdultHeader(
        expanded: adultOpen,
        count: adult.length,
        locked: locked,
        onTap: () => _toggleAdult(adultOpen),
      ));
      if (adultOpen) {
        for (final c in adult) {
          addRow(c.id, c.name, null, widget.counts[c.id], indent: true);
        }
      }
    }

    return SizedBox(
      // Narrower on Android so the grid gets more columns; narrower still in
      // portrait (see GridMetrics).
      width: GridMetrics.sidebarWidth(context),
      child: Scrollbar(
        child: ListView(
          // Reserve gutters on all four sides so the selection ring is never
          // clipped: dai lati lo prendevano il bordo dello schermo (a sinistra)
          // e la barra di scorrimento (a destra) — sopra e sotto **niente**, e
          // la prima e l'ultima categoria avevano l'anello mozzato contro il
          // bordo della lista (79° giro). Lo scorrimento non può rimediare da
          // sé: agli estremi non c'è altro da scorrere.
          padding: EdgeInsets.only(
            left: 12,
            right: 10,
            // Un filo più dell'anello: a filo esatto si legge tagliato lo
            // stesso (e con l'overscan di certe TV lo sarebbe davvero).
            top: TvFocusable.ringSpace + 4,
            bottom: TvFocusable.ringSpace + 4,
          ),
          children: rows,
        ),
      ),
    );
  }
}

class _AdultHeader extends StatelessWidget {
  const _AdultHeader({
    required this.expanded,
    required this.locked,
    required this.count,
    required this.onTap,
  });

  final bool expanded;
  final bool locked;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: 12,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.explicit, size: 18, color: AppColors.textSecondary),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'ADULTI',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
            Text('$count',
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            const SizedBox(width: 4),
            Icon(
                locked
                    ? Icons.lock_outline
                    : expanded
                        ? Icons.expand_less
                        : Icons.expand_more,
                size: 20, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

/// Nome e conteggio della categoria scelta.
class CategoriaScelta {
  const CategoriaScelta(this.nome, this.quanti);

  final String nome;
  final int? quanti;

  /// Come si legge in alto: "Azione · 128 elementi".
  String get descrizione {
    if (quanti == null) return nome;
    return '$nome  ·  ${quanti == 1 ? '1 elemento' : '$quanti elementi'}';
  }
}

/// Traduce l'id scelto in nome + conteggio, con le stesse etichette che usa
/// l'elenco a sinistra per le voci fisse.
///
/// Pura, e in un posto solo: le tre schermate (TV, Film, Serie) avrebbero
/// dovuto ripetere la stessa catena di `if`, e una delle tre sarebbe rimasta
/// indietro al primo cambio.
CategoriaScelta? categoriaScelta({
  required String? id,
  required List<XtreamCategory> categorie,
  Map<String, int> conteggi = const {},
  int? preferiti,
  int? continua,
  int? tutti,
  int? recenti,
}) {
  if (id == null) return null;
  switch (id) {
    case kFavoritesCategoryId:
      return CategoriaScelta('Preferiti', preferiti);
    case kContinueCategoryId:
      return CategoriaScelta('Continua a guardare', continua);
    case kAllCategoryId:
      return CategoriaScelta('Tutti', tutti);
    case kRecentCategoryId:
      return CategoriaScelta('Ultimi aggiunti', recenti);
  }
  for (final c in categorie) {
    if (c.id == id) return CategoriaScelta(c.name, conteggi[c.id]);
  }
  return null;
}

class _TitoloConCategoria extends StatelessWidget {
  const _TitoloConCategoria({required this.sezione, this.categoria});

  final String sezione;
  final CategoriaScelta? categoria;

  @override
  Widget build(BuildContext context) {
    final c = categoria;
    if (c == null) return Text(sezione);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          sezione.toUpperCase(),
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 11,
            letterSpacing: 1.6,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          c.descrizione,
          textAlign: TextAlign.center,
          // Due righe prima di tagliare: i nomi dei pannelli sono lunghi, ed
          // è proprio il caso per cui questa riga esiste.
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            height: 1.15,
          ),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'tv_focusable.dart';

/// Una voce di [GlassMenu] e [GlassDropdown].
class GlassDropdownEntry<T> {
  const GlassDropdownEntry({required this.value, required this.label, this.trailing});

  final T value;
  final String label;

  /// Optional secondary text shown right-aligned in the menu (e.g. "10 ep.").
  final String? trailing;
}

/// Il menu a tendina di tutta l'app: riquadro scuro ad angoli tondi, spunta
/// sulla voce corrente, e ogni voce è un [TvFocusable] (anello e OK in TV).
/// Le tendine di Material qui hanno il fuoco invisibile — il tema azzera
/// `highlightColor` e usa `NoSplash` — e in TV sembravano "non selezionabili".
///
/// Si apre **sulla voce corrente**, anche quando sta in fondo a un elenco lungo,
/// e il tasto Indietro chiude lui prima della pagina.
class GlassMenu<T> extends StatefulWidget {
  const GlassMenu({
    super.key,
    required this.value,
    required this.entries,
    required this.onSelected,
    required this.builder,
    this.onMenu,
  });

  final T value;
  final List<GlassDropdownEntry<T>> entries;
  final ValueChanged<T> onSelected;

  /// Il comando che apre e chiude il menu.
  final Widget Function(VoidCallback toggle) builder;

  /// Avvisa quando si apre (col suo comando) e quando si chiude (null).
  ///
  /// ⚠️ Chi lo passa si prende anche il tasto Indietro: Flutter avvisa **tutti**
  /// i `PopScope` della pagina, e due che chiudono qualcosa sulla stessa
  /// pressione chiudono due strati.
  final ValueChanged<MenuController?>? onMenu;

  @override
  State<GlassMenu<T>> createState() => _GlassMenuState<T>();
}

class _GlassMenuState<T> extends State<GlassMenu<T>> {
  final _controller = MenuController();
  bool _open = false;

  void _changed(bool open) {
    if (!mounted) return;
    setState(() => _open = open);
    widget.onMenu?.call(open ? _controller : null);
  }

  @override
  void dispose() {
    // Sparito da aperto, insieme al pannello che lo conteneva: Flutter in quel
    // caso non chiama `onClose`.
    if (_open) widget.onMenu?.call(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final at = entries.indexWhere((e) => e.value == widget.value);
    // Cap the menu width to the screen so it never gets clipped on the left, and
    // ellipsize long labels within that width.
    final maxWidth = (MediaQuery.sizeOf(context).width - 40).clamp(200.0, 400.0);

    final menu = MenuAnchor(
      controller: _controller,
      onOpen: () => _changed(true),
      onClose: () => _changed(false),
      // A tap outside closes the menu without also hitting what's underneath
      // (e.g. the player overlay's dismiss area).
      consumeOutsideTap: true,
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Color(0xF01C1C1E)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.glassBorder),
          ),
        ),
        maximumSize: WidgetStatePropertyAll(Size(maxWidth, 460)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6, horizontal: 4)),
      ),
      menuChildren: [
        for (final (i, e) in entries.indexed)
          _GlassMenuItem(
            selected: i == at,
            // The D-pad has to land somewhere: the current entry, else the first.
            initial: i == (at < 0 ? 0 : at),
            label: e.label,
            trailing: e.trailing,
            labelMaxWidth: maxWidth - 96,
            onTap: () {
              _controller.close();
              widget.onSelected(e.value);
            },
          ),
      ],
      builder: (_, controller, _) => widget.builder(
        () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
    if (widget.onMenu != null) return menu;
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _controller.close();
      },
      child: menu,
    );
  }
}

/// A dropdown styled like the player's dark rounded panels — a translucent
/// black field and the [GlassMenu] — instead of the dated default Material
/// dropdown.
class GlassDropdown<T> extends StatelessWidget {
  const GlassDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.leadingIcon,
    this.expand = false,
    this.onMenu,
  });

  final T value;
  final List<GlassDropdownEntry<T>> items;
  final ValueChanged<T> onChanged;
  final IconData? leadingIcon;

  /// When true the field stretches to fill its parent's width.
  final bool expand;

  /// Vedi [GlassMenu.onMenu].
  final ValueChanged<MenuController?>? onMenu;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final current = items.firstWhere((e) => e.value == value, orElse: () => items.first);
    final label = Text(
      current.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
    );
    return GlassMenu<T>(
      value: current.value,
      entries: items,
      onSelected: onChanged,
      onMenu: onMenu,
      builder: (toggle) => TvFocusable(
        borderRadius: 14,
        onTap: toggle,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.glassBorder),
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, color: Colors.white70, size: 20),
                const SizedBox(width: 10),
              ],
              expand ? Expanded(child: label) : Flexible(child: label),
              const SizedBox(width: 8),
              const Icon(Icons.expand_more, color: Colors.white70, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// One entry of the glass menu: a [TvFocusable] row (ring + OK on TV, tap on
/// touch, hover on Windows) with the check mark on the current value.
class _GlassMenuItem extends StatefulWidget {
  const _GlassMenuItem({
    required this.selected,
    required this.initial,
    required this.label,
    required this.trailing,
    required this.labelMaxWidth,
    required this.onTap,
  });

  final bool selected;

  /// La voce su cui si apre il menu.
  final bool initial;
  final String label;
  final String? trailing;
  final double labelMaxWidth;
  final VoidCallback onTap;

  @override
  State<_GlassMenuItem> createState() => _GlassMenuItemState();
}

class _GlassMenuItemState extends State<_GlassMenuItem> {
  @override
  void initState() {
    super.initState();
    if (!widget.initial) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Solo il menu: `Scrollable.ensureVisible` risalirebbe anche alla pagina.
      Scrollable.maybeOf(context)
          ?.position
          .ensureVisible(context.findRenderObject()!, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: 10,
      // Policy-gated inside TvFocusable: no stray highlight on phones, no-op on
      // Windows.
      autofocus: widget.initial,
      onTap: widget.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check,
              size: 18,
              color: widget.selected ? Colors.white : Colors.transparent,
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: widget.labelMaxWidth),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 16),
              Text(
                widget.trailing!,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

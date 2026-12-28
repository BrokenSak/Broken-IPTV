import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/build_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/download_support.dart';
import '../../../core/fullscreen.dart';
import '../../../core/theme/app_theme.dart';
import '../../../state/catalog_refresh.dart';
import '../../../state/home_providers.dart';
import '../../../state/live_providers.dart'
    show expiryDateProvider, liveCategoriesProvider;
import '../../../state/profile_providers.dart';
import '../../../state/series_providers.dart' show seriesCategoriesProvider;
import '../../../state/sync_providers.dart';
import '../../../state/vod_providers.dart' show vodCategoriesProvider;
import '../../common/app_dialogs.dart';
import '../../common/update_banner.dart';
import '../../common/app_logo.dart';
import '../../common/refresh_blocker.dart';
import '../../common/tv_focusable.dart';
import 'home_rows.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Instantiate the refresher so its 24h auto-refresh timer runs.
    ref.watch(catalogRefreshProvider);
    // Warm the three catalogs in the background: on slow panels (tens of
    // seconds per call) the fetch starts now instead of on the first tap on
    // TV/Film/Serie. read(...) doesn't subscribe, and the FutureProviders
    // cache the in-flight future, so repeated builds are no-ops. Errors are
    // ignored here — the catalog screens surface them with a retry.
    ref.read(liveCategoriesProvider.future).ignore();
    ref.read(vodCategoriesProvider.future).ignore();
    ref.read(seriesCategoriesProvider.future).ignore();
    final isFullscreen = ref.watch(fullscreenProvider);

    // The home is the root route: a system Back here would kill the app cold.
    // Ask first (app-themed dialog, D-pad friendly) — mainly for TV remotes.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final exit = await showAppConfirmDialog(
          context,
          title: 'Uscire da Broken IPTV?',
          message: 'Vuoi chiudere l\'applicazione?',
          confirmLabel: 'Esci',
        );
        if (!exit) return;
        // Chiusa così l'app muore subito: l'ultima occasione per mandare quello
        // che hai appena visto è questa.
        await ref
            .read(syncProvider.notifier)
            .syncIfChanged(leaving: true)
            .timeout(const Duration(seconds: 3), onTimeout: () {});
        SystemNavigator.pop();
      },
      child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: tvBackButton(context),
        titleSpacing: 20,
        centerTitle: true,
        // Rimpicciolisce: con "PROVA" accanto, o caratteri grandi, su un telefono
        // non ci sta.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppLogo(size: 30),
            const SizedBox(width: 12),
            Text('Broken IPTV', style: Theme.of(context).textTheme.titleLarge),
            if (kIsBeta) ...[
              const SizedBox(width: 10),
              // ⚠️ Le due copie hanno la stessa icona e lo stesso nome dentro
              // l'app: senza questo, una volta configurate, non si distinguono
              // più e finiresti per provare la versione sbagliata.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  kChannelLabel,
                  style: TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    letterSpacing: 1,
                  ),
                ),
              ),
            ],
          ],
        ),
        ),
        actions: [
          TvIconButton(
            tooltip: 'Cerca',
            icon: const Icon(Icons.search),
            onPressed: () => context.push('/search'),
          ),
          // Offline downloads: phone (touch) mode on the APK only.
          if (downloadsSupported())
            TvIconButton(
              tooltip: 'Scaricati',
              icon: const Icon(Icons.download_outlined),
              onPressed: () => context.push('/downloads'),
            ),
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
      body: Column(
        children: [
          const UpdateBanner(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Le tre porte in cima, abbastanza basse da far vedere che sotto
                // c'è altro.
                final tileHeight = (constraints.maxHeight * 0.24).clamp(72.0, 150.0);
                // Tutta costruita, non a pezzi come una lista: scorrendo, le righe
                // smontate farebbero ripartire quello che guardano.
                return SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                      child: Row(
                        children: [
                          _HomeTile(
                            label: 'TV',
                            icon: Icons.live_tv,
                            height: tileHeight,
                            // D-pad: land on TV when the home opens.
                            autofocus: true,
                            onTap: () => context.push('/live'),
                          ),
                          const SizedBox(width: 14),
                          _HomeTile(
                            label: 'Film',
                            icon: Icons.movie_outlined,
                            height: tileHeight,
                            onTap: () => context.push('/vod'),
                          ),
                          const SizedBox(width: 14),
                          _HomeTile(
                            label: 'Serie',
                            icon: Icons.video_library_outlined,
                            height: tileHeight,
                            onTap: () => context.push('/series'),
                          ),
                        ],
                      ),
                    ),
                    const RepaintBoundary(child: ContinueRow()),
                    const RepaintBoundary(child: _Recommendations()),
                    const SizedBox(height: 16),
                    const _ExpiryLine(),
                    const SizedBox(height: 8),
                    Center(child: _RefreshButton()),
                  ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _Recommendations extends ConsumerWidget {
  const _Recommendations();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(homeRowsProvider);
    final mine = home.value?.playlist == ref.watch(selectedProfileIdProvider);
    final ready = mine ? home.value?.rows ?? const <HomeRow>[] : const <HomeRow>[];
    if (ready.isEmpty) {
      return home.isLoading
          ? const Padding(
              padding: EdgeInsets.all(28),
              child: Text(
                'Preparo i consigli dalla tua lista…',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            )
          : const SizedBox(height: 28);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final row in ready) RecommendationRow(row: row)],
    );
  }
}

class _HomeTile extends StatelessWidget {
  const _HomeTile({
    required this.label,
    required this.icon,
    required this.height,
    required this.onTap,
    this.autofocus = false,
  });

  final String label;
  final IconData icon;
  final double height;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: SizedBox(
        height: height,
        child: TvFocusable(
          borderRadius: 20,
          autofocus: autofocus,
          onTap: onTap,
          child: Card(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 32, color: Colors.white),
                      const SizedBox(height: 6),
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String formatExpiry(DateTime d) {
  final local = d.toLocal();
  final dd = local.day.toString().padLeft(2, '0');
  final mm = local.month.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mi = local.minute.toString().padLeft(2, '0');
  return '$dd/$mm/${local.year} $hh:$mi';
}

class _ExpiryLine extends ConsumerWidget {
  const _ExpiryLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expiry = ref.watch(expiryDateProvider);
    return expiry.maybeWhen(
      data: (date) {
        if (date == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${date.isAfter(DateTime.now()) ? 'Abbonamento valido fino al' : 'Abbonamento scaduto il'} '
            '${formatExpiry(date)}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class _RefreshButton extends ConsumerStatefulWidget {
  @override
  ConsumerState<_RefreshButton> createState() => _RefreshButtonState();
}

class _RefreshButtonState extends ConsumerState<_RefreshButton> {
  // Transient outcome shown inside the button itself (no snackbar).
  String? _result;
  bool _ok = true;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _doRefresh() async {
    // ⚠️ Il riquadro copre la schermata per tutto l'aggiornamento, ed è
    // voluto: con una sola connessione verso il pannello, continuare a
    // navigare mentre scaricano i cataloghi fa accodare ogni richiesta e
    // sembra che l'app si sia impuntata (segnalato: "mi lagga"). Meglio
    // fermare tutto e dire perché.
    // ⚠️ Il riquadro si chiude nel `finally`, MAI su una riga sola in mezzo
    // (83° giro, segnalato: «rimane bloccata sulla schermata di update»).
    // Prima la chiusura stava dopo l'await ed era saltata da qualunque strada
    // diversa da quella buona: un'eccezione uscita da `refreshNow`, o questo
    // widget smontato nel frattempo. Il riquadro non ha Indietro né pulsanti
    // finché non scatta la sua uscita: restare aperto vuol dire TV inservibile.
    final chiusura = RefreshBlocker();
    unawaited(mostraAggiornamentoInCorso(context, chiusura));
    String? error;
    try {
      error = await ref.read(catalogRefreshProvider).refreshNow();
    } catch (_) {
      error = 'Aggiornamento non riuscito.';
    } finally {
      chiusura.chiudi();
    }
    if (!mounted) return;
    // Se è stata lei a dire basta, non le si dice "non riuscito": non è
    // fallito niente, ha solo smesso di aspettare.
    if (ref.read(catalogRefreshProvider).interrotto) return;
    setState(() {
      _ok = error == null;
      _result = error == null ? 'Lista aggiornata' : 'Non riuscito, riprova';
    });
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _result = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final refreshing = ref.watch(catalogRefreshingProvider).inCorso;
    final label = refreshing ? 'Aggiornamento...' : (_result ?? 'Aggiorna lista');
    final Widget icon;
    if (refreshing) {
      icon = const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2));
    } else if (_result != null) {
      icon = Icon(_ok ? Icons.check_circle_outline : Icons.error_outline);
    } else {
      icon = const Icon(Icons.refresh);
    }

    return TvFocusable(
      borderRadius: 14,
      onTap: refreshing ? () {} : _doRefresh,
      // The TvFocusable is the one D-pad node: the inner button must not be a
      // second focus stop (mouse clicks still reach it).
      child: ExcludeFocus(
        child: OutlinedButton.icon(
          onPressed: refreshing ? null : _doRefresh,
          icon: icon,
          label: Text(label),
        ),
      ),
    );
  }
}

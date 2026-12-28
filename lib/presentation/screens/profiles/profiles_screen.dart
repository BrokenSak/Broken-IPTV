import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/build_channel.dart';
import '../../../core/download_support.dart';
import '../../../state/downloads_providers.dart';
import '../../../state/profile_providers.dart';
import '../../../state/sync_providers.dart';
import '../../common/sync_code_dialog.dart';
import '../../common/update_banner.dart';
import '../../common/app_logo.dart';
import '../../common/tv_focusable.dart';

/// La schermata di un dispositivo che non ha ancora una playlist.
class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: tvBackButton(context),
        titleSpacing: 20,
        centerTitle: true,
        title: Row(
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
      body: Column(
        children: [
          // ⚠️ Also here, not just on the home: a device without a playlist
          // never reaches the home, so the person who most needs a fix could
          // never be offered one ("non mi dice aggiorna").
          const UpdateBanner(),
          const Expanded(child: _NoPlaylist()),
        ],
      ),
    );
  }
}

class _NoPlaylist extends ConsumerStatefulWidget {
  const _NoPlaylist();

  @override
  ConsumerState<_NoPlaylist> createState() => _NoPlaylistState();
}

class _NoPlaylistState extends ConsumerState<_NoPlaylist> {
  bool _joining = false;
  String? _problem;

  /// La playlist arriva dagli altri dispositivi: scriverla col telecomando è la
  /// parte peggiore. Se arriva, a Home ci porta app.dart.
  Future<void> _join() async {
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => const SyncCodeDialog(),
    );
    if (typed == null || !mounted) return;
    final sync = ref.read(syncProvider.notifier);
    setState(() {
      _joining = true;
      _problem = null;
    });
    var problem = await sync.join(typed);
    if (!mounted) return;
    if (problem == null && ref.read(profilesProvider).isEmpty) {
      problem = ref.read(syncProvider).truth == SyncTruth.attiva
          ? 'Con questo codice non c\'è ancora nessuna playlist. Apri prima l\'app, '
              'aggiornata, sul dispositivo che ce l\'ha.'
          : 'Non riesco a collegarmi. Controlla la connessione e riprova.';
      sync.disable();
    }
    setState(() {
      _joining = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    void add() => context.push('/profiles/add');
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Nessuna playlist',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 14),
              const Text(
                'Broken IPTV è un player: canali e film arrivano dalla tua '
                'playlist. Tieni a portata di mano i dati Xtream Codes o il '
                'link M3U.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, height: 1.35),
              ),
              const SizedBox(height: 20),
              TvFocusable(
                borderRadius: 14,
                autofocus: true,
                onTap: add,
                child: ExcludeFocus(
                  child: ElevatedButton.icon(
                    onPressed: add,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Aggiungi playlist'),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TvFocusable(
                borderRadius: 14,
                onTap: _joining ? () {} : _join,
                child: ExcludeFocus(
                  child: OutlinedButton.icon(
                    onPressed: _joining ? null : _join,
                    icon: const Icon(Icons.dialpad, size: 18),
                    label: Text(_joining ? 'Mi collego…' : 'Ho un codice di sincronizzazione'),
                  ),
                ),
              ),
              // Quelli già sul telefono si guardano anche senza abbonamento.
              if (downloadsSupported() && ref.watch(downloadsProvider).isNotEmpty) ...[
                const SizedBox(height: 12),
                TvFocusable(
                  borderRadius: 14,
                  onTap: () => context.push('/downloads'),
                  child: ExcludeFocus(
                    child: OutlinedButton.icon(
                      onPressed: () => context.push('/downloads'),
                      icon: const Icon(Icons.download_done, size: 18),
                      label: const Text('Film e serie scaricati'),
                    ),
                  ),
                ),
              ],
              if (_problem != null) ...[
                const SizedBox(height: 14),
                Text(
                  _problem!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.35),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

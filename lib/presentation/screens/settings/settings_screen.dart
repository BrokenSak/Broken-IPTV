import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/xtream_profile.dart';
import '../../../data/services/content_source.dart';
import '../../../data/services/device_mode_service.dart';
import '../../../data/services/local_cache.dart';
import '../../../data/services/speed_test_service.dart';
import '../../../data/services/adult_memory.dart';
import '../../../data/services/storage_service.dart';
import '../../../data/services/sync_merge.dart';
import '../../../state/adult_lock_provider.dart';
import '../../../state/favorites_providers.dart';
import '../../../state/live_providers.dart';
import '../../../state/player_settings_providers.dart';
import '../../../state/profile_providers.dart';
import '../../../state/series_providers.dart';
import '../../../state/sync_providers.dart';
import '../../../state/vod_providers.dart';
import '../../../state/watch_progress_providers.dart';
import '../../common/app_dialogs.dart';
import '../../common/icon_action.dart';
import '../../common/pin_dialog.dart';
import '../../common/tv_focusable.dart';
import '../../common/tv_text_field.dart';

// Shared text styles for settings: **bold** titles, *italic* descriptions.
const _kSectionTitle = TextStyle(
  fontSize: 20,
  fontWeight: FontWeight.bold,
  letterSpacing: -0.2,
  color: AppColors.textPrimary,
);
const _kItemTitle = TextStyle(
  color: AppColors.textPrimary,
  fontWeight: FontWeight.bold,
);
const _kItemDesc = TextStyle(
  color: AppColors.textSecondary,
  fontStyle: FontStyle.italic,
);

/// Gancio di test: la sezione "Modalità dispositivo" esiste solo su Android, e
/// su un host Windows il layout vero della TV non si riprodurrebbe — quella
/// sezione è proprio ciò che spinge giù il resto.
bool? debugAndroidSectionOverride;

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _deviceModeService = DeviceModeService();
  DeviceMode? _currentMode;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _currentMode = _deviceModeService.getSaved();
    }
  }

  Future<void> _setMode(DeviceMode mode) async {
    await _deviceModeService.save(mode);
    if (mounted) setState(() => _currentMode = mode);
  }

  Future<void> _clearData() async {
    final ok = await showAppConfirmDialog(
      context,
      title: 'Svuota cache?',
      message: 'Verranno eliminati preferiti, cronologia "Continua a guardare" e '
          'immagini/cataloghi in cache. Le playlist restano.'
          '${ref.read(syncProvider).enabled ? ' Con la sincronizzazione attiva, preferiti e cronologia tornano dagli altri dispositivi.' : ''}',
      confirmLabel: 'Svuota',
    );
    if (!ok) return;

    await DefaultCacheManager().emptyCache();
    await StorageService.favoritesBox.clear();
    await StorageService.watchProgressBox.clear();
    // Via anche i verdetti "è roba per adulti": senza preferiti e senza
    // cronologia non descrivono più niente.
    await AdultMemory.azzera();
    await clearCatalogCache();
    ref.invalidate(favoritesProvider);
    ref.invalidate(watchProgressProvider);
    ref.invalidate(liveCategoriesProvider);
    ref.invalidate(vodCategoriesProvider);
    ref.invalidate(seriesCategoriesProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dati personali eliminati.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: tvBackButton(context),
        title: const Text('Impostazioni'),
      ),
      // ⚠️ Ogni riquadro di questa schermata è una FERMATA del telecomando
      // (`_RigaLeggibile`), anche quelli che non fanno niente. Col D-pad una
      // lista scorre solo seguendo il focus: ciò su cui non ci si può fermare
      // non si può rileggere, e infatti la sincronizzazione "non si vedeva da
      // nessuna parte" (segnalato) — il fuoco la scavalcava.
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Playlist', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _PlaylistSection(),
          if (debugAndroidSectionOverride ?? Platform.isAndroid) ...[
            const SizedBox(height: 24),
            const Text('Modalità dispositivo', style: _kSectionTitle),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TvFocusable(
                    onTap: () => _setMode(DeviceMode.tv),
                    child: _ModeChip(label: 'TV / Telecomando', selected: _currentMode == DeviceMode.tv),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TvFocusable(
                    onTap: () => _setMode(DeviceMode.touch),
                    child: _ModeChip(label: 'Telefono / Tablet', selected: _currentMode == DeviceMode.touch),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          const Text('Riproduzione', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _SettingLabel(
            icon: Icons.aspect_ratio,
            title: 'Rapporto d\'aspetto predefinito',
          ),
          Row(
            children: [
              for (final aspect in VideoAspect.values) ...[
                Expanded(
                  child: TvFocusable(
                    borderRadius: 14,
                    onTap: () => ref.read(playerSettingsProvider.notifier).setAspect(aspect),
                    child: _ModeChip(
                      label: aspect.label,
                      selected: ref.watch(playerSettingsProvider).aspect == aspect,
                    ),
                  ),
                ),
                if (aspect != VideoAspect.values.last) const SizedBox(width: 12),
              ],
            ],
          ),
          const SizedBox(height: 12),
          // TvFocusable wrapper: a bare SwitchListTile takes D-pad focus with
          // nothing visible (transparent highlight). OK toggles the switch;
          // the inner tile stays tappable for touch/mouse but is not a second
          // focus stop.
          TvFocusable(
            borderRadius: 14,
            onTap: () => ref.read(playerSettingsProvider.notifier).setSubtitlesEnabled(
                !ref.read(playerSettingsProvider).subtitlesEnabled),
            child: ExcludeFocus(
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.subtitles_outlined),
                title: const Text('Sottotitoli', style: _kItemTitle),
                subtitle:
                    const Text('Disattivati per impostazione predefinita', style: _kItemDesc),
                value: ref.watch(playerSettingsProvider).subtitlesEnabled,
                onChanged: (v) => ref.read(playerSettingsProvider.notifier).setSubtitlesEnabled(v),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const _SettingLabel(
            icon: Icons.forward_10,
            title: 'Salto avanti/indietro',
            subtitle: 'Solo film e serie',
          ),
          Row(
            children: [
              for (final s in kSkipOptions) ...[
                Expanded(
                  child: TvFocusable(
                    borderRadius: 14,
                    onTap: () => ref.read(playerSettingsProvider.notifier).setSkipSeconds(s),
                    child: _ModeChip(
                      label: '$s s',
                      selected: ref.watch(playerSettingsProvider).skipSeconds == s,
                    ),
                  ),
                ),
                if (s != kSkipOptions.last) const SizedBox(width: 12),
              ],
            ],
          ),
          const SizedBox(height: 24),
          const Text('Sincronizzazione', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _SyncSection(),
          const SizedBox(height: 24),
          const Text('Account', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _RigaLeggibile(child: _AccountSection()),
          const SizedBox(height: 24),
          const Text('Rete', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _SpeedTestTile(),
          const SizedBox(height: 24),
          const Text('Adulti', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _AdultPinSection(),
          const SizedBox(height: 24),
          const Text('Cache', style: _kSectionTitle),
          const SizedBox(height: 8),
          TvFocusable(
            onTap: _clearData,
            child: const ListTile(
              leading: Icon(Icons.cleaning_services_outlined),
              title: Text('Svuota cache', style: _kItemTitle),
              subtitle: Text(
                'elimina tutti i dati personali dell\'applicazione sul dispositivo',
                style: _kItemDesc,
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text('Crediti', style: _kSectionTitle),
          const SizedBox(height: 8),
          const _RigaLeggibile(
            child: _Scheda(
              child: Text(
                'I consigli della Home usano i dati di The Movie Database. '
                'Questo prodotto usa l\'API di TMDB ma non è approvato né '
                'certificato da TMDB.',
                style: _kItemDesc,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Le playlist: una è in uso (piena di bianco), le altre a un tocco.
///
/// ⚠️ Modifica ed elimina stanno **accanto** alla riga e non dentro: il
/// telecomando non entra in un pulsante annidato in un elemento già a fuoco.
class _PlaylistSection extends ConsumerWidget {
  const _PlaylistSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(profilesProvider);
    final selectedId = ref.watch(selectedProfileIdProvider);

    Future<void> delete(XtreamProfile p) async {
      final ok = await showAppConfirmDialog(
        context,
        title: 'Eliminare la playlist?',
        message: '"${p.name}" sparisce da questo dispositivo, password compresa. '
            'Se la riaggiungi ritrovi preferiti e cronologia.',
        confirmLabel: 'Elimina',
      );
      if (!ok) return;
      await ref.read(profilesProvider.notifier).remove(p.id);
      if (context.mounted && ref.read(profilesProvider).isEmpty) context.go('/profiles');
    }

    return Column(
      children: [
        for (final (i, p) in profiles.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: TvFocusable(
                    borderRadius: 14,
                    autofocus: i == 0,
                    onTap: () => ref.read(selectedProfileIdProvider.notifier).select(p.id),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: p.id == selectedId
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.glassBorder),
                      ),
                      child: Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.id == selectedId ? Colors.black : AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                IconAction(
                  icon: Icons.edit_outlined,
                  tooltip: 'Modifica ${p.name}',
                  onTap: () => context.push('/profiles/add?id=${p.id}'),
                ),
                IconAction(
                  icon: Icons.delete_outline,
                  tooltip: 'Elimina ${p.name}',
                  onTap: () => delete(p),
                ),
              ],
            ),
          ),
        TvFocusable(
          borderRadius: 14,
          autofocus: profiles.isEmpty,
          onTap: () => context.push('/profiles/add'),
          child: const _Scheda(
            child: Row(
              children: [
                Icon(Icons.add, color: AppColors.textSecondary),
                SizedBox(width: 12),
                Expanded(child: Text('Aggiungi playlist', style: _kItemTitle)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AdultPinSection extends ConsumerWidget {
  const _AdultPinSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasPin = ref.watch(adultLockProvider).hasPin;
    return _ActionRow(
      icon: hasPin ? Icons.lock_outline : Icons.lock_open,
      label: hasPin ? 'Togli il PIN' : 'Proteggi con un PIN',
      detail: hasPin
          ? 'Il gruppo Adulti si apre solo col PIN, e si richiude uscendo dall\'app.'
          : 'Il gruppo Adulti è chiuso in fondo agli elenchi, ma chiunque può aprirlo.',
      onTap: () => hasPin ? removeAdultPin(context, ref) : chooseAdultPin(context, ref),
    );
  }
}

/// Il riquadro di vetro delle righe di questa schermata.
class _Scheda extends StatelessWidget {
  const _Scheda({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: child,
    );
  }
}

/// Una riga che si **legge**: il telecomando ci si ferma sopra, con l'anello
/// visibile, ma premere OK non fa niente.
///
/// ⚠️ Sembra contraddire la regola del 64° giro ("mai fermate che non fanno
/// nulla"), e invece è la stessa regola: quella vietava le fermate **invisibili**
/// — ink Material che prendono il fuoco senza disegnare niente. Qui l'anello si
/// vede, e la fermata serve a una cosa concreta: col D-pad una lista scorre solo
/// seguendo il focus, quindi ciò su cui non ci si può fermare non si può
/// nemmeno **rileggere**. È il motivo per cui la sincronizzazione "non si vedeva
/// da nessuna parte" (segnalato): il fuoco la scavalcava di netto.
class _RigaLeggibile extends StatelessWidget {
  const _RigaLeggibile({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TvFocusable(
        borderRadius: 14,
        onTap: () {},
        child: child,
      ),
    );
  }
}

/// The caption above a row of chips ("Rapporto d'aspetto predefinito", "Salto
/// avanti/indietro"): an icon, a title and an optional description.
///
/// ⚠️ Deliberately **not** a [ListTile]. A ListTile always builds an [InkWell],
/// and on Android — where `app.dart` installs `NavigationMode.directional` —
/// `InkResponse` reports `canRequestFocus: true` whatever its callbacks are.
/// So these captions, which have no `onTap` and nothing to activate, were real
/// D-pad stops that painted no ring: coming down through Impostazioni the
/// selection simply vanished on them ("il focus deve essere solo su elementi
/// cliccabili, non su tutte le voci"). Passing `enabled: false` does not help —
/// directional mode overrides that too. Plain widgets: no ink, no stop.
class _SettingLabel extends StatelessWidget {
  const _SettingLabel({required this.icon, required this.title, this.subtitle});

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Matches the vertical rhythm of the ListTiles it replaced.
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Icon(icon, color: AppColors.textSecondary),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: _kItemTitle),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: _kItemDesc),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountSection extends ConsumerWidget {
  const _AccountSection();

  static String _fmtDate(DateTime d) {
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}';
  }

  static String _countdown(DateTime expiry) {
    final diff = expiry.difference(DateTime.now());
    if (diff.isNegative) return 'Scaduto';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    if (days > 0) return 'tra ${days}g ${hours}h';
    final minutes = diff.inMinutes % 60;
    return 'tra ${hours}h ${minutes}m';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountInfoProvider);
    // Il **nome utente** dell'abbonamento; una playlist M3U non ce l'ha, e
    // allora vale il nome che le hai dato.
    final profiles = ref.watch(profilesProvider);
    final selectedId = ref.watch(selectedProfileIdProvider);
    final active = profiles.where((p) => p.id == selectedId).firstOrNull ??
        (profiles.isEmpty ? null : profiles.first);
    final username = active?.username.trim() ?? '';
    final utente = username.isEmpty ? (active?.name ?? '') : username;

    Widget scheda(List<Widget> rows) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.glassBorder),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
        );

    Widget riga(IconData icon, String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Icon(icon, size: 18, color: AppColors.textSecondary),
              const SizedBox(width: 10),
              Text('$label: ', style: _kItemTitle),
              Expanded(
                child: Text(
                  value,
                  style: const TextStyle(color: AppColors.textPrimary),
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );

    // La riga dell'utenza c'è sempre, anche mentre il pannello IPTV non
    // risponde: viene dalla playlist salvata qui, non dalla rete.
    final utenza = riga(
      Icons.person_outline,
      'Utenza attiva',
      utente.isEmpty ? 'nessuna' : utente,
    );

    return account.when(
      loading: () => scheda([
        utenza,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      ]),
      error: (_, _) => scheda([
        utenza,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text('Resto delle informazioni non disponibile.', style: _kItemDesc),
        ),
      ]),
      data: (AccountInfo? a) {
        final rows = <Widget>[utenza];
        void row(IconData icon, String label, String value) {
          rows.add(riga(icon, label, value));
        }

        if (a == null) {
          rows.add(const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text('Resto delle informazioni non disponibile.', style: _kItemDesc),
          ));
          return scheda(rows);
        }

        if (a.status != null) {
          row(Icons.verified_user_outlined, 'Stato',
              a.isTrial == true ? '${a.status} (prova)' : a.status!);
        }
        if (a.expiresAt != null) {
          row(Icons.event_outlined, 'Scadenza', '${_fmtDate(a.expiresAt!)}  •  ${_countdown(a.expiresAt!)}');
        }
        if (a.maxConnections != null || a.activeConnections != null) {
          final active = a.activeConnections?.toString() ?? '?';
          final max = a.maxConnections?.toString() ?? '?';
          row(Icons.lan_outlined, 'Connessioni', '$active / $max attive');
        }
        // ⚠️ Niente riga "Server": chi guarda la TV non lo deve vedere.
        // `AccountInfo.serverUrl` resta: serve al codice, non agli occhi.
        return scheda(rows);
      },
    );
  }
}

/// La sincronizzazione: si accende qui, senza chiedere niente a nessuno.
///
/// Il primo dispositivo crea il codice, gli altri lo digitano.
class _SyncSection extends ConsumerWidget {
  const _SyncSection();

  static String _fmtWhen(DateTime d) {
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    final notifier = ref.read(syncProvider.notifier);
    final truth = sync.truth;
    final attiva = truth == SyncTruth.attiva;
    final code = sync.code;

    // "Attiva" vuol dire **funziona**, non "ho un codice salvato".
    final (String title, String detail) = switch (truth) {
      SyncTruth.spenta => (
          'Non attiva',
          'Riprendi film e serie dal punto esatto su ogni dispositivo, con gli '
              'stessi preferiti. Attivala qui, poi inserisci il codice sugli '
              'altri dispositivi.'
        ),
      SyncTruth.attiva => ('Attiva', 'Ultimo aggiornamento ${_fmtWhen(sync.lastSyncAt!)}.'),
      SyncTruth.maiRiuscita => sync.running
          ? ('Mi collego…', 'Un momento.')
          : ('Non collegata', 'Non è ancora riuscita a collegarsi.'),
      SyncTruth.nonRiuscita => (
          'Non aggiornata',
          'L\'ultimo tentativo non è riuscito · aggiornata fino al '
              '${_fmtWhen(sync.lastSyncAt!)}.'
        ),
    };

    Future<void> insertCode() async {
      final typed = await showDialog<String>(
        context: context,
        builder: (_) => const _SyncCodeDialog(),
      );
      if (typed != null && notifier.setCode(typed)) await notifier.syncNow();
    }

    Future<void> turnOff() async {
      final ok = await showAppConfirmDialog(
        context,
        title: 'Disattivare la sincronizzazione?',
        message: 'Solo su questo dispositivo. Preferiti e cronologia restano, ma '
            'non si aggiornano più con gli altri. Per riattivarla ti servirà il '
            'codice ${formatSyncCode(code!)}.',
        confirmLabel: 'Disattiva',
      );
      if (ok) notifier.disable();
    }

    return Column(
      children: [
        _RigaLeggibile(
          child: _Scheda(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  attiva ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                  color: attiva ? AppColors.accent : AppColors.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: _kItemTitle),
                      const SizedBox(height: 4),
                      Text(detail, style: _kItemDesc),
                      if (code != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          formatSyncCode(code),
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 20,
                            letterSpacing: 2,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Inseriscilo sugli altri dispositivi. Chi ha il codice '
                          'vede la tua cronologia: non condividerlo.',
                          style: _kItemDesc,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (code == null) ...[
          _ActionRow(
            icon: Icons.sync,
            label: 'Attiva su questo dispositivo',
            onTap: () {
              notifier.createCode();
              notifier.syncNow();
            },
          ),
          _ActionRow(
            icon: Icons.dialpad,
            label: 'Ho già un codice',
            onTap: insertCode,
          ),
        ] else ...[
          _ActionRow(
            icon: Icons.sync,
            label: sync.running ? 'Sincronizzo…' : 'Sincronizza ora',
            onTap: notifier.syncNow,
          ),
          _ActionRow(
            icon: Icons.cloud_off_outlined,
            label: 'Disattiva su questo dispositivo',
            onTap: turnOff,
          ),
        ],
      ],
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
  });

  final String? detail;

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: 14,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: AppColors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: _kItemTitle),
                  if (detail != null) ...[
                    const SizedBox(height: 2),
                    Text(detail!, style: _kItemDesc),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chiede il codice di un altro dispositivo; torna null se si annulla.
class _SyncCodeDialog extends StatefulWidget {
  const _SyncCodeDialog();

  @override
  State<_SyncCodeDialog> createState() => _SyncCodeDialogState();
}

class _SyncCodeDialogState extends State<_SyncCodeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, _controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Codice di sincronizzazione',
          style: TextStyle(color: AppColors.textPrimary)),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Lo trovi in Impostazioni → Sincronizzazione sul dispositivo dove '
              'è già attiva. I preferiti e la cronologia dei due si uniscono.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            TvTextFormField(
              controller: _controller,
              autofocusNavigation: true,
              decoration: const InputDecoration(
                labelText: 'Codice',
                hintText: 'ABCD-EFGH-JKLM',
              ),
              textInputAction: TextInputAction.done,
              inputFormatters: [
                TextInputFormatter.withFunction((before, after) {
                  final text = syncCodeAsTyped(
                    after.text,
                    deleting: after.text.length < before.text.length,
                  );
                  return TextEditingValue(
                    text: text,
                    selection: TextSelection.collapsed(offset: text.length),
                  );
                }),
              ],
              validator: (v) =>
                  normalizeSyncCode(v ?? '') == null ? 'Servono 12 caratteri' : null,
            ),
          ],
        ),
      ),
      actions: [
        AppDialogButton(label: 'Annulla', onTap: () => Navigator.pop(context)),
        AppDialogButton(label: 'Collega', bold: true, onTap: _confirm),
      ],
    );
  }
}

class _SpeedTestTile extends ConsumerStatefulWidget {
  const _SpeedTestTile();

  @override
  ConsumerState<_SpeedTestTile> createState() => _SpeedTestTileState();
}

class _SpeedTestTileState extends ConsumerState<_SpeedTestTile> {
  bool _running = false;
  SpeedTestResult? _result;
  String? _error;

  Future<void> _run() async {
    setState(() {
      _running = true;
      _result = null;
      _error = null;
    });
    try {
      final result = await SpeedTestService().run();
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (mounted) setState(() => _error = 'Test non riuscito. Controlla la connessione.');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TvFocusable(
          onTap: _running ? () {} : _run,
          child: ListTile(
            leading: _running
                ? const SizedBox(
                    width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.speed),
            title: Text(_running ? 'Test in corso...' : 'Esegui speed test', style: _kItemTitle),
            subtitle: const Text('Misura la velocità della tua connessione (fast.com)', style: _kItemDesc),
          ),
        ),
        if (_result != null)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.glassBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_result!.mbps.toStringAsFixed(1)} Mbps — ${_result!.verdict}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Text(_result!.detail, style: const TextStyle(color: AppColors.textSecondary)),
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: const TextStyle(color: AppColors.textSecondary)),
          ),
      ],
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.label, required this.selected});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: selected ? Colors.white : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.glassBorder, width: 1),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.black : AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui_mode.dart';
import '../../../data/models/xtream_profile.dart';
import '../../../data/services/local_cache.dart';
import '../../../data/services/playlist_scope.dart';
import '../../../data/services/xtream_api_service.dart';
import '../../../state/profile_providers.dart';
import '../../common/tv_focusable.dart';
import '../../common/tv_text_field.dart';

/// Il modulo della playlist: ne aggiunge una, o modifica quella di [profileId].
class AddProfileScreen extends ConsumerStatefulWidget {
  const AddProfileScreen({super.key, this.profileId});

  final String? profileId;

  @override
  ConsumerState<AddProfileScreen> createState() => _AddProfileScreenState();
}

class _AddProfileScreenState extends ConsumerState<AddProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final TextEditingController _hostController;
  late final TextEditingController _m3uController;
  late final TextEditingController _epgController;

  bool _obscurePassword = true;
  bool _saving = false;
  late PlaylistKind _kind;

  /// La playlist che si sta modificando, null se è nuova.
  XtreamProfile? _existing;

  /// La password salvata non si rimostra: vuota vuol dire "tieni quella".
  bool get _canKeepPassword => _existing != null && !_existing!.isM3u;

  @override
  void initState() {
    super.initState();
    final p = _existing =
        ref.read(profilesProvider).where((p) => p.id == widget.profileId).firstOrNull;
    _kind = p?.kind ?? PlaylistKind.xtream;
    _nameController = TextEditingController(text: p?.name);
    _usernameController = TextEditingController(text: p?.username);
    _passwordController = TextEditingController();
    _hostController = TextEditingController(text: p?.host);
    _m3uController = TextEditingController(text: p?.m3uUrl);
    _epgController = TextEditingController(text: p?.epgUrl);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _hostController.dispose();
    _m3uController.dispose();
    _epgController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final repo = ref.read(profileRepositoryProvider);
    final existing = _existing;
    final id = existing?.id ?? repo.newId();
    // Stesso server o stesso utente: è lo stesso abbonamento rinnovato, e
    // preferiti e progressi restano i suoi.
    String? scopeFor(XtreamProfile p) => existing != null &&
            existing.kind == p.kind &&
            (existing.isM3u || existing.host == p.host || existing.username == p.username)
        ? PlaylistScope.of(existing)
        : null;

    XtreamProfile profile;
    String? password;
    if (_kind == PlaylistKind.m3u) {
      profile = XtreamProfile(
        id: id,
        name: _nameController.text.trim(),
        host: '',
        username: '',
        kind: PlaylistKind.m3u,
        m3uUrl: _m3uController.text.trim(),
        epgUrl: _epgController.text.trim().isEmpty ? null : _epgController.text.trim(),
      );
    } else {
      profile = XtreamProfile(
        id: id,
        name: _nameController.text.trim(),
        host: XtreamApiService.normalizeHost(_hostController.text),
        username: _usernameController.text.trim(),
        kind: PlaylistKind.xtream,
      );
      password = _passwordController.text;
    }

    profile = profile.copyWith(scope: scopeFor(profile));
    // Prima di salvare: appena il profilo cambia, i cataloghi ripartono.
    if (existing != null &&
        (existing.kind != profile.kind ||
            existing.host != profile.host ||
            existing.username != profile.username ||
            existing.m3uUrl != profile.m3uUrl ||
            existing.epgUrl != profile.epgUrl)) {
      await clearCatalogCache();
    }
    await ref.read(profilesProvider.notifier).upsert(profile, password: password);

    if (!mounted) return;
    setState(() => _saving = false);

    ref.read(selectedProfileIdProvider.notifier).select(profile.id);
    context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: tvBackButton(context),
        title: Text(_existing == null ? 'Aggiungi playlist' : 'Modifica playlist'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // Playlist type selector.
            Row(
              children: [
                Expanded(
                  child: _TypeChip(
                    label: 'Xtream Codes',
                    selected: _kind == PlaylistKind.xtream,
                    onTap: () => setState(() => _kind = PlaylistKind.xtream),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TypeChip(
                    label: 'M3U / Link',
                    selected: _kind == PlaylistKind.m3u,
                    onTap: () => setState(() => _kind = PlaylistKind.m3u),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TvTextFormField(
              controller: _nameController,
              autofocusNavigation: true,
              decoration: const InputDecoration(labelText: 'Nome Playlist'),
              textInputAction: TextInputAction.next,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Obbligatorio' : null,
            ),
            const SizedBox(height: 16),
            if (_kind == PlaylistKind.xtream) ...[
              TvTextFormField(
                controller: _usernameController,
                decoration: const InputDecoration(labelText: 'Username'),
                textInputAction: TextInputAction.next,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Obbligatorio' : null,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TvTextFormField(
                      controller: _passwordController,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText:
                            _canKeepPassword ? 'Lascia vuoto per non cambiarla' : null,
                        // On TV the reveal toggle sits BESIDE the field (below):
                        // a suffix icon lives inside the field, whose subtree is
                        // skipTraversal, so a D-pad can never reach it. Touch and
                        // mouse keep it inline as a suffix.
                        suffixIcon: isTvMode()
                            ? null
                            : IconButton(
                                icon: Icon(_obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined),
                                onPressed: () =>
                                    setState(() => _obscurePassword = !_obscurePassword),
                              ),
                      ),
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.next,
                      validator: (v) => (v == null || v.isEmpty) && !_canKeepPassword
                          ? 'Obbligatorio'
                          : null,
                    ),
                  ),
                  // TV: separate focusable button so the remote can reveal the
                  // password (see the note above).
                  if (isTvMode()) ...[
                    const SizedBox(width: 8),
                    TvFocusable(
                      borderRadius: 12,
                      onTap: () => setState(() => _obscurePassword = !_obscurePassword),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              TvTextFormField(
                controller: _hostController,
                decoration: const InputDecoration(
                  labelText: 'Link',
                  hintText: 'http://server.example.com:8080',
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Obbligatorio' : null,
              ),
            ] else ...[
              TvTextFormField(
                controller: _m3uController,
                decoration: const InputDecoration(
                  labelText: 'Link M3U',
                  hintText: 'http://server/get.php?...&type=m3u_plus',
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Obbligatorio' : null,
              ),
              const SizedBox(height: 16),
              TvTextFormField(
                controller: _epgController,
                decoration: const InputDecoration(
                  labelText: 'Link EPG (XMLTV) — opzionale',
                  hintText: 'http://server/xmltv.php?... (.xml o .xml.gz)',
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
              ),
            ],
            const SizedBox(height: 24),
            // One D-pad stop with a visible (black-on-white) ring; the inner
            // button is not a second focus stop.
            TvFocusable(
              borderRadius: 14,
              onTap: () {
                if (!_saving) _save();
              },
              child: ExcludeFocus(
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Salva'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // TvFocusable (not a bare GestureDetector) so the type can also be
    // switched with a TV remote.
    return TvFocusable(
      borderRadius: 14,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.glassBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : AppColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/adult_pin.dart';
import '../../core/theme/app_theme.dart';
import '../../state/adult_lock_provider.dart';
import 'app_dialogs.dart';
import 'tv_focusable.dart';

/// Chiede il PIN e sblocca il gruppo Adulti. True se ora è aperto.
Future<bool> askAdultPin(BuildContext context, WidgetRef ref) async {
  if (!ref.read(adultLockProvider).locked) return true;
  final notifier = ref.read(adultLockProvider.notifier);
  final pin = await showPinDialog(
    context,
    title: 'PIN Adulti',
    validate: (pin) => notifier.unlock(pin) ? null : _refusal(notifier),
  );
  return pin != null;
}

/// Sceglie un PIN nuovo, digitandolo due volte.
Future<void> chooseAdultPin(BuildContext context, WidgetRef ref) async {
  final first = await showPinDialog(
    context,
    title: 'Nuovo PIN',
    message: 'Quattro cifre. Se lo dimentichi, per toglierlo devi cancellare i '
        'dati dell\'app.',
  );
  if (first == null || !context.mounted) return;
  final second = await showPinDialog(
    context,
    title: 'Ripeti il PIN',
    validate: (pin) => pin == first ? null : 'Non è uguale al primo.',
  );
  if (second != null) ref.read(adultLockProvider.notifier).setPin(first);
}

/// Toglie il PIN, dopo averlo chiesto.
Future<void> removeAdultPin(BuildContext context, WidgetRef ref) async {
  final notifier = ref.read(adultLockProvider.notifier);
  final pin = await showPinDialog(
    context,
    title: 'PIN attuale',
    validate: (pin) => notifier.check(pin) ? null : _refusal(notifier),
  );
  if (pin != null) notifier.removePin();
}

String _refusal(AdultLockNotifier notifier) {
  final wait = notifier.attempts.waiting(DateTime.now());
  return wait == null
      ? 'PIN sbagliato.'
      : 'Troppi errori: riprova fra ${wait.inSeconds + 1} secondi.';
}

/// Tastierino numerico: col telecomando si scrive senza aprire la tastiera, al
/// PC vanno anche i tasti. Torna il PIN accettato, null se si annulla.
Future<String?> showPinDialog(
  BuildContext context, {
  required String title,
  String? message,
  String? Function(String pin)? validate,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _PinDialog(title: title, message: message, validate: validate),
    );

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title, this.message, this.validate});

  final String title;
  final String? message;
  final String? Function(String pin)? validate;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  String _pin = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return false;
    }
    final c = event.character;
    if (c != null && RegExp(r'^\d$').hasMatch(c)) {
      _digit(c);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
      return true;
    }
    return false;
  }

  void _digit(String d) {
    if (_pin.length >= kPinLength) return;
    setState(() {
      _error = null;
      _pin += d;
    });
    if (_pin.length < kPinLength) return;
    final error = widget.validate?.call(_pin);
    if (error == null) {
      Navigator.pop(context, _pin);
    } else {
      setState(() {
        _error = error;
        _pin = '';
      });
    }
  }

  void _back() {
    if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Widget _key(Widget child, VoidCallback onTap, {bool autofocus = false}) => Padding(
        padding: const EdgeInsets.all(5),
        child: TvFocusable(
          borderRadius: 12,
          autofocus: autofocus,
          onTap: onTap,
          child: Container(
            width: 56,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: child,
          ),
        ),
      );

  Widget _number(String d) => _key(
        Text(d, style: const TextStyle(color: AppColors.textPrimary, fontSize: 18)),
        () => _digit(d),
        autofocus: d == '1',
      );

  @override
  Widget build(BuildContext context) {
    final note = _error ?? widget.message;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title,
          textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textPrimary)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: '${_pin.length} cifre su $kPinLength',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < kPinLength; i++)
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(i < _pin.length ? Icons.circle : Icons.circle_outlined,
                        size: 14, color: Colors.white),
                  ),
              ],
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(note,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _error == null ? AppColors.textSecondary : AppColors.textPrimary,
                      fontSize: 13,
                    )),
              ),
            ),
          const SizedBox(height: 8),
          for (final row in const ['123', '456', '789'])
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [for (final d in row.split('')) _number(d)],
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 66),
              _number('0'),
              _key(const Icon(Icons.backspace_outlined, size: 18), _back),
            ],
          ),
        ],
      ),
      actions: [AppDialogButton(label: 'Annulla', onTap: () => Navigator.pop(context))],
    );
  }
}

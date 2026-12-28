import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/sync_merge.dart';
import 'app_dialogs.dart';
import 'tv_text_field.dart';

/// Chiede il codice di sincronizzazione. Ritorna il testo digitato, già valido.
class SyncCodeDialog extends StatefulWidget {
  const SyncCodeDialog({super.key});

  @override
  State<SyncCodeDialog> createState() => _SyncCodeDialogState();
}

class _SyncCodeDialogState extends State<SyncCodeDialog> {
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
              'è già attiva. Arrivano playlist, preferiti, cronologia e impostazioni.',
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
              onSubmitted: _confirm,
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

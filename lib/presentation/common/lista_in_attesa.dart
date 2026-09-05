import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Mostrato al posto di una lista salvata (Preferiti, Continua a guardare)
/// quando c'è qualcosa dentro ma non sappiamo ancora se si può far vedere.
///
/// Vedi `AdultGate`: finché il catalogo non risponde, un titolo che nessuno ha
/// mai classificato resta nascosto. Meglio un attimo di attesa che "non c'è
/// niente" seguito da roba che compare — e molto meglio che il contrario.
class ListaInAttesa extends StatelessWidget {
  const ListaInAttesa({super.key, this.fallito = false});

  /// La lista dal server non è arrivata (rete giù, pannello fermo). Si resta
  /// nascosti lo stesso, ma con una spiegazione invece di una rotellina che
  /// gira per sempre.
  final bool fallito;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (fallito)
              const Icon(Icons.cloud_off, size: 40, color: AppColors.textSecondary)
            else
              const SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
            const SizedBox(height: 16),
            Text(
              fallito
                  ? 'Non riesco a leggere la lista dal server.\nRiprova quando c\'è rete.'
                  : 'Un momento…',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

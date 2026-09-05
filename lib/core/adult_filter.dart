const _adultKeywords = [
  'xxx', 'porn', 'adult', 'adulti', 'adultos', 'erotic', 'erotik', 'brazzers',
  '+18', '18+', 'hardcore', 'hentai',
];

/// Heuristic: is this an adult/porn category, judged by its name? Providers
/// label such content clearly (XXX, +18, ADULT, …). Used both to group adult
/// categories in the sidebar and to keep adult content out of the aggregate
/// views (Tutti, Ultimi aggiunti, Preferiti, Continua).
bool isAdultCategory(String name) {
  final n = name.toLowerCase();
  for (final k in _adultKeywords) {
    if (n.contains(k)) return true;
  }
  return RegExp(r'\bsex\b').hasMatch(n);
}

/// Se un elemento salvato sul dispositivo (un preferito, un punto di ripresa)
/// si può mostrare adesso.
///
/// - [nelCatalogo]: cosa dice il catalogo appena caricato — `null` finché non
///   ha risposto in questa sessione;
/// - [ricordato]: cosa aveva stabilito il catalogo l'ultima volta, letto dal
///   disco — `null` se nessuno l'ha mai classificato.
///
/// ⚠️ Non sapere vuol dire NASCONDERE. Prima voleva dire mostrare: l'elenco
/// dei porno si ricava dal catalogo intero, che arriva dalla rete qualche
/// secondo dopo che la schermata è già disegnata, così "Continua a guardare"
/// si apriva con le miniature porno che restavano lì qualche secondo e poi
/// sparivano — davanti a chiunque fosse nella stanza. Un elemento che nessuno
/// ha ancora classificato aspetta il suo turno.
bool mostraItemSalvato({required bool? ricordato, required bool? nelCatalogo}) {
  if (nelCatalogo != null) return !nelCatalogo;
  if (ricordato != null) return !ricordato;
  return false;
}

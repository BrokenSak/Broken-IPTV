import '../data/models/xtream_category.dart';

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
  return _adultTag.hasMatch(n);
}

final _adultTag = RegExp(r'\bsexy?\b|\bv\.?m\.?\s*18\b|\+\s*18\b|\b18\s*\+');

/// Gli id delle categorie per adulti.
///
/// ⚠️ Di un elenco vuoto (il pannello che singhiozza) non si sa niente: chi
/// chiama deve tenere nascosto, non concludere che non c'è porno.
Set<String> adultCategoryIds(Iterable<XtreamCategory> categories) =>
    {for (final c in categories) if (isAdultCategory(c.name)) c.id};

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

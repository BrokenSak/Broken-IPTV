// Xtream panels are notoriously inconsistent: where an object is expected they
// sometimes return an empty JSON array (e.g. "info": [], "episodes": []). A
// plain `value as Map?` cast then throws
// "type 'List<dynamic>' is not a subtype of type 'Map<...>?'". These helpers
// cast defensively so such responses never crash parsing.

/// Returns [v] as a String-keyed map when it really is a map, else an empty map.
Map<String, dynamic> asStringMap(dynamic v) =>
    v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

/// Returns [v] as a String-keyed map when it really is a map, else null.
Map<String, dynamic>? asStringMapOrNull(dynamic v) =>
    v is Map ? v.cast<String, dynamic>() : null;

/// Returns the response as a List, tolerating panels whose PHP emits a JSON
/// object with numeric keys ({"0": {...}, "1": {...}} — what json_encode does
/// to a non-sequential array) instead of a plain array. Null when the data is
/// neither shape.
List<dynamic>? asPanelList(dynamic data) {
  if (data is List) return data;
  if (data is Map &&
      data.isNotEmpty &&
      data.keys.every((k) => int.tryParse(k.toString()) != null)) {
    return data.values.toList();
  }
  return null;
}

/// Un testo del pannello, qualunque cosa abbia mandato: i titoli fatti di sole
/// cifre ("1917") arrivano anche come numeri, gli elenchi come liste. Il vuoto
/// vale come assente.
///
/// ⚠️ Mai `json['name'] as String?`: una voce strana su ventimila faceva sparire
/// il catalogo intero.
String? asText(dynamic v) {
  final text = switch (v) {
    final String s => s.trim(),
    final num n => '$n',
    final List<dynamic> l => l.map(asText).nonNulls.join(', '),
    _ => '',
  };
  return text.isEmpty ? null : text;
}

/// L'anno in testa a "2024" o "2024-03-01"; null per tutto il resto.
int? asYear(dynamic v) {
  final year = int.tryParse(RegExp(r'^\d{4}').stringMatch('${v ?? ''}'.trim()) ?? '');
  return year != null && year > 1880 ? year : null;
}

/// Un id TMDB vero; i pannelli mandano anche "", "0" e null.
String? asTmdbId(dynamic v) {
  final id = int.tryParse('${v ?? ''}'.trim());
  return id != null && id > 0 ? '$id' : null;
}

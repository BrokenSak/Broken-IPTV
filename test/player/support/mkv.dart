import 'dart:io';
import 'dart:typed_data';

/// Una traccia dei video finti di [writeMkv].
class MkvTrack {
  const MkvTrack._(this.type, this.codec, this.language, this.title);

  const MkvTrack.audio(String language, [String? title])
      : this._(2, 'A_PCM/INT/LIT', language, title);

  /// Audio a pacchetti, qualcuno dei quali si può rovinare.
  const MkvTrack.mp2(String language) : this._(2, 'A_MPEG/L2', language, null);
  const MkvTrack.text(String language, [String? title])
      : this._(17, 'S_TEXT/UTF8', language, title);

  /// Sottotitoli fatti di immagini, come quelli dei DVD.
  const MkvTrack.images(String language) : this._(17, 'S_VOBSUB', language, null);

  /// Quelli dei Blu-ray, che il motore non sa leggere.
  const MkvTrack.bluRay(String language) : this._(17, 'S_HDMV/PGS', language, null);

  final int type;
  final String codec;
  final String language;
  final String? title;
}

/// Un Matroska muto fatto a mano, per provare il lettore senza video veri nel
/// progetto.
///
/// [declared] è la durata scritta nell'intestazione, [actual] quanta roba c'è
/// davvero: con [actual] più corto è un film che si interrompe a metà. Con
/// [index] c'è l'indice, e il motore si sposta chiedendo il punto al server.
File writeMkv(
  String path, {
  required int declared,
  int? actual,
  List<MkvTrack> tracks = const [MkvTrack.audio('ita')],
  Set<int> brokenPackets = const {},
  bool index = false,
}) {
  final out = BytesBuilder(copy: false)
    ..add(_element(0x1A45DFA3, [
      ..._uint(0x4286, 1),
      ..._uint(0x42F7, 1),
      ..._uint(0x42F2, 4),
      ..._uint(0x42F3, 8),
      ..._text(0x4282, 'matroska'),
      ..._uint(0x4287, 4),
      ..._uint(0x4285, 2),
    ]))
    // Segmento di lunghezza ignota.
    ..add([..._bytes(0x18538067), 0x01, for (var i = 0; i < 7; i++) 0xff]);
  final start = out.length;
  out
    ..add(_element(0x1549A966, [
      ..._uint(0x2AD7B1, 1000000),
      ..._float(0x4489, declared * 1000),
      ..._text(0x4D80, 'prova'),
      ..._text(0x5741, 'prova'),
    ]))
    ..add(_element(0x1654AE6B, [
      for (final (i, t) in tracks.indexed)
        ..._element(0xAE, [
          ..._uint(0xD7, i + 1),
          ..._uint(0x73C5, i + 1),
          ..._uint(0x83, t.type),
          ..._uint(0x88, i == 0 ? 1 : 0),
          ..._uint(0x9C, 0),
          ..._text(0x22B59C, t.language),
          if (t.title != null) ..._text(0x536E, t.title!),
          ..._text(0x86, t.codec),
          if (t.codec == 'A_PCM/INT/LIT')
            ..._element(0xE1, [..._float(0xB5, 8000), ..._uint(0x9F, 1), ..._uint(0x6264, 8)]),
          if (t.codec == 'A_MPEG/L2')
            ..._element(0xE1, [..._float(0xB5, 48000), ..._uint(0x9F, 2)]),
        ]),
    ]));

  final silence = Uint8List(800)..fillRange(0, 800, 128);
  final mp2 = Uint8List(576)..setAll(0, [0xff, 0xfd, 0xa4]);
  final broken = Uint8List(576)..fillRange(0, 576, 0x55);
  final clusters = <List<int>>[];
  for (var second = 0; second < (actual ?? declared); second++) {
    final from = second * 1000;
    final cluster = BytesBuilder(copy: false)..add(_uint(0xE7, from));
    final blocks = <(int, int, List<int>)>[
      for (final (i, t) in tracks.indexed)
        if (t.codec == 'A_PCM/INT/LIT')
          for (var ms = 0; ms < 1000; ms += 100) (ms, i + 1, silence)
        else if (t.codec == 'A_MPEG/L2')
          for (var n = (from + 23) ~/ 24; n * 24 < from + 1000; n++)
            (n * 24 - from, i + 1, brokenPackets.contains(n) ? broken : mp2),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (ms, track, data) in blocks) {
      cluster.add(_element(0xA3, [0x80 | track, ms >> 8, ms & 0xff, 0x80, ...data]));
    }
    for (final (i, t) in tracks.indexed) {
      if (t.codec != 'S_TEXT/UTF8') continue;
      cluster.add(_element(0xA0, [
        ..._element(0xA1, [0x80 | (i + 1), 0, 0, 0, ...'riga $second'.codeUnits]),
        ..._uint(0x9B, 900),
      ]));
    }
    clusters.add(_element(0x1F43B675, cluster.toBytes()));
  }
  if (index) {
    List<int> cues(int first) {
      var at = first;
      return _element(0x1C53BB6B, [
        for (final (second, c) in clusters.indexed)
          ..._element(0xBB, [
            ..._wide(0xB3, second * 1000),
            ..._element(0xB7, [..._uint(0xF7, 1), ..._wide(0xF1, (at += c.length) - c.length)]),
          ]),
      ]);
    }

    // I numeri sono tutti larghi uguali: la lunghezza non cambia coi valori.
    out.add(cues(out.length - start + cues(0).length));
  }
  clusters.forEach(out.add);
  return File(path)..writeAsBytesSync(out.toBytes());
}

List<int> _bytes(int v) {
  final out = <int>[];
  do {
    out.insert(0, v & 0xff);
    v >>= 8;
  } while (v > 0);
  return out;
}

List<int> _element(int id, List<int> data) => [
      ..._bytes(id),
      0x01,
      for (var shift = 48; shift >= 0; shift -= 8) (data.length >> shift) & 0xff,
      ...data,
    ];

List<int> _uint(int id, int v) => _element(id, _bytes(v));
List<int> _wide(int id, int v) =>
    _element(id, (ByteData(8)..setUint64(0, v)).buffer.asUint8List());
List<int> _text(int id, String s) => _element(id, s.codeUnits);
List<int> _float(int id, num v) =>
    _element(id, (ByteData(8)..setFloat64(0, v.toDouble())).buffer.asUint8List());

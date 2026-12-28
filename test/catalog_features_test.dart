import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/core/track_labels.dart';
import 'package:broken_iptv/data/models/vod_item.dart';
import 'package:broken_iptv/data/models/watch_progress.dart';
import 'package:broken_iptv/data/repositories/watch_progress_repository.dart';
import 'package:broken_iptv/data/services/storage_service.dart';
import 'package:broken_iptv/state/catalog_sort.dart';

void main() {
  group('ordinamento', () {
    const items = [
      VodItem(streamId: '1', name: 'zeta', categoryId: '', rating: 5, added: 3),
      VodItem(streamId: '2', name: 'Èlite', categoryId: '', added: 9),
      VodItem(streamId: '3', name: 'Alfa', categoryId: '', rating: 9, added: 3),
    ];
    List<String> by(CatalogSort s) => sortCatalog(items, s,
        name: (m) => m.name,
        rating: (m) => m.rating,
        added: (m) => m.added).map((m) => m.streamId).toList();

    test('per nome (accenti compresi), voto e data; a parità resta l\'ordine', () {
      expect(by(CatalogSort.original), ['1', '2', '3']);
      expect(by(CatalogSort.name), ['3', '2', '1']);
      expect(by(CatalogSort.rating), ['3', '1', '2']);
      expect(by(CatalogSort.recent), ['2', '1', '3']);
    });
  });

  group('sottotitoli', () {
    const forced = (id: '3', language: 'ita', title: 'Forced');
    const ita = (id: '4', language: 'it-IT', title: null);
    const eng = (id: '5', language: 'eng', title: 'SDH');

    test('etichette distinte', () {
      expect(trackLabels([forced, ita, eng, eng]),
          ['Italiano (forzati)', 'Italiano', 'Inglese', 'Inglese 2']);
      expect(trackLabel((id: '7', language: null, title: null)), 'Traccia 7');
    });

    test('la lingua ricordata, poi l\'italiano, mai i forzati se c\'è di meglio', () {
      expect(preferredSubtitle([forced, ita, eng], null), '4');
      expect(preferredSubtitle([forced, ita, eng], 'Inglese'), '5');
      expect(preferredSubtitle([forced, eng], null), '3');
      expect(preferredSubtitle([eng], null), isNull);
    });
  });

  group('audio', () {
    const eng = (id: '1', language: 'eng', title: 'Dolby Digital 5.1');
    const ita = (id: '2', language: 'ita', title: 'Stereo');
    const comment = (id: '3', language: 'ita', title: 'Commento del regista');
    const onlyTitle = (id: '4', language: null, title: 'Audio Italiano AC3');
    const nothing = (id: '5', language: null, title: 'Digital');

    test('parte in italiano, per lingua o per nome intero', () {
      expect(preferredAudio([eng, ita]), '2');
      expect(preferredAudio([eng, onlyTitle]), '4');
      expect(preferredAudio([eng, nothing]), isNull, reason: '«Digital» contiene «ita»');
      expect(preferredAudio([comment, ita]), '2');
      expect(preferredAudio([eng, comment]), '3');
    });

    test('la scelta fatta a mano regge a una caduta e all\'episodio dopo', () {
      expect(preferredAudio([eng, ita], chosen: eng), '1');
      const other = (id: '7', language: 'en', title: null);
      expect(preferredAudio([ita, other], chosen: eng), '7');
      expect(preferredAudio([ita, nothing], chosen: eng), '2');
    });
  });

  group('segna come visto', () {
    final repo = WatchProgressRepository();
    WatchProgress episode(String id, {required int at, int? position}) => position == null
        ? WatchProgress.watched(
            kind: WatchKind.series, seriesId: 's', episodeId: id, name: 'S', url: '', updatedAt: at)
        : WatchProgress(
            kind: WatchKind.series, vodId: null, seriesId: 's', episodeId: id,
            episodeLabel: null, name: 'S', imageUrl: null, url: '',
            positionMs: position, durationMs: 100000, updatedAt: at);

    setUpAll(() async {
      final dir = Directory.systemTemp.createTempSync('broken_iptv_watched');
      await StorageService.init(testPath: dir.path);
    });
    setUp(() => StorageService.watchProgressBox.clear());

    test('risulta visto, e resta tale dopo il salvataggio', () async {
      await repo.save(episode('1', at: 5));
      final back = repo.getAll().single;
      expect(back.finished, isTrue);
      expect(back.marked, isTrue);
      expect(back.resumable, isFalse);
    });

    test('spuntare una stagione non la mette in Continua a guardare', () async {
      await repo.save(episode('1', at: 5));
      expect(repo.continueSeries(), isEmpty);
      await repo.save(episode('2', at: 1, position: 40000));
      expect(repo.continueSeries().single.episodeId, '2',
          reason: 'si continua da ciò che si stava guardando, non dalla spunta');
    });

    test('riguardarlo davvero sostituisce la spunta', () {
      final marked = episode('1', at: 5);
      expect(shouldWriteProgress(positionMs: 60000, existingPositionMs: marked.positionMs), isTrue);
    });
  });
}

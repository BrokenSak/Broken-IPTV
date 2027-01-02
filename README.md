<div align="center">

<img src="assets/icon/app_icon.png" width="96" alt="Icona di Broken IPTV">

# Broken IPTV

**Player IPTV per Android e Windows da un unico codebase Flutter.**<br>
Pannelli Xtream Codes e playlist M3U + XMLTV, con EPG, VOD e serie.

[![Release](https://img.shields.io/github/v/release/BrokenSak/Broken-IPTV?label=release&color=2ea44f)](https://github.com/BrokenSak/Broken-IPTV/releases/latest)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Piattaforme](https://img.shields.io/badge/piattaforme-Android%20%C2%B7%20Windows-555555)](#download)

[Download](#download) · [Caratteristiche](#caratteristiche) · [Build dal sorgente](#build-dal-sorgente)

</div>

> [!IMPORTANT]
> Broken IPTV è un **player generico**: non include né distribuisce contenuti, canali o playlist.
> Le credenziali del proprio abbonamento si inseriscono all'avvio e restano sul dispositivo. Se si attiva la
> [sincronizzazione](#-sincronizzazione), passano ai propri altri dispositivi insieme a preferiti e cronologia:
> partono già cifrate, il server non può leggerle.

## Download

Dalla [pagina delle release](https://github.com/BrokenSak/Broken-IPTV/releases/latest):

| Piattaforma | File | Note |
|---|---|---|
| **Android** — telefono, tablet e TV | `BrokenIPTV.apk` | App sideload: Play Protect può chiedere conferma («Più dettagli» → «Installa comunque») |
| **Windows** 10/11 | `BrokenIPTV.exe` | Installer per utente, nessun privilegio di amministratore |
| **Windows** 10/11, senza installare | `BrokenIPTVPortatile.zip` | Si estrae e si avvia, anche da chiavetta. I dati, password della playlist compresa, stanno nella cartella `dati`: chi ha la chiavetta ha anche quelli |

## Caratteristiche

### 🏠 Home
- **Continua a guardare**, film e serie insieme
- Consigli dalle classifiche di TMDB — tendenze, film appena usciti, serie nuove, i migliori di sempre —
  mostrando **solo i titoli che sono nella tua playlist**
- L'abbinamento avviene sul dispositivo: l'elenco dei tuoi titoli non viene inviato a nessuno

### 📺 TV in diretta
- Canali per categoria, con **EPG** sotto la lista e offset orario configurabile
- Overlay con l'elenco dei canali direttamente nel player
- Guida completa scaricata in una sola richiesta (`xmltv.php`), con cache locale per profilo

### 🎬 Film e serie
- Cataloghi VOD con dettaglio, descrizione e stagioni
- Nelle playlist M3U gli episodi (`S01E02`, `1x02`) diventano serie
- **Continua a guardare** e **Ultimi aggiunti** sempre a portata di mano
- Ripresa della riproduzione dal punto in cui si era rimasti
- **Salta riassunto**, **Salta sigla** e **Prossimo episodio** al momento giusto, coi tempi di
  [TheIntroDB](https://theintrodb.org), [SkipDB](https://skipdb.tv) e [IntroDB](https://introdb.app): ciò che non sa uno lo
  dicono gli altri, se vale per quel video. Guardando una puntata, il dispositivo chiede a loro i suoi tempi; che
  serie è (nome, numero IMDb) si cerca su TMDB passando dal nostro server.
  Per le categorie per adulti non si chiede niente

### 🔍 Esperienza
- **Ricerca globale** su canali, film e serie, con anteprime
- **Preferiti** per ogni tipo di contenuto
- Gruppo **Adulti** escluso da ricerca e viste aggregate, con **PIN** facoltativo
- Film e serie **ordinabili** per nome, voto o data; **segna come visto** a mano, anche una stagione intera
- Tema scuro «liquid glass», schermo intero
- **Più playlist**, ciascuna con i suoi preferiti e la sua cronologia

### 🔄 Sincronizzazione
- **Playlist** (password compresa), **preferiti**, **Continua a guardare** e **impostazioni** uguali su telefono, TV
  e PC, senza account e senza limite di dispositivi
- Si attiva da **Impostazioni → Sincronizzazione**: il primo dispositivo crea un codice, sugli altri lo si inserisce,
  e un dispositivo nuovo è pronto senza riscrivere la playlist
- Dati cifrati sul dispositivo (AES-GCM) con una chiave ricavata dal codice, che non viene mai inviato
- ⚠️ Il codice vale come una password: chi lo ha, ha anche la playlist
- Backend su Cloudflare Workers, in [`sync_worker/`](sync_worker/)

### ⚙️ Player
- Motore `media_kit` (libmpv): scelta della lingua di audio e sottotitoli, rapporto d'aspetto, velocità e salti configurabili
- Riconnessione automatica, anche quando il server si blocca, e passaggio automatico da `.ts` a `.m3u8`
- Riquadro account (stato, scadenza, connessioni) e prova della velocità integrata

## Stack

Flutter · Riverpod · go_router · media_kit · Hive CE · dio · flutter_secure_storage · window_manager

## Build dal sorgente

Prerequisiti: [Flutter](https://docs.flutter.dev/get-started/install) 3.x su canale stable. Per Android servono
Android SDK e JDK; per l'installer Windows serve [Inno Setup 6](https://jrsoftware.org/isinfo.php).

```bash
flutter pub get
flutter analyze && flutter test

# Windows — EXE in build/windows/x64/runner/Release/
flutter build windows --release

# Installer Windows (dopo la build release) — output: installer/output/BrokenIPTV.exe
ISCC installer/broken_iptv.iss

# Android — APK in build/app/outputs/flutter-apk/app-stabile-release.apk
flutter build apk --release --flavor stabile
```

> [!NOTE]
> La release Android è firmata con un keystore locale: `android/key.properties` e il file `.jks`
> **non sono nel repository**. Senza di essi si può comunque buildare e firmare con le proprie chiavi.

## Crediti

I consigli della Home usano i dati di [The Movie Database](https://www.themoviedb.org). Questo prodotto usa
l'API di TMDB ma non è approvato né certificato da TMDB.

I tempi di riassunti, sigle e titoli di coda vengono da [TheIntroDB](https://theintrodb.org),
[SkipDB](https://skipdb.tv) e [IntroDB](https://introdb.app); gli ultimi due danno i dati con licenza
[ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/).

## Licenza

Progetto a uso personale, distribuito senza alcuna garanzia.

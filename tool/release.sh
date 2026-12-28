#!/usr/bin/env bash
#
# Due canali, un comando.
#
#   tool/release.sh beta ["note"]   costruisce DUE app e le carica SOLO sulla
#                                   pre-release `beta`. version.json NON si
#                                   tocca: nessun dispositivo riceve niente.
#
#                                   BrokenIPTVProva.*  la installi tu: pacchetto
#                                     `...broken_iptv.prova`, nome "Broken IPTV
#                                     Prova", dati suoi. Si
#                                     affianca all'app vera invece di
#                                     sostituirla, e non si aggiorna da sola.
#                                   BrokenIPTV.*  la gemella stabile, che
#                                     `promuovi` copiera' cosi' com'e'.
#   tool/release.sh promuovi "note" prende gli asset GIA' PROVATI dalla beta,
#                                   li copia sulla release stabile e alza
#                                   version.json (poi push).
#   tool/release.sh stato           dice a che punto sono i due canali.
#
# Perche' `promuovi` non ricostruisce: il file che va a tutti dev'essere lo
# STESSO che hai provato, byte per byte. Ricostruire vorrebbe dire pubblicare
# un binario che nessuno ha mai aperto. Per lo stesso motivo versione e build
# di version.json vengono LETTE dall'APK scaricata, non ridigitate: e' l'unico
# modo di non poterle sbagliare.
#
# ⚠️ L'ordine di pubblicazione e' vincolato: prima gli asset, poi version.json.
# Al contrario, un'app che si aggiorna nella finestra intermedia vede il build
# nuovo e scarica ancora i file vecchi.
#
# ⚠️ La pre-release e' privata solo nel senso che nessuno ci viene mandato: il
# repo e' pubblico, quindi chi conosce il link puo' scaricarla. Non e' un
# segreto, e' un canale silenzioso.
set -euo pipefail

cd "$(dirname "$0")/.."

REPO_TAG_STABILE="v1.0.0"
REPO_TAG_BETA="beta"
APK_LOCALE="build/app/outputs/flutter-apk/app-release.apk"
EXE_LOCALE="installer/output/BrokenIPTV.exe"
SDK="/c/Android/sdk"
AAPT="$SDK/build-tools/35.0.0/aapt2.exe"
ISCC="/c/Users/aless/AppData/Local/Programs/Inno Setup 6/ISCC.exe"

export ANDROID_HOME="$SDK"
export JAVA_HOME="${JAVA_HOME:-/c/Android/jdk-21.0.13.1+2}"
export PATH="/c/src/flutter/bin:$SDK/platform-tools:$PATH"

VERSION_URL="https://raw.githubusercontent.com/BrokenSak/Broken-IPTV/main/version.json"

# Da cosa nasce il programma: se cambia dopo la beta, la beta va rifatta.
SORGENTI=(lib assets android windows installer pubspec.yaml pubspec.lock)

fermati() { echo "$*" >&2; exit 1; }

# Un campo del JSON in ingresso.
campo() { node -e 'console.log(JSON.parse(require("fs").readFileSync(0, "utf8"))[process.argv[1]])' "$1"; }

# La build Windows, con accanto i file di Visual C++: su un PC altrui possono
# mancare, e l'app non si aprirebbe.
compila_windows() {
  local crt
  crt="$(ls -d "/c/Program Files (x86)/Microsoft Visual Studio/2022/BuildTools/VC/Redist/MSVC/"*/x64/Microsoft.VC*.CRT | tail -1)"
  flutter build windows --release "$@"
  cp "$crt"/msvcp140*.dll "$crt"/vcruntime140*.dll build/windows/x64/runner/Release/
}

# La versione portatile: la stessa build, più il file che la fa diventare tale.
#   portatile <cartella dentro lo zip> <zip>
portatile() {
  local base="build/portatile"
  rm -rf "$base"
  mkdir -p "$base/$1"
  cp -r build/windows/x64/runner/Release/. "$base/$1/"
  cp installer/portatile.txt "$base/$1/portatile.txt"
  rm -f "$2"
  # Il tar di Windows, che sa scrivere gli zip: quello di Git Bash no.
  /c/Windows/System32/tar.exe -a -c -f "$2" -C "$base" "$1"
}

# L'antivirus a volte tiene aperto l'EXE appena creato e Inno Setup si arrende
# ("EndUpdateResource failed"): dopo qualche secondo passa.
installer() {
  local giro
  for giro in 1 2 3; do
    "$ISCC" "$1" >/dev/null && return 0
    sleep 5
  done
  return 1
}

msg() { printf '\n\033[1m%s\033[0m\n' "$*"; }

versione_apk() { "$AAPT" dump badging "$1" 2>/dev/null | sed -n 1p; }

# ⚠️ Con un'altra firma Android rifiuta l'aggiornamento su tutti i dispositivi.
firma_giusta() {
  "$JAVA_HOME/bin/java" -jar "$SDK/build-tools/35.0.0/lib/apksigner.jar" verify --print-certs "$1" \
    | grep -q 'CN=Broken IPTV' || fermati "$1 non ha la firma di Broken IPTV."
}

comando_beta() {
  [ -z "$(git status --porcelain)" ] || fermati "Ci sono modifiche fuori dai commit: la beta deve dire da dove nasce."
  [ -f android/key.properties ] || fermati "Manca android/key.properties: l'APK uscirebbe con la firma sbagliata."

  msg "1/6  Controlli (analyze + test): niente build su codice rotto."
  rm -rf build/unit_test_assets 2>/dev/null || true
  # Insieme: non dipendono l'uno dall'altro.
  flutter analyze & local analisi=$!
  flutter test & local prove=$!
  local esito=0
  wait "$analisi" || esito=1
  wait "$prove" || esito=1
  [ "$esito" = 0 ] || fermati "Controlli falliti: non compilo."

  # Si costruiscono DUE app, non una:
  #   prova   = quella che installi tu, pacchetto e dati suoi, si affianca
  #   stabile = il gemello identico che verra' promosso senza ricompilare
  # Cosi' quello che va a tutti e' un binario nato nello stesso momento di
  # quello che hai provato, non una ricostruzione fatta giorni dopo.
  msg "2/6  APK di prova (com.brokeniptv.broken_iptv.prova)"
  powershell -Command "Remove-Item -Recurse -Force build\app -ErrorAction SilentlyContinue" 2>/dev/null || true
  flutter build apk --release --flavor prova --dart-define=BETA=true

  msg "3/6  APK gemella stabile"
  flutter build apk --release --flavor stabile

  msg "4/6  Windows: copia di prova e gemella stabile"
  powershell -Command "Get-Process | Where-Object {\$_.Name -match 'broken_iptv|BrokenIPTV'} | Stop-Process -Force -ErrorAction SilentlyContinue" 2>/dev/null || true
  compila_windows --dart-define=BETA=true
  installer installer/broken_iptv_prova.iss
  mkdir -p "app pronte"
  portatile "Broken IPTV Prova" "app pronte/BrokenIPTVProvaPortatile.zip"
  compila_windows
  installer installer/broken_iptv.iss
  portatile "Broken IPTV" "app pronte/BrokenIPTVPortatile.zip"

  msg "5/6  Copia in 'app pronte/'"
  mkdir -p "app pronte"
  cp build/app/outputs/flutter-apk/app-prova-release.apk "app pronte/BrokenIPTVProva.apk"
  cp build/app/outputs/flutter-apk/app-stabile-release.apk "app pronte/BrokenIPTV.apk"
  cp installer/output/BrokenIPTVProva.exe "app pronte/BrokenIPTVProva.exe"
  cp "$EXE_LOCALE" "app pronte/BrokenIPTV.exe"
  versione_apk "app pronte/BrokenIPTVProva.apk"
  versione_apk "app pronte/BrokenIPTV.apk"
  firma_giusta "app pronte/BrokenIPTVProva.apk"
  firma_giusta "app pronte/BrokenIPTV.apk"
  # Da quale commit, e quali file: `promuovi` controlla che siano ancora questi.
  (
    cd "app pronte"
    git rev-parse HEAD
    sha256sum BrokenIPTV.apk BrokenIPTV.exe BrokenIPTVPortatile.zip
  ) > "app pronte/origine.txt"

  msg "6/6  Carico sulla PRE-RELEASE (nessuno la riceve automaticamente)"
  gh release upload "$REPO_TAG_BETA"     "app pronte/BrokenIPTVProva.apk" "app pronte/BrokenIPTVProva.exe"     "app pronte/BrokenIPTV.apk" "app pronte/BrokenIPTV.exe"     "app pronte/BrokenIPTVProvaPortatile.zip" "app pronte/BrokenIPTVPortatile.zip" "app pronte/origine.txt" --clobber
  if [ $# -gt 0 ]; then
    gh release edit "$REPO_TAG_BETA" --notes "$1"
  fi

  cat <<FINE

Fatto. Da installare tu (si affianca all'app vera, non la sostituisce):
  Firestick   adb install -r "app pronte/BrokenIPTVProva.apk"
  Windows     lancia "app pronte/BrokenIPTVProva.exe"
  Portatile   estrai "app pronte/BrokenIPTVProvaPortatile.zip"
  Telefono    https://github.com/BrokenSak/Broken-IPTV/releases/download/$REPO_TAG_BETA/BrokenIPTVProva.apk

La copia di prova ha playlist e preferiti SUOI, e non si
aggiorna da sola. version.json non e' stato toccato.
Quando sei convinto:  tool/release.sh promuovi "cosa cambia, in italiano"
FINE
}

comando_promuovi() {
  [ $# -ge 1 ] || fermati "Servono le note per gli utenti: tool/release.sh promuovi \"testo\""
  local note="$1"
  # version.json lo leggono da main: scritto altrove non lo vedrebbe nessuno.
  # Può essere già cambiato, se un giro precedente si è fermato a metà.
  [ "$(git branch --show-current)" = main ] || fermati "Si promuove dal ramo main."
  [ -z "$(git status --porcelain -- . ':!version.json')" ] || fermati "Ci sono modifiche fuori dai commit."
  git fetch -q origin main
  git merge-base --is-ancestor origin/main HEAD || fermati "Su GitHub main è più avanti: prima un git pull."
  local tmp
  tmp="$(mktemp -d)"
  # Il valore va messo adesso: all'uscita la variabile locale non c'è più.
  trap "rm -rf '$tmp'" EXIT

  # Si promuove la GEMELLA STABILE caricata insieme alla copia di prova: stesso
  # commit, stesso momento, nessuna ricompilazione. Quello che hai installato tu
  # era il suo gemello col pacchetto `.prova` (diverso per forza, o non si
  # sarebbe potuto affiancare).
  msg "1/4  Scarico dalla beta la gemella stabile (non ricostruisco)"
  gh release download "$REPO_TAG_BETA" --dir "$tmp" \
    --pattern 'BrokenIPTV.apk' --pattern 'BrokenIPTV.exe' \
    --pattern 'BrokenIPTVPortatile.zip' --pattern origine.txt --clobber
  [ -f "$tmp/origine.txt" ] || fermati "La beta non dice da dove nasce: rifalla."
  # Tutti e tre, e gli stessi: gh non si lamenta se un file manca.
  (cd "$tmp" && tail -n +2 origine.txt | sha256sum --check --quiet) \
    || fermati "I file della beta non sono quelli compilati insieme: rifalla."
  git diff --quiet "$(head -1 "$tmp/origine.txt")" HEAD -- "${SORGENTI[@]}" \
    || fermati "Il programma è cambiato dopo la beta: rifalla."

  local badging build versione
  badging="$(versione_apk "$tmp/BrokenIPTV.apk")"
  build="$(sed -n "s/.*versionCode='\([0-9]*\)'.*/\1/p" <<<"$badging")"
  versione="$(sed -n "s/.*versionName='\([^']*\)'.*/\1/p" <<<"$badging")"
  [ -n "$build" ] && [ -n "$versione" ] || fermati "APK illeggibile: $badging"
  echo "  in promozione: $versione (build $build)"

  local build_online
  build_online="$(curl -fsS "$VERSION_URL" | campo build)"
  [ "$build" -gt "$build_online" ] \
    || fermati "Il build online e' gia' $build_online: questa beta non e' piu' recente."

  msg "2/4  Asset sulla release stabile (PRIMA di version.json)"
  gh release upload "$REPO_TAG_STABILE" \
    "$tmp/BrokenIPTV.apk" "$tmp/BrokenIPTV.exe" "$tmp/BrokenIPTVPortatile.zip" --clobber

  msg "3/4  version.json"
  # Le impronte dei file: l'app non apre un aggiornamento che non corrisponde.
  node - "$build" "$versione" "$note" "$tmp/BrokenIPTV.apk" "$tmp/BrokenIPTV.exe" <<'JS'
const fs = require('fs'), { createHash } = require('crypto');
const [build, version, notes, apk, exe] = process.argv.slice(2);
const impronta = (f) => createHash('sha256').update(fs.readFileSync(f)).digest('hex');
const d = JSON.parse(fs.readFileSync('version.json', 'utf8'));
Object.assign(d, {
  build: Number(build), version, notes, apkSha256: impronta(apk), exeSha256: impronta(exe),
});
fs.writeFileSync('version.json', JSON.stringify(d, null, 2) + '\n');
JS

  msg "4/4  Commit e push"
  git diff --quiet HEAD -- version.json || git commit -m "chore(release): $versione+$build in stabile

Promossa dalla beta senza ricostruire: il binario e' lo stesso provato." -- version.json
  git push origin main

  # La pagina dei download: nessuno la riscriveva, ed era ferma alla 1.8.1. A
  # questo punto la versione è già di tutti: se va storto lo si dice e basta.
  gh release edit "$REPO_TAG_STABILE" --title "Broken IPTV $versione" --notes "$note

- **Android e Fire TV**: \`BrokenIPTV.apk\`
- **Windows**: \`BrokenIPTV.exe\`
- **Windows senza installare**: \`BrokenIPTVPortatile.zip\`" >/dev/null \
    || echo "ATTENZIONE: la descrizione della pagina dei download e' rimasta quella vecchia."

  echo
  echo "Pubblicata. Gli altri dispositivi la vedranno al prossimo avvio."
}

comando_stato() {
  local online
  online="$(curl -s "$VERSION_URL")"
  echo "STABILE (quella che ricevono tutti)"
  echo "  $(campo version <<<"$online")  build $(campo build <<<"$online")"
  echo "BETA (solo installazione a mano)"
  local tmp; tmp="$(mktemp -d)"
  if gh release download "$REPO_TAG_BETA" --dir "$tmp" --pattern 'BrokenIPTV.apk' --clobber >/dev/null 2>&1; then
    echo "  $(versione_apk "$tmp/BrokenIPTV.apk" | sed "s/.*versionName='\([^']*\)'.*/\1/") (dall'APK caricata)"
  else
    echo "  nessuna"
  fi
  rm -rf "$tmp"
  echo "In lavorazione qui:"
  echo "  $(grep '^version:' pubspec.yaml)"
}

case "${1:-}" in
  beta)     shift; comando_beta "$@" ;;
  promuovi) shift; comando_promuovi "$@" ;;
  stato)    comando_stato ;;
  *)
    sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac

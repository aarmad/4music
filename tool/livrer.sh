#!/bin/bash
# Prépare une version complète dans livraison/ : l'APK, l'installateur Windows
# et leur description signée. À lancer sur le PC qui a les clés.
#
#   CLES=<dossier des clés> ISCC=<chemin d'ISCC.exe> bash tool/livrer.sh "Ce qui change" "Autre chose"
#
# Le numéro de version se change d'abord dans pubspec.yaml. L'adresse du dossier
# reste écrite dans l'appli : travailler dans une copie du dépôt placée hors du
# dossier personnel, par exemple C:\dev.
set -e
cd "$(dirname "$0")/.."
: "${CLES:?Donne le dossier des clés}" "${ISCC:?Donne le chemin d ISCC.exe}"
FLUTTER="${FLUTTER:-flutter}"
version=$(sed -n 's/^version: \([0-9.]*\)+.*/\1/p' pubspec.yaml)
mkdir -p livraison

"$FLUTTER" build apk --release --target-platform android-arm,android-arm64
cp build/app/outputs/flutter-apk/app-release.apk "livraison/4music-$version.apk"

# Rien d'une ancienne version ne doit rester dans l'installateur.
rm -rf build/windows/x64/runner/Release
"$FLUTTER" build windows --release
MSYS_NO_PATHCONV=1 "$ISCC" /Q "/DVersion=$version" installer/4music.iss

"${DART:-dart}" run tool/version.dart signer "$CLES" livraison "$@"
ls -l livraison

# Rien de personnel ne doit partir avec l'appli.
release=build/windows/x64/runner/Release
nom="${USERNAME:-$USER}"
if [ -n "$nom" ] && grep -a -i -l "$nom" "$release"/*.exe "$release"/*.dll "$release"/data/app.so; then
  echo "Le nom « $nom » est écrit dans ces fichiers. Recommence depuis un dossier neutre."
  exit 1
fi

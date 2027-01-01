# 4music

Lecteur de musique personnel pour Android et Windows, écrit en Flutter.

On ajoute un MP3 ou un FLAC, l'appli s'occupe du reste. Projet privé, sans service payant ni serveur.

## Ce que fait l'appli

- **Ajout** : fichiers, dossiers entiers, glisser-déposer, « Partager » et « Ouvrir avec ». L'appli garde sa propre copie, les fichiers d'origine ne sont jamais modifiés.
- **Infos et pochettes** : lues dans le fichier, puis cherchées avec AcoustID, MusicBrainz et la Cover Art Archive. Tout se corrige à la main.
- **Paroles** : fichier `.lrc`, puis LRCLIB. Elles défilent ligne par ligne et se décalent.
- **Playlists des autres lecteurs** : un fichier `.m3u` ou `.m3u8` est refait avec les morceaux retrouvés.
- **Lecteur** : bibliothèque, recherche, playlists, file d'attente, mix, favoris, historique, minuteur, volume égal, enchaînement sans blanc ou en fondu, écran verrouillé, touches multimédia, widget et égaliseur du téléphone.
- **Mises à jour** : l'appli se met à jour seule depuis les versions publiées ici. Elle vérifie leur signature avant de les installer.

À venir : synchro entre appareils par Google Drive, puis paroles calées sur le PC avec WhisperX.

## Compiler

Il faut Flutter 3.50 ou plus récent.

```
flutter pub get
flutter run -d windows
flutter build apk
flutter test
```

Aucune clé n'est fournie dans ce dépôt. Celles dont l'appli a besoin se saisissent dans ses réglages.

`tool/livrer.sh` prépare une version complète : l'APK, l'installateur Windows et leur description signée.

## Bibliothèques incluses

`native/` contient l'analyse du son : empreinte et volume perçu. Origine et licences sont dans [native/LISEZ-MOI.md](native/LISEZ-MOI.md).

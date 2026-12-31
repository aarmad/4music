# Analyse audio

`analyse.cpp` lit un MP3 ou un FLAC et rend son empreinte audio et son volume perçu.

Bibliothèques reprises telles quelles :

- `chromaprint/` : [Chromaprint](https://github.com/acoustid/chromaprint) 1.6.2, licence MIT. La partie issue de FFmpeg (LGPL) n'est pas reprise : `analyse.cpp` fait lui-même le changement de fréquence.
- `kissfft/` : [KISS FFT](https://github.com/mborgerding/kissfft), tel que livré avec Chromaprint, licence BSD.
- `dr_libs/` : [dr_mp3 et dr_flac](https://github.com/mackron/dr_libs), 31 décembre 2026, domaine public ou MIT-0.

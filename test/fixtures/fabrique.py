"""Fabrique les petits fichiers audio des tests : des sons générés, jamais de vraie musique.

Usage : python fabrique.py (ffmpeg doit être installé). Les fichiers produits
sont versionnés, ce script ne sert qu'à les refaire.
"""

import pathlib
import struct
import subprocess

ICI = pathlib.Path(__file__).parent


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], check=True, cwd=ICI)


def son(duree=2, hz=440, rate=44100, canaux=2):
    return ["-f", "lavfi", "-i", f"sine=frequency={hz}:sample_rate={rate}:duration={duree}", "-ac", str(canaux)]


NET = ["-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact"]
MP3 = ["-c:a", "libmp3lame", "-b:a", "32k"]


def taille(n):
    return bytes([(n >> 21) & 127, (n >> 14) & 127, (n >> 7) & 127, n & 127])


def bloc(nom, corps, version=3, drapeaux=b"\0\0"):
    t = taille(len(corps)) if version == 4 else struct.pack(">I", len(corps))
    return nom.encode() + t + drapeaux + corps


def id3(blocs, version=3, drapeaux=0, bourrage=64):
    corps = b"".join(blocs) + b"\0" * bourrage
    return b"ID3" + bytes([version, 0, drapeaux]) + taille(len(corps)) + corps


def latin(texte):
    return b"\0" + texte.encode("cp1252")


def utf16(texte):
    return b"\1" + b"\xff\xfe" + texte.encode("utf-16-le")


def main():
    ffmpeg("-f", "lavfi", "-i", "color=c=0x234a49:s=48x48:d=1", "-frames:v", "1", "-fflags", "+bitexact", "pochette.png")
    tags = [
        "-metadata", "title=Marée basse", "-metadata", "artist=Petit Large", "-metadata", "album=Rivages",
        "-metadata", "album_artist=Petit Large", "-metadata", "track=3/9", "-metadata", "disc=1/2",
        "-metadata", "date=2024-05-17", "-metadata", "genre=Chanson",
    ]
    image = ["-i", "pochette.png", "-map", "0:a", "-map", "1:v", "-c:v", "copy", "-disposition:v", "attached_pic"]
    # Trois écritures courantes des tags MP3.
    ffmpeg(*son(), *image, *MP3, *tags, "-id3v2_version", "3", "-metadata:s:v", "comment=Cover (front)", "v23.mp3")
    ffmpeg(*son(), *image, *MP3, *tags, "-id3v2_version", "4", "-metadata:s:v", "comment=Cover (front)", "v24.mp3")
    # ID3v1 : 128 octets à la fin du fichier, écrits à la main.
    ffmpeg(*son(), *NET, *MP3, "-id3v2_version", "0", "v1.mp3")
    champ = lambda texte, taille: texte.encode("cp1252")[:taille].ljust(taille, b"\0")
    with open("v1.mp3", "ab") as f:
        f.write(b"TAG" + champ("Marée basse", 30) + champ("Petit Large", 30) + champ("Rivages", 30) + b"2024" + champ("", 28) + b"\0" + bytes([3, 13]))
    # Sans aucun tag : débit fixe sans en-tête de durée, débit variable, et basse qualité mono.
    ffmpeg(*son(3), *NET, *MP3, "-id3v2_version", "0", "-write_xing", "0", "nu.mp3")
    ffmpeg(*son(3), *NET, "-c:a", "libmp3lame", "-q:a", "8", "-id3v2_version", "0", "vbr.mp3")
    ffmpeg(*son(3, rate=22050, canaux=1), *NET, "-c:a", "libmp3lame", "-b:a", "16k", "-id3v2_version", "0", "-write_xing", "0", "mono.mp3")
    # FLAC complet et FLAC nu.
    ffmpeg(*son(), *image, "-c:a", "flac", *tags, "-metadata", "LYRICS=[00:00.50]Un\n[00:01.20]Deux",
           "-metadata", "REPLAYGAIN_TRACK_GAIN=-7.25 dB", "-metadata:s:v", "comment=Cover (front)", "complet.flac")
    ffmpeg(*son(), *NET, "-c:a", "flac", "nu.flac")

    nu = (ICI / "nu.mp3").read_bytes()
    png = (ICI / "pochette.png").read_bytes()

    # Ancien logiciel : accents en Windows-1252, artistes multiples, compilation,
    # paroles calées et simples, volume, identifiant MusicBrainz.
    paroles = b"\0fra\2\1\0" + b"".join(
        ligne.encode("cp1252") + b"\0" + struct.pack(">I", ms)
        for ligne, ms in [("Première ligne", 500), ("Deuxième ligne", 1500), ("Troisième ligne", 2500)]
    )
    (ICI / "ancien.mp3").write_bytes(id3([
        bloc("TIT2", latin("Été d’août")),
        bloc("TPE1", latin("Nora")),
        bloc("TALB", latin("Été 2019")),
        bloc("TCMP", latin("1")),
        bloc("TCON", latin("(17)")),
        bloc("TYER", latin("2019")),
        bloc("TRCK", latin("07")),
        bloc("USLT", b"\0fra\0" + "Texte simple".encode("cp1252")),
        bloc("SYLT", paroles),
        bloc("TXXX", b"\0replaygain_track_gain\0" + b"-3.40 dB"),
        bloc("UFID", b"http://musicbrainz.org\0" + b"8f3471b5-7e6a-48da-86a9-c1c07a0f47ae"),
        bloc("APIC", b"\0image/png\0\4dos\0" + png),
        bloc("APIC", b"\0image/png\0\3face\0" + png + b"\0"),
    ]) + nu)

    # ID3v2.4 aux tailles mal écrites (en binaire normal) et artistes multiples.
    gros = bloc("TIT2", b"\3" + "Un titre assez long pour dépasser cent vingt-sept octets, ".encode() * 3, 3)
    (ICI / "tailles.mp3").write_bytes(id3([
        gros,
        bloc("TPE1", b"\3" + "Nora\0Duo Zénith".encode(), 3),
    ], version=4) + nu)

    # Bloc désynchronisé : un zéro est glissé après chaque octet 0xFF.
    corps = bloc("TIT2", utf16("Désynchronisé ÿ")) + bloc("TPE1", utf16("Nora"))
    glisse = corps.replace(b"\xff", b"\xff\0")
    (ICI / "desync.mp3").write_bytes(b"ID3\3\0\x80" + taille(len(glisse)) + glisse + nu)

    # Tags APE en fin de fichier.
    champs = [("Title", "Depuis APE"), ("Artist", "Nora"), ("Album", "Fin de fichier"), ("Track", "4/10"), ("Year", "2011")]
    donnees = b"".join(
        struct.pack("<II", len(v.encode()), 0) + k.encode() + b"\0" + v.encode() for k, v in champs
    )
    pied = b"APETAGEX" + struct.pack("<IIII", 2000, len(donnees) + 32, len(champs), 0) + b"\0" * 8
    (ICI / "ape.mp3").write_bytes(nu + donnees + pied)

    # FLAC précédé d'un bloc ID3, et MP3 dont les tags sont coupés net.
    (ICI / "id3.flac").write_bytes(id3([bloc("TIT2", latin("Titre ID3"))]) + (ICI / "nu.flac").read_bytes())
    coupe = id3([bloc("TIT2", latin("Coupé")), bloc("TPE1", latin("Nora"))[:-2] + b"\xff\xfe\xfd"], bourrage=0)
    (ICI / "abime.mp3").write_bytes(coupe + nu)


if __name__ == "__main__":
    main()

# Music

*Quake*'s soundtrack was never in the game's data files. It played as audio tracks on the CD, and the game asked the
drive for a track number when a level began. SwiftQuake plays the same tracks from files instead, so you supply
them once and every level picks up its music.

## 1. Get the tracks

Use your own copy of the soundtrack:

* **From the original CD.** Insert it and import it with the Music app (or any ripper). Any format works; to keep
  CD quality, choose **Apple Lossless** or **WAV** in Music → Settings → Files → Import Settings.
* **From a digital edition.** Some editions of *Quake* ship the soundtrack as files in a `music` folder. Copy them
  as they are.

The mission packs had their own CDs: *Scourge of Armagon* (`hipnotic`) and *Dissolution of Eternity* (`rogue`).

## 2. Name them

Each file is named after its **CD track number**, two digits, starting at `track02`:

```text
track02.m4a  track03.m4a  …  track11.m4a
```

Track 1 of the CD was the game's data, not music, so the first song is `track02`. If your ripper numbered the songs
from 1, add one: its "01" is `track02`, its "02" is `track03`, and so on.

## 3. Put them in the game folder

Make a `music` folder inside the game's folder, beside its `pak0.pak`:

```text
Quake/
├── id1/
│   ├── pak0.pak
│   ├── pak1.pak
│   └── music/
│       ├── track02.m4a
│       └── …
├── hipnotic/
│   └── music/
└── rogue/
    └── music/
```

A mission pack or mod looks in its own `music` folder first, then in `id1`'s.

SwiftQuake copies your Quake folder into `~/Library/Application Support/SwiftQuake` and plays from the copy. Music
added to your folder later is copied the next time the launcher opens, so reopen SwiftQuake after adding tracks.
You can also put them straight into the copy, in `~/Library/Application Support/SwiftQuake/id1/music`. The next
level that starts, or `map e1m1` in the console, plays its track.

## Formats

Any audio file macOS can decode plays, so the tracks never need converting:

| Kind | Extensions |
| --- | --- |
| Uncompressed | `.wav`, `.aiff`, `.aif`, `.aifc`, `.caf`, `.w64`, `.au`, `.snd`, `.sd2` |
| Lossless | `.flac`, Apple Lossless in `.m4a` or `.caf` |
| Ogg | `.ogg`, `.oga` (Vorbis), `.opus` |
| MPEG | `.mp3`, `.mp2`, `.mp1`, `.mpa`, `.mpeg` |
| AAC | `.m4a`, `.m4b`, `.m4r`, `.mp4`, `.aac`, `.adts` |
| Other | `.mov`, `.3gp`, `.3g2`, `.ac3`, `.ec3`, `.amr`, `.loas` |

If a folder holds the same track in more than one format, `.wav` wins, then `.ogg`, then the others in the order
above. A file that will not decode is skipped for the next one.

## Volume

**Options → CD Music Volume** sets the level, or `bgmvolume` (0 to 1) in the console. At 0 the music pauses, as the
CD did. It is saved with the game's other settings.

## When there is no music

A missing track is silence and never stops the game. If a level is quiet:

* Check the name: `track02`, not `track2`, `Track 02` or `01 Quake`.
* Check the place: `id1/music/`, inside the folder you chose in the launcher, not beside it. Then reopen
  SwiftQuake so the launcher copies the new files, or look in `~/Library/Application Support/SwiftQuake/id1/music`.
* Check the file plays in QuickTime Player. Copy-protected purchases (`.m4p`) cannot be played.
* Check **CD Music Volume** is above 0.

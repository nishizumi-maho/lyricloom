# LyricLoom 2.3.0

This release ships **LyricLoom 2.3.0** and **Starry Karaoke 1.4.0**.

## New

- **Process your music on a rented GPU (Runpod).** No suitable graphics card? Build the new Runpod
  image from `packaging/runpod/`, start a GPU Pod from it, and run `scripts/runpod-sync.ps1`
  (Windows) or `scripts/runpod-sync.sh` (Linux/macOS) on a music folder. The script uploads the
  folder, runs LyricLoom on the Pod's NVIDIA GPU (vocal separation, Whisper and forced alignment) and
  puts the `.lrc` files next to your songs; a local `.lrc` that changes is kept as `.lrc.bak`. Models
  and the cache stay on the Pod's volume between sessions. Japanese and accented file names work.
  This uploads your audio to the machine you rent; the desktop app never does. Step by step:
  [docs/runpod.md](runpod.md).
- **Starry Karaoke: ordinary synced lyrics as a classic lyrics viewer.** Songs whose lyrics have a
  time per line (as LRCLIB and most players write them) were always shown with an estimated karaoke
  sweep. **Settings > Text > Line-synced lyrics: Whole line (classic viewer)** now lights the whole
  current line at its time instead, like a normal lyrics viewer. Word-timed lyrics still light word
  by word, and *Karaoke sweep (estimated)* stays the default. With **Open automatically: When it has
  any synced lyrics**, the window then works as a lyrics viewer for every song with synced lyrics.
- **Starry Karaoke: Prevent display sleep during karaoke playback** (issue #8). A new setting under
  *Party mode* keeps the monitors on while the karaoke window is visible and a song plays, so they
  do not turn off while you sing without touching the keyboard or mouse. Windows' normal power
  management returns as soon as playback pauses or stops, or the window is hidden or closed. It does
  not need party mode and does not affect MusicBee's own playback.

## Downloads

| Asset | What it is |
|---|---|
| `LyricLoom-Setup-2.3.0.exe` | Windows installer, per-user, no administrator rights |
| `LyricLoom-Setup.exe` | Stable copy of the latest installer, used by the in-app updater |
| `LyricLoom-2.3.0-win64.zip` | Portable Windows build; extract and run |
| `LyricLoom-2.3.0-linux-x86_64.tar.gz` | Linux bundle with a per-user `install.sh` |
| `StarryKaraoke-MusicBee-1.4.0.zip` | MusicBee plugin, recorder, romaji DLLs and dictionary |
| `SHA256SUMS` and per-file `*.sha256` | Checksums for every asset |

The Runpod image is not a download: build it from the source code of this release (see
[docs/runpod.md](runpod.md)). The sync scripts are in the source code's `scripts/` folder.

## Upgrade notes

- Settings, library choice, models, caches, GPU runtimes and kept vocal stems are kept. Both new
  Starry Karaoke settings are off by default, so the window looks and behaves as before.
- The engine version is unchanged, so no song is processed again because of this update.
- To update Starry Karaoke, install the new plugin ZIP (or let the Windows installer do it) while
  MusicBee is closed.
- The Runpod image was checked for its build recipe and the sync scripts were tested end to end
  against a simulated Pod; a run on a real Runpod GPU was not part of this release's testing.
- The installer is **not code-signed**, so Windows SmartScreen can warn. Verify the published
  SHA-256 before running it.

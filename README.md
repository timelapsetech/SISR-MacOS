![SISR App Icon](resources/icons/icon_128x128.png)

# SISR for macOS

**Simple Image Sequence Renderer** — a **new, native Mac app** for turning numbered photo sequences into MP4, MOV, GIF, or a new numbered stills sequence.

**Version:** 1.5.0

This repository is the SwiftUI / AVFoundation rewrite for macOS. It is not a wrapper around the older tool: open a folder of stills, preview on a filmstrip, crop and grade interactively, then encode with Core Image + AVFoundation (**no FFmpeg, no Python runtime**).

Looking for the original cross-platform **Python + FFmpeg** SISR? That project lives at [timelapsetech/sisr](https://github.com/timelapsetech/sisr).

## Requirements

- macOS 14 Sonoma or later
- Xcode 15+ to build from source (Xcode 16 recommended)

## Download

[![Download on the Mac App Store](docs/assets/download-on-the-mac-app-store.svg)](https://apps.apple.com/us/app/sisr/id6818915389?mt=12)

SISR is free on the [Mac App Store](https://apps.apple.com/us/app/sisr/id6818915389?mt=12). It requires macOS 14 Sonoma or later.

To build from source, see below. Notarized zips are also attached to [GitHub Releases](https://github.com/timelapsetech/SISR-MacOS/releases) (`SISR-native-*-macos-universal.zip`).

User docs: [docs/](docs/index.html) (feature tour, guide, crops, privacy, support).

## Open & run

```bash
make run
```

Or:

```bash
python3 scripts/generate_xcodeproj.py
open SISR.xcodeproj
```

In Xcode: select the **SISR** scheme → Run (⌘R).

### Package tests

```bash
make test
```

## Layout

| Path | Role |
|------|------|
| `SISR/` | SwiftUI app (three-panel UI, dark-mode theme) |
| `Packages/SISRKit/` | Sequence scanning, EXIF dates, crop/pipeline, AVFoundation/GIF render |
| `project.yml` | Optional XcodeGen spec |
| `scripts/generate_xcodeproj.py` | Checked-in generator for `SISR.xcodeproj` |
| `docs/` | Product site (GitHub Pages–ready) |
| `resources/` | Icon source and generated icon assets |

## Features

- Sequence / Shots / Timing / Overlay / Destination / Codec sidebar
- Center viewer + filmstrip timeline with in/out points, J/K/L, I/O
- Inspector: crop with aspect lock & resolution checks, transform, color, detail, deflicker (modes for sun/cloud, day-to-night, and locked exposure)
- Optional named **Shots** that save crop, grade, in/out, overlay, output size, frame rate, speed, and deflicker analysis for later recall
- Portable **`.sisrproj`** project files, plus automatic per-sequence autosave
- Shot names in rendered filenames, with an optional shot-name burn-in
- Codecs: H.264, HEVC, ProRes, ProRes HQ, GIF, Image Sequence (project-level). Video/GIF use bitrate & quality; Image Sequence writes JPEG, PNG, HEIC, or TIFF stills into a numbered folder
- Output speed (1×–10×) via frame sampling at the chosen fps; preview play matches
- Live render progress (sidebar card, toolbar, Dock badge, notification)
- Export a still of the playhead frame that matches the rendered video, with PNG, JPEG, HEIC, or TIFF and a quality slider for JPEG/HEIC
- Per-sequence state autosave; security-scoped bookmarks; Open Recent

## Related projects

| Project | What it is |
|---------|------------|
| **This repo** ([SISR-MacOS](https://github.com/timelapsetech/SISR-MacOS)) | Native macOS app (SwiftUI + AVFoundation) |
| [timelapsetech/sisr](https://github.com/timelapsetech/sisr) | Portable Python + FFmpeg SISR for other platforms / scripting |

## Release

See [scripts/release/README.md](scripts/release/README.md). Tag with `app-v*` (e.g. `app-v1.5.0`) to build, notarize, and attach a universal zip.

## License

MIT — see [LICENSE](LICENSE).

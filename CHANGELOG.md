# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.5.0] - 2026-12-26

### Added
- **Image Sequence output** — render a numbered stills folder instead of a movie or GIF. Choose Match source, JPEG, PNG, HEIC, or TIFF. Defaults copy matching source files byte-for-byte when nothing is cropped, graded, or overlaid, and otherwise keep the source color profile and 16-bit depth for PNG/TIFF. JPEG and HEIC default to 100% quality. Frames are numbered `0001`, `0002`, … by default, or you can keep the source frame numbers. The render writes a subfolder in the destination (for example `sunset_seq/`) so the stills stay together.

### Changed
- **Image Sequence sizing** — Native size keeps the exact source (or crop) pixel dimensions, including odd widths and heights, instead of rounding down to even video sizes.

## [1.4.0] - 2026-12-24

### Added
- **Shots** — save the current crop, grade, in/out, overlay, output size, frame rate, speed, playhead, and matching deflicker analysis under a name. Switch shots to restore those settings. Shots are optional: open a sequence, adjust, and render without saving anything.
- **Save as New Shot** — when a shot is modified, keep the original at its last saved state and store the live settings as a new shot.
- **Project files** — **File → Save Project** / **Save Project As…** writes a portable `.sisrproj`. Reopen from the menu, Finder, drag-and-drop, or the empty-state recent list. If the sequence folder moved, SISR asks you to locate it and rebases cached analyses.
- **Shot name in output** — an active shot name is inserted in rendered video and still filenames. **Overlay → Shot name** optionally burns the name into the frame without colliding with date or frame badges.

### Changed
- **Codec and bitrate stay project-wide** — switching shots restores frame rate and speed, and leaves codec and bitrate/quality unchanged. Timing stays in the sidebar; Codec sits below Destination.
- **Deflicker analysis cache** — a manual Analyze, or the automatic analysis before a render or still export, is kept for later renders of the same sequence and saved with shots and projects. Re-analysis runs when the crop, grade, output size, in/out, or source sequence changes. Strength, mode, and other deflicker controls reuse the measurements and only recompute corrections.

## [1.3.0] - 2026-12-23

### Added
- **Export frame** — save a still of the playhead with the same crop, grade, deflicker, overlay, and output size as the rendered video. The save panel offers PNG, JPEG, HEIC, or TIFF, with a quality slider for JPEG and HEIC. Use the camera button on the timeline, **Export Frame…** in the sidebar or toolbar, **Render → Export Frame…**, or ⇧⌘E.

## [1.2.0] - 2026-11-10

### Added
- **Output speed** (1×–10×) in Encode — keeps the chosen frame rate and shortens the movie by sampling source frames (e.g. 2× at 30 fps encodes every other frame). Timeline play / Play In→Out use the same stride so preview matches the render. Duration and render progress count output frames.

## [1.1.1] - 2026-11-10

### Changed
- **Frame overlay numbering** — default **Sequence** mode now uses the absolute frame count from the start of the loaded sequence (matching the timeline), instead of restarting at 1 at the in point. **Source numbers** (filename digits) is unchanged. Saved projects that used the old “from in point” setting migrate automatically.

### Fixed
- Frame burn-in in the viewer and encode no longer resets to the in point when marking a range.

## [1.1.0] - 2026-10-17

### Added
- **New deflicker engine** for time-lapse with changing light: measures brightness percentiles in linear light, smooths with outlier-resistant temporal filtering, and can also match contrast (tone curve), balance color, correct regions on a grid, and remove exposure-ramping steps from EXIF (Holy Grail).
- **Deflicker modes**: Standard, Sun & clouds, Day-to-night (Holy Grail), Locked look, and Gentle, plus Advanced controls for smoothing, metering, regional grid, and max correction.
- **Deflicker chart** in the inspector showing measured, target, and corrected brightness, with live per-frame preview in the viewer.
- **Feature tour** on the docs site, with close-ups of crop, transform, color, detail, overlay, and encode.

### Fixed
- **Deflicker strength** — corrections were computed on gamma-encoded values and applied in linear light, making them roughly 2.2× too weak. Analysis now also measures the cropped, graded output instead of the raw frame.

## [1.0.5] - 2026-10-10

### Fixed
- **App Sandbox entitlements** — removed unused `com.apple.security.network.client` set to `false` (App Store Guideline 2.4.5(i); unused sandbox entitlements must be omitted, not disabled).
- **Main window close** — single-window `Window` scene that quits when the last window closes, so closing the UI no longer leaves the app running with no way to reopen it (App Store Guideline 4).

### Added
- **Render test coverage** in SISRKit: FramePipeline pixel checks (crop, orientation, overlay opacity, grade, preview flags) plus tiny encode smokes for every codec, in/out + date overlay, and deflicker.

## [1.0.4] - 2026-10-04

### Fixed
- **Overlay background opacity** in encodes now matches the viewer burn-in preview. The plate is composited with Core Graphics (gamma-encoded source-over) instead of Core Image’s linear `composited(over:)`, which made the same alpha look washed out.
- **RenderController concurrency warnings** — notification auth uses async `UserNotifications` APIs on the main actor; render task capture list no longer mixes weak/strong `self`.

## [1.0.3] - 2026-10-04

### Added
- **Native size** and **Scale to fit** full-frame shortcuts: render at source pixels, or shrink the full frame to a max width/height with no cropping.
- **Transform 90° chips** (0° / 90° / 180° / 270°) plus free **Angle** entry for any degree of fine rotation.
- **Overlay burn-in preview** inside the crop on the viewer, plus a **Background** opacity control (default 50%) that matches the final encode.
- **Preview full** at the top of the inspector: aspect-fits the cropped output (with burn-in) as large as possible in the viewer so you can inspect what the encode will look like.
- **Timeline zoom** — fit-by-default filmstrip with pinch / − Fit + controls; zoomed-out views sample frames so thumbs stay readable; zoom in to scroll frame-by-frame.
- **Go to Start / In / Out / End** transport controls (Home, ⇧I, ⇧O, End).
- **Play In to Out** (⇧Space) to preview only the marked range.
- **J / K / L** shuttle reverse, stop, and shuttle forward (repeat J/L to speed up).

### Changed
- **Play** runs the full sequence from the current playhead and ignores In/Out; at the last frame it wraps to the start.
- **Output size** lives entirely in the right inspector (all presets); the left Format section was removed.
- **Render destination** no longer defaults to the image-sequence folder; if unset, Render prompts for an output folder first.
- **Scale to fit** never upscales — max width/height act as a ceiling only.
- **Viewer playback** uses cached downscaled frames while playing (with forward prefetch) and applies the full graded preview when paused; playhead autosave and filmstrip decode are skipped during play for smoother scrubbing.

### Fixed
- **90° / 270° preview stretch** — viewer and crop overlay now fit the oriented (swapped) frame instead of the original landscape size.
- **Overlay background opacity** in renders now matches the viewer preview (transparent plate was blending against an uncleared buffer and looking too light).
- **Crop-mode crash** when source size was invalid (NaN → Int) — geometry helpers now harden zero/invalid sizes.

## [1.0.2] - 2026-10-03

### Added
- **App Store promotional screenshots** in `docs/assets/appstore/promo/`: captioned 2880×1800 / 2560×1600 / 1440×900 canvases (hero, preview, grade, export, workflow) generated from live UI captures, plus `generate_promo.py` to regenerate.

## [1.0.1] - 2026-10-03

### Added
- **Docs site** with homepage screenshots, detailed user guide, App Store–oriented `privacy.html` / `support.html`, and marketing canvases under `docs/assets/appstore/`.
- **App Store compliance**: `ITSAppUsesNonExemptEncryption`, `PrivacyInfo.xcprivacy` (UserDefaults + file timestamps), Help menu and Settings links to guide / support / privacy.
- **Open / Close** in the sequence sidebar, plus clearer empty-state flow.
- **Numeric fields** alongside straighten and color sliders for precise values.
- **Bitrate & quality** progressive disclosure with auto Mbps targets for 1080p / 4K and manual overrides.
- **Settings toggle** for “Notify when render finishes” (permission requested at most once).

### Changed
- **Inspector progressive disclosure**: color adjustments grouped under one disclosure; align/zoom, resolution fitness, flips, and sharpen/noise/vignette stay collapsed until needed.
- **H.264 bitrate ladder** and encode path tuned for Instagram-friendly quality without excessive render memory use.
- **Deflicker analysis** reports per-frame progress instead of appearing stuck at 0%.

### Fixed
- **Straighten** preview vs render sign mismatch (Core Image rotation direction).
- **Sandbox overwrite / remove** failures when replacing an existing render (security-scoped bookmarks and unique sibling fallback).
- **FrameCache QoS** priority inversions that could stall preview decode under load.
- **Upscale / resolution fitness** warnings when output exceeds native crop coverage.
- **CLI `--open` / bare-path open** limited to Debug builds so Release/App Store sandboxed launches rely on Open panel / Finder.

## [1.0.0] - 2026-10-03

### Added
- **Native macOS app (SwiftUI)**: three-panel layout with scrubbable preview, timeline in/out points, interactive crop/transform/color, and Core Image + AVFoundation/GIF export (no FFmpeg). Dark-mode-first UI.
- **Release pipeline**: `.github/workflows/release-macos.yml` and `scripts/release/macos-swift-build-sign-notarize.sh` for `app-v*` tags.

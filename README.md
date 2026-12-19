# HDR Patcher

A static, browser-based BT.709 SDR to 10-bit HEVC Main 10 HDR10-compatible converter. Everything runs locally in the browser tab; video and output bytes are never sent to a server. The site has no analytics or tracking scripts.

## Features

- Drag-and-drop or file-picker input, local preview, metadata analysis and decoder checks.
- Warns about and blocks already-HDR input by default; the force-processing checkbox overrides color-metadata detection when the user knows the source is SDR. Untagged files are treated as BT.709 SDR with a notice instead of being refused.
- Adjustable 0–100 nominal HDR peak target, from 100 to 1000 nits. A setting of 0 still converts the pixels to BT.2020/PQ.
- All output is encoded with libx265 on the CPU (see below).
- Sources above 1920×1080 (or 1080×1920 portrait) are downscaled to fit, preserving aspect ratio, rotation and frame rate. Odd dimensions are cropped by one pixel for 4:2:0.
- Output verification checks HEVC Main 10, 10-bit 4:2:0, and BT.2020 / SMPTE ST 2084 / limited-range signaling before enabling download.
- Live progress, cancel at any time, before/after wipe comparison and local Blob download.

## Conversion engine

Every conversion uses FFmpeg.wasm and libx265 on the CPU. The earlier WebCodecs hardware HEVC engine was removed because its output caused problems when uploaded to TikTok. Mediabunny is still used to read video metadata.

- `@ffmpeg/ffmpeg` 0.12.15 (vendored) with the multithreaded `@ffmpeg/core-mt` 0.12.10, downloaded from jsDelivr with unpkg as a fallback.
- Color conversion uses a 65³ 3D LUT generated in JavaScript (`js/hdr-lut.js`) with the same math as the shader, applied with tetrahedral interpolation in 16-bit RGB. This is about 5× faster than a floating-point `zscale` chain and matches it within about one 10-bit code value.
- `libx265` (`ultrafast`, CRF 12, Main 10, `hdr10-opt`) with explicit, conservative thread counts. In FFmpeg.wasm this matches the quality of `medium` at CRF 18 in about 40% of the time, at a somewhat higher bitrate. FFmpeg.wasm's automatic thread selection can deadlock, so threads are capped deliberately.
- A watchdog reports a stalled encoder instead of hanging forever.

Typical speed: a 10-second 1080p30 clip converts in about 13 seconds on a modern desktop CPU.

The engine requires `SharedArrayBuffer` (cross-origin isolation). libx265 does not work reliably in the single-threaded FFmpeg.wasm core, so browsers that cannot provide cross-origin isolation (most in-app browsers such as Instagram, TikTok or KakaoTalk, and some private windows) cannot convert. The page explains this and suggests opening the site in Chrome, Edge or Safari.

## Technology

- HTML, CSS and native JavaScript modules; no frontend framework, build step or application server.
- WebAssembly, Web Workers and SharedArrayBuffer.
- A local service worker (`coi-serviceworker.js`) adds COOP/COEP headers to same-origin responses so the static site can be cross-origin isolated for the encoder. Without it, conversion is not possible.

## Run locally

Serve the project directory over HTTP; ES modules and service workers do not work from `file://`. For example:

```sh
python -m http.server 8000
```

Open `http://localhost:8000`. On the first visit the page may reload once to enable cross-origin isolation.

## GitHub Pages deployment

No build command or backend is required for the website. Push the project files with `index.html` at the repository root, then open **Settings → Pages** and choose **Deploy from a branch**, the `main` branch, and `/(root)`.

GitHub Pages cannot set COOP/COEP headers, so the service worker provides them. Keep relative asset paths so the worker scope also works under a repository subpath. After deploying, `crossOriginIsolated` should be `true` in the browser console after the first reload.

The navigation GitHub links point to https://github.com/spiritwtf/hdrmethod.

## HDR pipeline

By default, the app accepts BT.709 (or BT.601) SDR input. The force-processing checkbox bypasses color-metadata classification and interprets the source as BT.709 SDR; forcing actual HDR or other color formats produces incorrect color and brightness.

The 3D LUT applies this transform per pixel:

1. Decode limited-range YCbCr to R'G'B' using the source matrix (BT.709 or BT.601).
2. Linearize with the BT.1886 (gamma 2.4) EOTF, with SDR reference white at 100 nits.
3. Convert BT.709 primaries to BT.2020.
4. Scale so that SDR white maps to the selected peak (100 + 900 × intensity nits).
5. Encode with the SMPTE ST 2084 (PQ) inverse EOTF and convert to limited-range BT.2020 non-constant-luminance YCbCr, 10-bit 4:2:0.

This is a pixel conversion, not metadata-only tagging. It cannot restore detail absent from the source. Mastering-display and content-light metadata are not synthesized because they cannot be accurately inferred from an SDR file, so the output is described as HDR10-compatible.

## Formats and compatibility

The file picker highlights MP4, MKV, MOV and WEBM. Any container and codec that FFmpeg can demux and decode is converted. Browser preview support is separate from conversion support.

## Large videos, cancellation and memory

- Input files are limited to 1 GiB.
- The input is mounted with WorkerFS where possible. The 1 GiB WebAssembly memory still bounds long or high-bitrate clips.
- Cancel stops encoding immediately, terminates the FFmpeg worker and clears its in-memory filesystem.

## Privacy

Output is created as a local Blob and downloaded through a Blob URL. User video and output bytes are never uploaded. The FFmpeg core is downloaded from jsDelivr (or unpkg). No analytics, ad trackers or cloud encoding APIs are included.

## Scope and limitations

- One conversion mode: BT.709 SDR to BT.2020/PQ HDR.
- Only the first video stream is converted. All audio tracks are kept (copied or transcoded to AAC). Subtitles and auxiliary streams are not preserved.
- Conversion is lossy; bit-exact source preservation is not possible.
- In-app browsers without cross-origin isolation cannot convert; the page tells the user to open it in a full browser.

## Third-party code

See [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md) for every component, its license and how it is used. In short: Mediabunny (MPL-2.0) and ffmpeg.wasm (MIT) are redistributed unmodified in `js/vendor/`; the FFmpeg/x265 WebAssembly core (GPL-2.0-or-later) is loaded from a public CDN at runtime.

## iOS and Android apps

The same web app ships as native apps. Each shell serves the bundled files from inside the app with the cross-origin isolation headers the encoder needs, and bundles the FFmpeg cores so conversion works offline.

- `ios/` is a SwiftUI app with a `WKWebView` and a custom `app://` scheme handler. The app icon is an Icon Composer (`AppIcon.icon`) Liquid Glass icon. Saving opens the share sheet (Save Video, Files, other apps).
- `android/` is a Kotlin app with a `WebView` that serves the bundled files on `https://appassets.androidplatform.net`. It uses an adaptive icon with a themed (monochrome) layer. Saved videos go to `Movies/HDR Patcher`, and videos can be shared into the app from other apps.
- `scripts/sync-web.sh <dest>` copies the web app and the FFmpeg cores into a native project.

Every push to `main` runs `.github/workflows/build.yml`, which builds an unsigned IPA on `macos-26-intel` with the newest Xcode 26 installed and a release APK on Ubuntu, then publishes both to a new GitHub release.

The IPA is unsigned, so install it with AltStore, SideStore, Sideloadly or TrollStore. To sign the APK with your own key (needed for updates to install over older versions), add these repository secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Without them the APK is signed with a temporary debug key.

# ProPrompter — iPhone teleprompter + native pro video recorder

SwiftUI + AVFoundation, iOS 18+. No third-party dependencies.

## Features
**Recording:** 4K or 1080p at 24/25/30/60 fps · HEVC, H.264 or ProRes 422 HQ · SDR, HDR (Dolby Vision HLG) or Apple Log · stabilization from Standard up to Cinematic Extended / Action · front/back camera, ultra-wide/wide/telephoto lenses, pinch zoom · tap to focus/expose, long-press to lock AE/AF, exposure slider · torch · live audio meter, external USB-C/Bluetooth mics · optional exposure/white-balance lock while recording · saves to Photos and keeps a copy in Files (On My iPhone › ProPrompter › Recordings) · instant playback.

**Teleprompter:** sits right under the lens so your eyes stay on camera · smooth 120 Hz ProMotion scrolling · speed, font size, weight, line spacing, margins, alignment, text color, background opacity, height · reading-guide line · horizontal and vertical mirroring for beam-splitter rigs · countdown · auto-scrolls when recording starts · **voice-follow** (on-device speech recognition scrolls as you talk) · drag to scroll, double-tap to play/pause · Bluetooth remotes, page-turners and keyboards (Space, Return, arrow keys) · teleprompter-only mode for use with an external camera.

**Scripts:** library stored with SwiftData, search, word count and read time, import .txt/.rtf, share.

## Building it onto your iPhone (needs a Mac with Xcode 16 or later)
1. `brew install xcodegen`
2. `cd ProPrompter && xcodegen` → creates `ProPrompter.xcodeproj`
3. Open it, go to Signing & Capabilities, and pick your Team (a free Apple ID works)
4. Plug in your iPhone, turn on Developer Mode (Settings › Privacy & Security), choose it as the run destination, and press ⌘R

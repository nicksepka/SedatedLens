# SedatedLens 📷

A retro camera app for iPhone with an Apple Watch remote shutter companion.

Shoot through a shelf of virtual vintage cameras — dreamy 35mm film, a crunchy
0.3-megapixel Y2K digicam, instant prints, camcorder scanlines, moody
black & white — with a live filtered viewfinder, then finish photos in a full
editor with adjustments, film looks, brush retouching, cropping, date stamps
and frames. Every look is generated procedurally in Core Image; there are no
baked-in image assets.

## Features

**Camera**
- 12 original retro camera bodies, each a parametric Core Image pipeline:
  halation bloom, soft focus, grain, procedural light leaks, chromatic
  aberration, JPEG crunch, pixelation (true 0.3MP mode), scanlines, fades
- Live filtered viewfinder (what you see is what it shoots)
- Flash (off / on / auto), pinch zoom, tap to focus, rule-of-thirds grid,
  front/back flip
- Self-timer: 0 / 3 / 10 seconds with countdown overlay and haptics
- Amber retro date stamp, instant-print and film-rebate frames
- Works in the iOS Simulator too (procedural test scene stands in for the camera)

**Editor**
- Adjust: exposure, contrast, saturation, warmth, tint, highlights, shadows,
  sharpness, vignette, grain
- Looks: apply any camera body to any photo, with a strength slider
- Retouch: paint-on Smooth / Detail / Brighten brushes (masked Core Image
  effects with adjustable brush size and eraser)
- Crop / rotate / flip with aspect presets
- Date stamp + frame styles
- Undo/redo, press-and-hold before/after, full-resolution export

**Library**
- In-app gallery of everything you shoot or edit
- Import photos from your photo library straight into the editor
- Save to Photos, share sheet, delete

**Apple Watch companion**
- Live viewfinder thumbnail on your wrist
- Remote shutter with 0 / 3 / 10 second timer
- Capture confirmation with haptic + thumbnail

## Project layout

```
project.yml               XcodeGen manifest (project source of truth)
SedatedLens/              iOS app
  App/                    entry point, root view, shared contracts & design tokens
  Camera/                 AVFoundation capture + camera screen
  Filters/                FilterEngine (Core Image pipeline) + camera catalog
  Editor/                 full-screen photo editor
  Gallery/                photo store, gallery, detail viewer
  Connectivity/           WatchConnectivity (phone side)
SedatedLensWatch/         watchOS companion app
Shared/                   message vocabulary shared by both targets
Tests/SedatedLensTests/   unit tests (filter engine, photo store)
```

## Building

Requirements: Xcode 26+, iOS 17+ deployment target, watchOS 10+.

The `.xcodeproj` is committed, so you can just open it:

```sh
open SedatedLens.xcodeproj
```

If you change `project.yml`, regenerate with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
xcodegen generate
```

Run tests:

```sh
xcodebuild test -project SedatedLens.xcodeproj -scheme SedatedLens \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## Installing on your iPhone + Apple Watch

1. Open `SedatedLens.xcodeproj` in Xcode.
2. Select the **SedatedLens** project in the navigator → for each target
   (**SedatedLens**, **SedatedLensWatch**) open *Signing & Capabilities* and
   pick your **Team** (your personal Apple ID works — add it under
   Xcode → Settings → Accounts if it isn't there).
3. If the bundle identifier collides for you, change the prefix in
   `project.yml` (`com.nicholassepka`) and regenerate — the watch app's
   `WKCompanionAppBundleIdentifier` must stay `<iOS bundle id>` and the watch
   bundle id must stay `<iOS bundle id>.watchkitapp`.
4. Plug in (or WiFi-pair) your iPhone, select the **SedatedLens** scheme with
   your iPhone as destination, and press **Run**.
5. On the phone: Settings → General → VPN & Device Management → trust your
   developer certificate (first install only, free Apple ID signing).
6. The watch app installs automatically with the phone app (Watch app →
   General → App Install → Automatic), or install it from the Watch app's
   "Available Apps" list. You can also run the **SedatedLensWatch** scheme
   directly on a paired watch.

Note: with a free Apple ID, the app signature expires after 7 days — just
press Run again to reinstall.

**iCloud gotcha:** if this repo lives in an iCloud-synced folder (Desktop or
Documents with Desktop & Documents sync on), don't point DerivedData into the
repo — iCloud tags the build products with extended attributes and codesign
fails with "resource fork, Finder information, or similar detritus not
allowed". Xcode's default DerivedData location (`~/Library/Developer/...`)
is safe and is what Xcode uses out of the box.

## License

MIT — see [LICENSE](LICENSE).

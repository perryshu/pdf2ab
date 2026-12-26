# pdf2ab

converts pdfs to m4b files locally on macOS for whatever the latest version of macos was at this time

uses apple's vision framework to scan in files if it's a flat pdf (does not work the greatest with mid to low quality pdfs)

uses fluidaudio https://github.com/FluidInference/FluidAudio for TTS

else, includes basic spellcheck and per chapter export options and a quick airdrop to phone

caches exports in segments to allow for edits without having to re-export the full file using tts (does cause some increased file sizes)

## built with

- macOS 26.6.2, Xcode 26.0.1
- FluidAudio 0.18.8, pinned exactly (`Package.resolved` is committed)

## requirements

- macOS 26 or later
- apple silicon only (arm64)

## rebuilding

1. open `ReadingAudiobook.xcodeproj` in Xcode
2. build in release:
   ```
   xcodebuild -project ReadingAudiobook.xcodeproj -scheme ReadingAudiobook -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
   ```
3. package it as a dmg (drag to Applications):
   ```
   mkdir -p dmg && cp -R build/Build/Products/Release/ReadingAudiobook.app dmg/ && ln -s /Applications dmg/Applications
   hdiutil create -volname "Reading Audiobook" -srcfolder dmg -ov -format UDZO ReadingAudiobook.dmg
   ```

## running tests

```
xcodebuild -project ReadingAudiobook.xcodeproj -scheme ReadingAudiobook -destination 'platform=macOS,arch=arm64' test
```

## first launch

the app is signed locally (no developer account), so macOS blocks it the first time. open it once, then go to System Settings > Privacy & Security and click Open Anyway. after that it opens normally.

## voice files

about 810 MB, downloaded once on first launch into `~/Library/Application Support/ReadingAudiobook/Models/`. after that everything works offline. to skip the download on another mac, copy that folder over.

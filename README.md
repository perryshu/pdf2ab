# pdf2ab

converts pdfs to m4b files locally on macOS for whatever the latest version of macos was at this time

uses apple's vision framework to scan in files if it's a flat pdf (does not work the greatest with mid to low quality pdfs)

uses fluidaudio https://github.com/FluidInference/FluidAudio for TTS

else, includes basic spellcheck and per chapter export options and a quick airdrop to phone

caches exports in segments to allow for edits without having to re-export the full file using tts (does cause some increased file sizes)

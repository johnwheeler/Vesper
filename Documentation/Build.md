# Build and test on macOS

Open `Package.swift` in Xcode or run the commands below from the repository root. In the ZIP use the `Source` folder. A signing account, installed plug-ins, sound libraries and a network connection are optional for a local build with the existing resources.

## Tested toolchain

| Component | Version |
| --- | --- |
| Machine | Apple M2 Ultra, arm64, macOS 27.2.1 (26B131) |
| Xcode | 26.6 (17F113) |
| macOS SDK and deployment target | 26.5 and 26.0 |
| Swift | 6.3.3, manifest 6.2, Swift 6 language mode |
| C++ | Apple Clang 21.0.0, C++20, libc++ |
| MIDI check | Xcode `/usr/bin/python3` 3.9.6, standard library only |
| Optional PDF tools | `Scripts/print-requirements.txt` |

The executable links Apple frameworks. There are no SwiftPM registry or Git dependencies to resolve. The private C++ include path `Sources/StudioAudio/SDK` contains the required unmodified header subset of [Steinberg’s VST3 interfaces at revision 4f547e8](https://github.com/steinbergmedia/vst3_pluginterfaces/tree/4f547e8e102b47de4a8b8aaf343c73b700786372). `Resources/VST3-LICENSE.txt` is included in the source and app bundle. Vesper implements its own host. No plug-in binaries are redistributed.

## Reproduce the release

```sh
Scripts/test.sh --app
Scripts/build.sh release
open dist/0.3/Vesper.app
Scripts/package.sh dist/0.3/Vesper.app
(cd dist && shasum -a 256 -c Vesper-0.3-macOS-arm64.zip.sha256)
```

The release script strips debugging symbols from the bundled executable, keeps the compiler output intact and ad hoc signs the app. Use `VESPER_DIST=/path/to/another/folder` when testing a second build while a musician has the first one open. Set `VESPER_SCRATCH` to use a separate SwiftPM cache. The package includes the app, printed guide, technical notes, source, headers and tests. It validates the signature after extracting the ZIP and checks for stray media and projects.

`Scripts/test.sh` runs Swift Testing, then builds a temporary MIDI file, saves and reopens the project and imports the notes with MusicSequence and an independent Python parser. The AU tests need the macOS sampler and effects. The optional `--app` checks need a graphical login and working stereo output. They open a separate diagnostic build with its test output silenced. It exercises the window, keyboard, selection and document controllers, then opens a scratch project through Launch Services. It also checks a Trackspacer sidechain if that AU is installed.

## Optional plug-in checks

```sh
swift build -c release --product Lab
lab="$(swift build -c release --show-bin-path)/Lab"
"$lab" scan
"$lab" scan --effects --vst3
"$lab" unit "TAL U-No-LX" --live
"$lab" effects --third-party
"$lab" vst3 --live
"$lab" audition "Addictive Drums 2"
"$lab" audition "Addictive Drums 2" --vst3
"$lab" sidechain
"$lab" sidechain --vst3
"$lab" devices
"$lab" soak 61 "System output" 128
"$lab" soak 61 "System output" 256
```

The named checks require their corresponding installed plug-ins. The mixed-format checks use TAL U-No-LX-V2, TAL-Chorus-LX, ValhallaSupermassive and Apple Audio Units. The sidechain probes use Wavesfactory Trackspacer 2.5. The stress checks measure the post-master signal, then silence the test output before the device receives it. The final argument sets an internal render slice. It leaves the hardware buffer size unchanged.

## Guide, icon and screenshots

```sh
Scripts/icon.sh
python3 -m venv .build/printenv
.build/printenv/bin/python3 -m pip install -r Scripts/print-requirements.txt
.build/printenv/bin/python3 Scripts/quick-start.py
VESPER_DIST="$PWD/.build/gui" Scripts/build.sh debug
open -n -g -W --env "VESPER_DIAGNOSTIC_ROOT=$PWD" "$PWD/.build/gui/Vesper.app" --args --gallery
```

The one-page guide uses macOS Avenir Next and Menlo. The debug gallery captures its own window with ScreenCaptureKit and writes to `.build/gallery`. It uses installed AUs for the kit and sidechain illustrations when available. The release app excludes diagnostic entry points.

To format the host, run `xcrun swift-format format -i -r Sources Tests` and `xcrun clang-format -i Sources/StudioAudio/{Channel.hpp,Render.cpp,VSTBridge.cpp,VSTBridge.hpp,include/StudioAudio.h}`. Leave the vendored SDK headers untouched.

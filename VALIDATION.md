# Validation record

## Environment and builds

- Apple Silicon arm64 Mac; macOS 27.0.1 (26A434), Xcode 27.1 (27A9275), Swift 6.4, installed macOS 27 SDK.
- Native Xcode Debug build passed after the frame-interval crash fix. Final Release arm64 build passed. Deployment target is macOS 14; older macOS versions have not been run-tested.
- Release app was ad-hoc signed and passed `codesign --verify --deep --strict` immediately after packaging. The synced Documents location can reattach Finder metadata, so a ZIP copy is also provided.
- Project/plist validation and shell script syntax checks passed.

## Regression tests

`test.sh` passed outside the restricted sandbox:

- Neo's exact nominal-60-Hz interval differs from a rounded 1/60 interval, reproducing the original configuration mistake.
- The single-frame mailbox returns the latest frame and counts replaced frames.
- Taking a frame consumes it; clearing removes retained video.
- Concurrent access leaves a bounded, usable mailbox.
- The production Metal shaders compiled and a render pipeline was created on the Mac GPU.

The sandbox initially hid real devices and blocked IOSurface allocation. Those results were not evidence of disconnected hardware. An unrestricted read-only AVFoundation probe found the Elgato Game Capture Neo video/audio devices and their supported formats.

## Interactive hardware checks

- The Neo's 1920×1080 video was visibly rendered through the Metal pipeline.
- The observed source image was the card's own “NO SIGNAL” screen. PS5 gameplay, image quality during motion, and audible source audio were not independently verified.
- Explicit Neo audio selection produced a nonzero software playback queue (observed 3 packets / 1536 frames), demonstrating PCM scheduling. This does not establish audible playback or measured audio latency.
- Settings, device selection, reconnect, diagnostics, native fullscreen and Escape were exercised in the development build.
- The original crash was traced to AVFoundation rejecting a rounded frame duration. Exact driver intervals plus an Objective-C exception boundary replaced that configuration path.
- A subsequent 25-FPS result exposed macOS graph negotiation resetting the requested frame interval. The Neo reset its interval again when streaming started. The final release applies the exact format/rate after graph commit and reapplies it after startRunning. The running release was then observed at requested/device 60.000 fps, incoming 60 fps and rendered 60 fps at 1920×1080, with 48 kHz / 512-frame audio packets. This verifies the delivered capture/render rate; it does not establish unique gameplay frame rate or external latency.

## Resource snapshot and limits

A brief three-sample snapshot of the running **Debug** build showed 25.8–28.3% process CPU in `ps` and approximately 226 MiB resident memory. These are development-build observations over a few seconds, with diagnostics enabled, not a Release performance benchmark or guarantee. No GPU utilization, energy, thermal, long-run stability or OBS comparison result is claimed.

Hot-unplug/replug, sleep/wake, permission denial on a fresh account, alternate capture devices, Bluetooth output, borderless fullscreen across displays, and calibrated audio/video synchronization still require dedicated hardware testing. The app includes these paths, but they have not all been exercised. No absolute HDMI-to-screen latency measurement has been made. Use `BENCHMARK.md` for repeatable external testing.

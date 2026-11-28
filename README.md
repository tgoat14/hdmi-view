# HDMI View

A small native macOS utility for playing a USB HDMI capture input in a Metal-backed window. Apple Silicon, macOS 14 or newer. No third-party dependencies, recording, encoding, or streaming services.

## Download

Download **HDMI View.zip** from the [latest release](https://github.com/tgoat14/hdmi-view/releases/latest), unzip it, and move HDMI View.app to Applications.

The prebuilt app is for **Apple Silicon Macs**. It is ad-hoc signed, not Developer ID signed or notarized. macOS may block a downloaded copy; inspect the source and build it locally if you prefer. Only approve an app you trust through macOS's normal Privacy & Security flow. No Xcode or OBS is required to run the prebuilt app.

## Open the app

Open **HDMI View.app** in Finder. Quit another capture application first so it does not compete for the capture card.

Connect PS5 HDMI OUT → Neo HDMI IN, then Neo USB → Mac. Use a USB port/cable with the bandwidth required by the capture card. Allow camera access for capture video and microphone access for the card's audio. Automatic input selection prefers the Neo; explicit choices are remembered. Choose the Elgato audio input in Settings if automatic association is unavailable. Built-in and iPhone microphones are never automatically selected. System default output follows macOS routing; explicit output selection is also available.

The capture card's own “NO SIGNAL” image is valid captured video. HDMI View does not infer source connectivity from the contents of frames. Check PS5 power, cabling and HDMI input if you see that screen. Protected HDMI content cannot be captured. For PS5 gameplay, disable HDCP in the console's HDMI settings; protected video apps still require HDCP. There is no HDCP bypass in this app.

Move the pointer to show controls; they disappear after two seconds. Fit preserves the aspect ratio with black bars. Fill crops, and Stretch changes proportions. Native fullscreen is the default; optional borderless fullscreen is in the Playback menu. Escape restores the window.

| Shortcut | Action |
| --- | --- |
| ⌘F | Native fullscreen |
| Escape | Exit fullscreen / borderless mode |
| M | Mute |
| Up / Down | Volume |
| ⌘, | Settings |
| ⌘D | Diagnostics |
| ⌘R | Reconnect |

## Build and tests

Open `HDMIView.xcodeproj`, select **HDMI View → My Mac**, and run. No developer team is required for local ad-hoc signing. If a Finder metadata signing error appears, clean the generated app's extended attributes or use the build script.

```sh
zsh build.sh
zsh test.sh
```

`build.sh` creates a Release arm64 app beside the project directory, using a temporary DerivedData directory. Pass a destination app path as its first argument; `HDMI_BUILD_DIR` can select a persistent DerivedData directory. Quit a running copy before replacing it. Tests use temporary build files and validate the exact Neo frame-interval regression, newest-frame replacement, clearing, concurrent mailbox access, and production Metal shader compilation. Tests require local CoreVideo/Metal access; a restricted agent sandbox may block IOSurfaces or GPU discovery. Tests do not exercise HDMI audio or simulate gameplay.

## Pipeline and code

- `Capture.swift`: AVFoundation discovery, permissions, exact native format selection, hotplug, wake reconnection, persistence, display-sleep assertion and measured diagnostics. Capture configuration is serialized; video and audio callbacks use separate high-priority queues.
- `DeviceConfiguration.m/.h`: a small Objective-C boundary catches driver configuration exceptions. The Neo advertises nominal 60 Hz using an exact `1000000/60000240` interval. Reconstructing that as a rounded 1/60 interval can terminate the app; the driver-reported rational interval is preserved and reapplied after streaming starts because the Neo can renegotiate to 25 fps during startup.
- `Renderer.swift`: one retained latest pixel buffer, NV12 planes mapped with CVMetalTextureCache, Metal shader color conversion using video/full-range and 601/709 metadata, one GPU submission in flight and two drawables. No NSImage conversion or CPU video copies. The capture slot replaces stale frames rather than building a queue. Rendering pauses without active video.
- `Audio.swift`: PCM capture → bounded AVAudioPlayerNode scheduling → selected CoreAudio output. Audio is copied once into buffers owned by playback. Queue limits prevent unlimited drift; stale packets are dropped at the queue limit. Output hardware and Bluetooth can add substantial delay. Audio and video run at their native clocks without deliberate video buffering; there is no calibrated lip-sync correction.
- `App.swift`: minimal SwiftUI player, native settings, translucent controls, shortcuts and fullscreen.

Automatic rendering uses display synchronization. Lowest Latency disables CAMetalLayer display synchronization while retaining display-paced drawing and a single in-flight command. It may tear, and it is not assumed faster. Neither mode guarantees bypassing the window compositor. The current renderer accepts 8-bit NV12 capture output; unsupported output formats report an error rather than attempting expensive CPU conversion. HDR rendering is not implemented.

## Diagnostics and validation

Incoming/rendered FPS are counted over the actual elapsed sampling interval, rather than assuming a one-second timer always fires on time. “Dropped / replaced” includes AVFoundation drops and mailbox replacements/render failures. Draw-submit-to-GPU-completion measures internal rendering work. Callback-to-GPU-completion age includes the mailbox wait, but excludes capture-card buffering and time before the callback. GPU completion is not proof a pixel has appeared on screen. These are **not end-to-end HDMI latency measurements**. The overlay also reports real audio packet counts, queue depth and format when packets arrive.

MIT licensed. Elgato and PlayStation are trademarks of their respective owners; this project is independent and unaffiliated.

See `BENCHMARK.md` for an OBS comparison and measurement procedure. See `VALIDATION.md` for the checks actually performed and remaining hardware checks.

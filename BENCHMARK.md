# Comparing HDMI View with OBS

## Controlled setup

Use the same Mac, Neo, USB port/cable, HDMI source, display, display refresh rate, audio output, power mode, resolution and frame rate in every run. Set 1920×1080 at nominal 60 fps in both apps. The Neo's passthrough refresh rate is not its capture rate. Close one capture app before opening the other so neither competes for the device. Keep OBS recording and streaming off. Use its fullscreen source/projector view and record its source buffering setting. Also test OBS's lowest available buffering setting as a separate condition.

Run each condition for 60 seconds after 15 seconds of warmup, and repeat three times in alternating order. Test HDMI View's Automatic and Lowest Latency modes separately. Do not declare one mode better from a single instantaneous overlay value.

## Actual screen latency

Display a rapidly changing frame counter or flashing test pattern over HDMI. Film the reference screen connected to the Neo's HDMI passthrough and the Mac screen together with a high-speed camera, ideally 240 fps or higher. Match the same transition on both screens. Count camera frames between the reference and Mac transitions; multiply by 1000/camera-fps to obtain milliseconds. Collect at least 30 transitions and report median and 95th percentile.

This measures the Mac capture path relative to the reference screen, including the reference screen's own response. It is not an absolute source-to-photon measurement. At 240 fps, one camera frame is about 4.17 ms, so report uncertainty and avoid sub-millisecond conclusions. A calibrated source-trigger/photodiode setup is needed for absolute HDMI-to-screen latency. A controller-button test also includes controller and game latency and must be labeled accordingly.

## Internal performance

Enable ⌘D in HDMI View and record incoming/rendered FPS, cumulative drops at the start/end, internal processing time, callback frame age and audio queue statistics. Sample repeatedly; one screenshot does not establish an average or tail latency. Keep diagnostics enabled consistently across comparisons or account for their overhead. Use Activity Monitor or Instruments Time Profiler and Metal System Trace to compare CPU, resident memory, GPU work and presentation behavior. Record the profiler and sampling settings; do not compare app-specific CPU percentage conventions directly.

For audio, use the same output and a repeated flash/click source. Record the screen and speakers together, or use a calibrated loopback rig, to quantify audio/video offset and stability. Try the 2-, 4- and 8-packet preferences, retaining the smallest setting without audible glitches. Bluetooth output latency is outside the app's software queue and can dominate it.

| Run | App / rendering mode | Source and output Hz | Resolution / capture fps | OBS buffering | CPU / memory | Input / render fps | Drop delta | Internal time | Relative screen latency median / p95 | Audio offset / glitches |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | | | | | | | | | | |
| 2 | | | | | | | | | | |
| 3 | | | | | | | | | | |

No OBS comparison or absolute end-to-end latency result is supplied with this build. Internal overlay timings cannot substitute for the external measurement.

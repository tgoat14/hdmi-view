import SwiftUI
import AppKit

@main struct HDMIViewApp: App {
    @StateObject private var model = CaptureModel()
    var body: some Scene {
        Window("HDMI View", id: "player") {
            PlayerView(model: model).frame(minWidth: 640, minHeight: 360)
                .onAppear { model.start() }
        }.windowStyle(.hiddenTitleBar).defaultSize(width: 1120, height: 630)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Playback") {
                Button("Toggle Fullscreen") { NSApp.keyWindow?.toggleFullScreen(nil) }.keyboardShortcut("f")
                Button("Mute") { model.muted.toggle() }.keyboardShortcut("m", modifiers: [])
                Button("Volume Up") { model.volume = min(1, model.volume + 0.05) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("Volume Down") { model.volume = max(0, model.volume - 0.05) }.keyboardShortcut(.downArrow, modifiers: [])
                Button("Diagnostics") { model.diagnostics.toggle() }.keyboardShortcut("d")
                Button("Reconnect") { model.reconnect() }.keyboardShortcut("r")
                Button("Borderless Fullscreen") { model.toggleBorderless() }
            }
        }
        Settings { PreferencesView(model: model) }
    }
}

final class ControlVisibility: ObservableObject {
    @Published var visible = true
    var hideTask: Task<Void, Never>?
}

struct PlayerView: View {
    @ObservedObject var model: CaptureModel
    @StateObject private var visibility = ControlVisibility()
    var body: some View {
        ZStack {
            Color.black
            MetalSurface(mailbox: model.mailbox, aspect: model.aspect, mode: model.renderMode, active: model.hasFrames)
            if !model.hasFrames {
                Color.black
                VStack(spacing: 12) {
                    Image(systemName: "display").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(.secondary)
                    Text(model.status).font(.title2)
                    Text(model.detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if !model.devices.isEmpty { devicePicker.frame(width: 260) }
                    if model.permissionDenied { Button("Open Privacy Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) } }
                }.padding(40)
            }
            if model.diagnostics {
                VStack { HStack { Text(model.stats).font(.system(.caption, design: .monospaced)).padding(12).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)); Spacer() }; Spacer() }.padding()
            }
            VStack { Spacer(); if visibility.visible {
                HStack(spacing: 16) {
                    devicePicker.frame(maxWidth: 220)
                    Button { model.muted.toggle() } label: { Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }.help("Mute (M)")
                    Slider(value: $model.volume, in: 0...1).frame(width: 100).accessibilityLabel("Volume")
                    Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("Fullscreen (⌘F)")
                    SettingsLink { Image(systemName: "gearshape") }.help("Settings (⌘,)")
                }.buttonStyle(.plain).padding(14).background(.regularMaterial, in: Capsule()).padding(.bottom, 20).transition(.opacity)
            }}
        }.foregroundStyle(.white).onContinuousHover { phase in if case .active = phase { reveal() } }
        .onExitCommand { model.exitFullscreen() }
        .onChange(of: model.hasFrames) { _, active in if active { reveal() } }
    }
    var devicePicker: some View { Picker("Input", selection: $model.selectedDevice) { Text("Automatic").tag(""); ForEach(model.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }.labelsHidden() }
    func reveal() {
        visibility.visible = true; visibility.hideTask?.cancel()
        visibility.hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2)); guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { visibility.visible = false }
            if model.hideCursor && model.hasFrames { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }
}

struct PreferencesView: View {
    @ObservedObject var model: CaptureModel
    var body: some View {
        TabView {
            Form {
                Picker("Capture device", selection: $model.selectedDevice) { Text("Automatic").tag(""); ForEach(model.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }
                Picker("Resolution / frame rate", selection: $model.selectedFormat) { Text("Automatic · prefer 1080p60").tag(""); ForEach(model.formats) { Text($0.label).tag($0.id) } }
                Picker("Aspect ratio", selection: $model.aspect) { Text("Fit").tag("Fit"); Text("Fill").tag("Fill"); Text("Stretch").tag("Stretch") }
                Picker("Rendering mode", selection: $model.renderMode) { Text("Automatic · display synchronized").tag("Automatic"); Text("Lowest Latency · immediate presentation").tag("Lowest Latency") }
                Text("Compare both modes on your display. Immediate presentation may tear; it is not guaranteed to be faster.").font(.caption).foregroundStyle(.secondary)
            }.tabItem { Label("Video", systemImage: "display") }
            Form {
                Toggle("Enable HDMI audio", isOn: $model.audioEnabled)
                Text(model.audioStatus).font(.caption).foregroundStyle(.secondary)
                Picker("Input device", selection: $model.audioInput) { Text("Match capture device").tag(""); Text("Disabled").tag("disabled"); ForEach(model.audioDevices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }
                Picker("Output device", selection: $model.audioOutput) { Text("System default").tag(UInt32(0)); ForEach(model.outputs) { Text($0.name).tag($0.id) } }
                Slider(value: $model.volume, in: 0...1) { Text("Volume") }
                Toggle("Mute", isOn: $model.muted)
                Picker("Audio queue limit", selection: $model.audioLimit) { Text("2 capture packets").tag(2); Text("4 capture packets").tag(4); Text("8 capture packets").tag(8) }
                Text("Queue preference bounds software buffering; hardware buffers are controlled by the output device. Wired headphones or built-in speakers give lower latency than Bluetooth. Built-in microphones are never selected automatically.").font(.caption).foregroundStyle(.secondary)
            }.tabItem { Label("Audio", systemImage: "speaker.wave.2") }
            Form {
                Toggle("Automatically connect to last input", isOn: $model.autoConnect)
                Toggle("Launch in fullscreen", isOn: $model.launchFullscreen)
                Toggle("Hide cursor during gameplay", isOn: $model.hideCursor)
                Toggle("Prevent display sleep", isOn: $model.preventSleep)
                Toggle("Show performance statistics", isOn: $model.diagnostics)
                Text("If your capture device displays a protected-content warning, disable HDCP on the PS5 for gameplay. Protected media apps cannot be captured. HDMI View cannot reliably distinguish a device-generated no-signal frame from normal video.").font(.caption).foregroundStyle(.secondary)
            }.tabItem { Label("General", systemImage: "gearshape") }
        }.padding(20).frame(width: 540, height: 360)
    }
}

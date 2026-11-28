import AVFoundation
import SwiftUI
import IOKit.pwr_mgt
import AppKit
import CoreAudio

struct CaptureFormat: Identifiable { let id: String; let label: String; let format: AVCaptureDevice.Format; let fps: Double; let duration: CMTime }

final class CaptureDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let mailbox: FrameMailbox
    let audio: AudioPlayback
    private let onVideoStarted: () -> Void
    private var announced=false
    init(mailbox: FrameMailbox, audio: AudioPlayback, onVideoStarted: @escaping () -> Void) { self.mailbox=mailbox; self.audio=audio; self.onVideoStarted=onVideoStarted }
    func reset() { announced=false }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureVideoDataOutput, let image=CMSampleBufferGetImageBuffer(sampleBuffer) { mailbox.put(image); if !announced { announced=true; onVideoStarted() } }
        else if output is AVCaptureAudioDataOutput { audio.consume(sampleBuffer) }
    }
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) { mailbox.drop() }
}

// Observable UI state stays on the main thread; session mutations stay on sessionQueue.
final class CaptureModel: ObservableObject, @unchecked Sendable {
    @Published var devices: [AVCaptureDevice]=[]
    @Published var audioDevices: [AVCaptureDevice]=[]
    @Published var outputs: [AudioOutput]=[]
    @Published var formats: [CaptureFormat]=[]
    @Published var status="No Input Detected"
    @Published var detail="Connect your capture device to get started."
    @Published var hasFrames=false
    @Published var permissionDenied=false
    @Published var stats="Waiting for input"
    @Published var audioStatus="Audio will connect with the video input."
    @Published var captureRateStatus=""
    @Published var selectedDevice=UserDefaults.standard.string(forKey:"device") ?? "" { didSet { userSelectedDevice=true; save("device",selectedDevice); selectedFormat=""; refreshFormats(); reconnect() } }
    @Published var selectedFormat=UserDefaults.standard.string(forKey:"format") ?? "" { didSet { save("format",selectedFormat); reconnect() } }
    @Published var aspect=UserDefaults.standard.string(forKey:"aspect") ?? "Fit" { didSet { save("aspect",aspect) } }
    @Published var renderMode=UserDefaults.standard.string(forKey:"render") ?? "Automatic" { didSet { save("render",renderMode) } }
    @Published var audioEnabled=UserDefaults.standard.object(forKey:"audioEnabled") as? Bool ?? true { didSet { save("audioEnabled",audioEnabled); reconnect() } }
    @Published var audioInput=UserDefaults.standard.string(forKey:"audioInput") ?? "" { didSet { save("audioInput",audioInput); reconnect() } }
    @Published var audioOutput=UInt32(UserDefaults.standard.integer(forKey:"audioOutput")) { didSet { save("audioOutput",audioOutput); reconnect() } }
    @Published var volume=UserDefaults.standard.object(forKey:"volume") as? Double ?? 0.8 { didSet { save("volume",volume); updateVolume() } }
    @Published var muted=false { didSet { updateVolume() } }
    @Published var audioLimit=UserDefaults.standard.object(forKey:"audioLimit") as? Int ?? 4 { didSet { save("audioLimit",audioLimit); reconnect() } }
    @Published var autoConnect=UserDefaults.standard.object(forKey:"autoConnect") as? Bool ?? true { didSet { save("autoConnect",autoConnect) } }
    @Published var launchFullscreen=UserDefaults.standard.bool(forKey:"launchFullscreen") { didSet { save("launchFullscreen",launchFullscreen) } }
    @Published var hideCursor=UserDefaults.standard.object(forKey:"hideCursor") as? Bool ?? true { didSet { save("hideCursor",hideCursor) } }
    @Published var preventSleep=UserDefaults.standard.object(forKey:"preventSleep") as? Bool ?? true { didSet { save("preventSleep",preventSleep); updateSleep() } }
    @Published var diagnostics=UserDefaults.standard.bool(forKey:"diagnostics") { didSet { save("diagnostics",diagnostics) } }
    let mailbox=FrameMailbox()
    private let audio=AudioPlayback()
    private let session=AVCaptureSession()
    private let sessionQueue=DispatchQueue(label:"HDMIView.session",qos:.userInitiated)
    private let videoQueue=DispatchQueue(label:"HDMIView.video",qos:.userInteractive)
    private let audioQueue=DispatchQueue(label:"HDMIView.audio",qos:.userInteractive)
    private lazy var delegate=CaptureDelegate(mailbox:mailbox,audio:audio) { [weak self] in
        DispatchQueue.main.async { self?.hasFrames=true; self?.updateSleep() }
    }
    private var observers: [NSObjectProtocol]=[]
    private var timer: Timer?
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var started=false
    private var userSelectedDevice=false
    private var assertion: IOPMAssertionID=0
    private var lastSnapshot=(0,0)
    private var lastTickTime=CACurrentMediaTime()
    private var lastFrameTime=Date.distantPast
    private var priorStyle: NSWindow.StyleMask?
    private var priorFrame: NSRect?
    private weak var borderlessWindow: NSWindow?
    private func save(_ key:String,_ value:Any) { UserDefaults.standard.set(value,forKey:key) }
    func start() {
        guard !started else { return }; started=true
        for name in [AVCaptureDevice.wasConnectedNotification,AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in self?.discover(); self?.reconnect() })
        }
        observers.append(NotificationCenter.default.addObserver(forName:AVCaptureSession.runtimeErrorNotification,object:session,queue:.main) { [weak self] note in
            self?.status="Capture interrupted"; self?.detail=(note.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "Reconnect the capture device."
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in self?.stop() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in self?.discover(); self?.reconnect() })
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main) { [weak self] _ in self?.releaseSleep() })
        timer=Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode:.common)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.outputs=AudioPlayback.outputs() }
        outputListener=listener
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        discover(); requestCamera()
        if launchFullscreen { DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { NSApp.keyWindow?.toggleFullScreen(nil) } }
    }
    func discover() {
        devices=AVCaptureDevice.DiscoverySession(deviceTypes:[.external],mediaType:.video,position:.unspecified).devices
        audioDevices=AVCaptureDevice.DiscoverySession(deviceTypes:[.external,.microphone],mediaType:.audio,position:.unspecified).devices
        outputs=AudioPlayback.outputs(); refreshFormats()
    }
    private func chosenDevice() -> AVCaptureDevice? {
        if (autoConnect || userSelectedDevice), let device=devices.first(where:{$0.uniqueID == selectedDevice}) { return device }
        return devices.first(where:{$0.localizedName.localizedCaseInsensitiveContains("neo")}) ?? devices.first
    }
    func refreshFormats() {
        guard let device=chosenDevice() else { formats=[]; return }
        formats=device.formats.enumerated().flatMap { index, format -> [CaptureFormat] in
            let size=CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return format.videoSupportedFrameRateRanges.enumerated().map { rangeIndex, range in
                CaptureFormat(id:"\(index)-\(rangeIndex)",label:String(format:"%d × %d · %.2f fps",size.width,size.height,range.maxFrameRate),format:format,fps:range.maxFrameRate,duration:range.minFrameDuration)
            }
        }
    }
    private func requestCamera() {
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized: reconnect()
        case .notDetermined: AVCaptureDevice.requestAccess(for:.video) { [weak self] _ in DispatchQueue.main.async { self?.requestCamera() } }
        default: permissionDenied=true; status="Camera Access Required"; detail="Allow camera access in System Settings to display your capture card."
        }
    }
    func reconnect() {
        guard started, AVCaptureDevice.authorizationStatus(for:.video) == .authorized else { return }
        guard let device=chosenDevice() else { stop(); status="No Input Detected"; detail="Connect your capture device to get started."; return }
        let chosen=formats.first(where:{$0.id == selectedFormat}) ?? formats.min { score($0) < score($1) }
        let enabled=audioEnabled && audioInput != "disabled"
        let audioDevice: AVCaptureDevice?
        if !audioInput.isEmpty { audioDevice=audioDevices.first(where:{$0.uniqueID == audioInput}) }
        else {
            audioDevice=audioDevices.first(where: { $0.uniqueID == device.uniqueID || $0.localizedName == device.localizedName }) ?? audioDevices.first(where: { !$0.manufacturer.isEmpty && $0.manufacturer == device.manufacturer && ($0.localizedName.localizedCaseInsensitiveContains("elgato") || $0.localizedName.localizedCaseInsensitiveContains("capture") || $0.localizedName.localizedCaseInsensitiveContains("neo")) })
        }
        if enabled, audioDevice != nil, AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for:.audio) { [weak self] _ in DispatchQueue.main.async { self?.reconnect() } }; return
        }
        let permitted=AVCaptureDevice.authorizationStatus(for:.audio) == .authorized
        let outputID=audioOutput, queueLimit=audioLimit
        status="Connecting…"; detail=device.localizedName; hasFrames=false; updateSleep()
        sessionQueue.async { [self] in
            session.stopRunning(); videoQueue.sync { delegate.reset(); mailbox.clear() }
            audioQueue.sync { audio.stop(); audio.output=outputID; audio.limit=queueLimit }
            session.beginConfiguration()
            var configuring=true
            session.inputs.forEach { session.removeInput($0) }; session.outputs.forEach { session.removeOutput($0) }
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            do {
                let input=try AVCaptureDeviceInput(device:device)
                guard session.canAddInput(input) else { throw CaptureError.message("This video device is unavailable.") }; session.addInput(input)
                let video=AVCaptureVideoDataOutput()
                let supported=video.availableVideoPixelFormatTypes
                let pixel: OSType = supported.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                guard supported.contains(pixel) else { throw CaptureError.message("This device does not offer the supported NV12 video output.") }
                video.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:pixel,kCVPixelBufferMetalCompatibilityKey as String:true]
                video.alwaysDiscardsLateVideoFrames=true; video.setSampleBufferDelegate(delegate,queue:videoQueue)
                guard session.canAddOutput(video) else { throw CaptureError.message("Unable to create video output.") }; session.addOutput(video)
                var audioStatus=""
                if enabled, let audioDevice, permitted {
                    do {
                        let ai=try AVCaptureDeviceInput(device:audioDevice)
                        if session.canAddInput(ai) { session.addInput(ai); let ao=AVCaptureAudioDataOutput(); ao.setSampleBufferDelegate(delegate,queue:audioQueue); if session.canAddOutput(ao) { session.addOutput(ao) } }
                    } catch { audioStatus="Audio unavailable: \(error.localizedDescription)" }
                } else if enabled { audioStatus=audioDevice == nil ? "Choose an audio input in Settings if the card audio was not matched." : "Allow microphone access in System Settings for HDMI audio." }
                session.commitConfiguration(); configuring=false
                // macOS graph negotiation (especially an added audio input) can reset
                // the video interval. Apply the exact driver value AFTER graph commit.
                if let chosen {
                    try DeviceConfiguration.configureDevice(device, format: chosen.format, duration: chosen.duration)
                }
                session.startRunning()
                // Some macOS UVC drivers renegotiate once more when streaming starts.
                if let chosen {
                    try DeviceConfiguration.configureDevice(device, format: chosen.format, duration: chosen.duration)
                }
                let configuredDuration=device.activeVideoMinFrameDuration
                let configuredRate=CMTimeGetSeconds(configuredDuration)>0 ? 1/CMTimeGetSeconds(configuredDuration) : 0
                let rateDescription=String(format:"Requested: %.3f fps · Device: %.3f fps",chosen?.fps ?? 0,configuredRate)
                let message=audioStatus
                DispatchQueue.main.async { self.captureRateStatus=rateDescription; self.status="Waiting for Video"; self.audioStatus = !enabled ? "Audio disabled." : (message.isEmpty ? "Input: \(audioDevice?.localizedName ?? "None")" : message); self.detail=message.isEmpty ? "The capture device is connected. Check its HDMI source if video does not appear." : message }
            } catch {
                if configuring { session.commitConfiguration() }
                DispatchQueue.main.async { self.status="Unable to Connect"; self.detail=error.localizedDescription }
            }
        }
    }
    private func score(_ f:CaptureFormat) -> Double {
        let size=CMVideoFormatDescriptionGetDimensions(f.format.formatDescription)
        return abs(Double(size.width)-1920)+abs(Double(size.height)-1080)+abs(f.fps-60)*100
    }
    func stop() { hasFrames=false; releaseSleep(); sessionQueue.async { self.session.stopRunning(); self.mailbox.clear(); self.audioQueue.sync { self.audio.stop() } } }
    func updateVolume() { let gain=Float(muted ? 0 : volume); audioQueue.async { self.audio.volume=gain } }
    private func tick() {
        let now=CACurrentMediaTime(); let elapsed=max(0.001,now-lastTickTime); lastTickTime=now
        let s=mailbox.snapshot(); let input=s.0-lastSnapshot.0, render=s.1-lastSnapshot.1
        if input > 0 { lastFrameTime=Date() }
        let active=Date().timeIntervalSince(lastFrameTime)<2 && input > 0
        if hasFrames != active { hasFrames=active; updateSleep() }
        if !active && s.0 > 0 && status != "Unable to Connect" { status="Waiting for Video" }
        stats=captureRateStatus+"\n"+String(format:"%@\nIncoming: %d fps · Rendered: %d fps\nDropped / replaced: %d\nDraw submit → GPU complete: %.2f ms\nCallback → GPU complete age: %.2f ms\n",s.3,Int((Double(input)/elapsed).rounded()),Int((Double(render)/elapsed).rounded()),s.2,s.4,s.5)+audio.info+"\nInternal timings only; not HDMI-to-screen latency."
        lastSnapshot=(s.0,s.1)

    }
    private func updateSleep() {
        if hasFrames && preventSleep && assertion == 0 { IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,IOPMAssertionLevel(kIOPMAssertionLevelOn),"HDMI View active input" as CFString,&assertion) }
        else if !hasFrames || !preventSleep { releaseSleep() }
    }
    private func releaseSleep() { if assertion != 0 { IOPMAssertionRelease(assertion); assertion=0 } }
    func toggleBorderless() {
        if priorStyle != nil { exitFullscreen(); return }
        guard let window=NSApp.keyWindow, let screen=window.screen else { return }
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil); return }
        borderlessWindow=window; priorStyle=window.styleMask; priorFrame=window.frame
        window.styleMask = [.borderless, .resizable]; window.setFrame(screen.frame,display:true); window.makeKeyAndOrderFront(nil)
    }
    func exitFullscreen() {
        if let style=priorStyle, let window=borderlessWindow { window.styleMask=style; if let frame=priorFrame { window.setFrame(frame,display:true) }; priorStyle=nil; priorFrame=nil }
        else if let window=NSApp.keyWindow, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        NSCursor.setHiddenUntilMouseMoves(false)
    }
}
enum CaptureError: LocalizedError { case message(String); var errorDescription:String? { if case .message(let text)=self { return text }; return nil } }

import AVFoundation
import CoreAudio
import AudioToolbox

struct AudioOutput: Identifiable { let id: UInt32; let name: String }
final class AudioPlayback: @unchecked Sendable {
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private let lock = NSLock()
    private var pending = 0
    private var queuedFrames = 0
    private var packets = 0
    private var dropped = 0
    private var sampleRate = 0.0
    private var packetFrames = 0
    private var generation = 0
    private var audioError = ""
    private var errorMessage: String {
        get { lock.lock(); defer { lock.unlock() }; return audioError }
        set { lock.lock(); audioError=newValue; lock.unlock() }
    }
    var limit = 4
    var volume: Float = 0.8 { didSet { player.volume = volume } }
    var output: UInt32 = 0
    var info: String { lock.lock(); defer { lock.unlock() }; return "Audio: \(Int(sampleRate)) Hz · \(packetFrames) frames/packet\nAudio queue: \(pending) packets / \(queuedFrames) frames\nAudio received: \(packets) · discarded: \(dropped)\(audioError.isEmpty ? "" : " · " + audioError)" }
    func stop() {
        player.stop(); engine.stop(); format = nil
        lock.lock(); generation += 1; pending = 0; queuedFrames = 0; lock.unlock()
    }
    // Called exclusively on the serial audio capture queue. The capture buffer is copied
    // once because its lifetime cannot be extended across the audio player's callbacks.
    func consume(_ sample: CMSampleBuffer) {
        guard let description = CMSampleBufferGetFormatDescription(sample), let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description), let incoming = AVAudioFormat(streamDescription: asbd), asbd.pointee.mFormatID == kAudioFormatLinearPCM else { return }
        if format != incoming || !engine.isRunning {
            stop(); engine = AVAudioEngine(); player = AVAudioPlayerNode(); engine.attach(player)
            if output != 0, let unit = engine.outputNode.audioUnit {
                var target = output
                let result = AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&target,UInt32(MemoryLayout.size(ofValue:target)))
                if result != noErr { errorMessage = "Output unavailable (\(result))"; return }
            }
            engine.connect(player,to:engine.mainMixerNode,format:incoming)
            do { try engine.start(); player.volume=volume; player.play(); format=incoming; errorMessage="" }
            catch { errorMessage=error.localizedDescription; return }
        }
        let frames = CMSampleBufferGetNumSamples(sample)
        lock.lock(); packets += 1; sampleRate=incoming.sampleRate; packetFrames=frames; let allowed = pending < limit; if !allowed { dropped += 1 }; let token = generation; lock.unlock()
        guard allowed, let pcm = AVAudioPCMBuffer(pcmFormat: incoming, frameCapacity: AVAudioFrameCount(frames)) else { return }
        pcm.frameLength=AVAudioFrameCount(frames)
        let result = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(frames),into:pcm.mutableAudioBufferList)
        guard result == noErr else { errorMessage="Unsupported audio packet (\(result))"; return }
        lock.lock(); pending += 1; queuedFrames += frames; lock.unlock()
        player.scheduleBuffer(pcm,completionCallbackType:.dataPlayedBack) { [weak self] _ in
            guard let self else { return }; self.lock.lock(); defer { self.lock.unlock() }
            if self.generation == token { self.pending -= 1; self.queuedFrames -= frames }
        }
    }
    static func outputs() -> [AudioOutput] {
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var size: UInt32=0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size) == noErr else { return [] }
        var ids=[AudioDeviceID](repeating:0,count:Int(size)/MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreams,mScope:kAudioDevicePropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
            var bytes: UInt32=0
            guard AudioObjectGetPropertyDataSize(id,&streams,0,nil,&bytes) == noErr, bytes > 0 else { return nil }
            var nameAddress=AudioObjectPropertyAddress(mSelector:kAudioObjectPropertyName,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?; var length=UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id,&nameAddress,0,nil,&length,&name) == noErr else { return nil }
            return AudioOutput(id:id,name:name?.takeRetainedValue() as String? ?? "Audio output")
        }
    }
}

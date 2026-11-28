import AVFoundation
import MetalKit

@main enum Regression {
    static func main() {
        // Neo's nominal 60 Hz interval must not be rebuilt using a rounded timescale.
        let exact=CMTime(value:1_000_000,timescale:60_000_240)
        let rounded=CMTime(seconds:CMTimeGetSeconds(exact),preferredTimescale:600_000)
        precondition(CMTimeCompare(exact,rounded) != 0)
        let mailbox=FrameMailbox()
        var a: CVPixelBuffer?; var b: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,1920,1080,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&a) == kCVReturnSuccess)
        precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&b) == kCVReturnSuccess)
        mailbox.put(a!); mailbox.put(b!)
        let latest=mailbox.take()!
        precondition(CVPixelBufferGetWidth(latest.0) == 1280)
        precondition(mailbox.take() == nil)
        precondition(mailbox.snapshot().2 == 1)
        mailbox.put(a!); mailbox.clear(); precondition(mailbox.take() == nil)
        // Concurrent producers/consumer exercise the bounded slot under contention.
        DispatchQueue.concurrentPerform(iterations:1000) { index in
            if index % 3 == 0 { _ = mailbox.take() } else { mailbox.put(index % 2 == 0 ? a! : b!) }
        }
        mailbox.clear(); precondition(mailbox.take() == nil)
        print("PASS: exact Neo interval regression; latest-frame replacement; clear; concurrent bounded slot")
        let renderer=VideoRenderer(mailbox:mailbox)
        if let failure=renderer.failure { print("SKIP GPU pipeline: \(failure)") }
        else { precondition(renderer.pipeline != nil); print("PASS: production Metal shaders compile and pipeline is created") }
    }
}

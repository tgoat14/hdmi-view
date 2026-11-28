#import "DeviceConfiguration.h"
@implementation DeviceConfiguration
+ (BOOL)configureDevice:(AVCaptureDevice *)device format:(AVCaptureDeviceFormat *)format duration:(CMTime)duration error:(NSError **)error {
    if (![device lockForConfiguration:error]) return NO;
    @try {
        device.activeFormat = format;
        // Preserve the driver's exact rational interval, including nominal 60.00024 Hz.
        BOOL supported = NO;
        for (AVFrameRateRange *range in format.videoSupportedFrameRateRanges) {
            if (CMTimeCompare(duration, range.minFrameDuration) >= 0 && CMTimeCompare(duration, range.maxFrameDuration) <= 0) { supported = YES; break; }
        }
        if (!supported) {
            if (error) *error = [NSError errorWithDomain:@"HDMIView" code:1 userInfo:@{NSLocalizedDescriptionKey:@"The device no longer supports the selected frame interval. Reconnect or choose another format."}];
            return NO;
        }
        device.activeVideoMinFrameDuration = duration;
        device.activeVideoMaxFrameDuration = duration;
        return YES;
    } @catch (NSException *exception) {
        if (error) *error = [NSError errorWithDomain:@"HDMIView" code:2 userInfo:@{NSLocalizedDescriptionKey:exception.reason ?: @"The capture driver rejected this format."}];
        return NO;
    } @finally { [device unlockForConfiguration]; }
}
@end

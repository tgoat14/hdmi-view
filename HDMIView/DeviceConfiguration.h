#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface DeviceConfiguration : NSObject
+ (BOOL)configureDevice:(AVCaptureDevice *)device format:(AVCaptureDeviceFormat *)format duration:(CMTime)duration error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END

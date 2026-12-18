#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GeodeReleaseInfo : NSObject
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *tag;
@property (nonatomic, copy) NSString *gdVersion;
@property (nonatomic, copy) NSString *iosDownloadURL;
@property (nonatomic, copy, nullable) NSString *sha256Hash;
@end

@interface GeodeAPIClient : NSObject

+ (void)fetchLatestReleaseWithCompletion:(void (^)(GeodeReleaseInfo * _Nullable info, NSError * _Nullable error))completion;

+ (void)downloadAndInstallGeode:(GeodeReleaseInfo *)info
                      targetDir:(NSString *)targetDir
                       progress:(void (^ _Nullable)(double fraction))progress
                     completion:(void (^)(NSString * _Nullable geodeDylibPath, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END

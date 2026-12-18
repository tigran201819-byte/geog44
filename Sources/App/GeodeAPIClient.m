#import "GeodeAPIClient.h"
#import "ZipArchiveTool.h"
#import <CommonCrypto/CommonDigest.h>

@implementation GeodeReleaseInfo
@end

@interface GeodeAPIClient () <NSURLSessionDownloadDelegate>
@property (nonatomic, copy) void (^progressBlock)(double fraction);
@property (nonatomic, copy) void (^downloadCompletion)(NSURL * _Nullable location, NSError * _Nullable error);
@end

@implementation GeodeAPIClient

+ (NSError *)errorWithMessage:(NSString *)msg code:(NSInteger)code {
    return [NSError errorWithDomain:@"GeodeZeroJIT.API"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : msg ?: @"API Error"}];
}

+ (NSString *)sha256ForFileAtPath:(NSString *)path {
    FILE *fp = fopen(path.UTF8String, "rb");
    if (!fp) {
        return nil;
    }
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buf[32768];
    size_t n = 0;
    while ((n = fread(buf, 1, sizeof(buf), fp)) > 0) {
        CC_SHA256_Update(&ctx, buf, (CC_LONG)n);
    }
    fclose(fp);

    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [hex copy];
}

+ (void)fetchFromURL:(NSString *)urlString
          completion:(void (^)(GeodeReleaseInfo * _Nullable info, NSError * _Nullable error))completion {
    NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:urlString]
                                         cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                     timeoutInterval:20.0];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
                                                                 completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err || !data) {
            completion(nil, err ?: [self errorWithMessage:@"Пустой ответ от api.geode-sdk.org" code:1]);
            return;
        }
        NSError *jsonErr = nil;
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
        if (jsonErr || ![root isKindOfClass:[NSDictionary class]]) {
            completion(nil, jsonErr ?: [self errorWithMessage:@"Некорректный JSON от API Geode" code:2]);
            return;
        }
        NSString *apiErr = root[@"error"];
        if ([apiErr isKindOfClass:[NSString class]] && apiErr.length > 0) {
            completion(nil, [self errorWithMessage:apiErr code:3]);
            return;
        }
        NSDictionary *payload = root[@"payload"];
        if (![payload isKindOfClass:[NSDictionary class]]) {
            completion(nil, [self errorWithMessage:@"Отсутствует payload в ответе Geode API" code:4]);
            return;
        }
        NSDictionary *downloads = payload[@"downloads"];
        NSDictionary *iosEntry = [downloads isKindOfClass:[NSDictionary class]] ? downloads[@"ios"] : nil;
        NSString *iosURL = [iosEntry isKindOfClass:[NSDictionary class]] ? iosEntry[@"url"] : nil;
        if (![iosURL isKindOfClass:[NSString class]] || iosURL.length == 0) {
            completion(nil, [self errorWithMessage:@"Официальная сборка iOS не найдена в ответе API" code:5]);
            return;
        }

        GeodeReleaseInfo *info = [GeodeReleaseInfo new];
        info.version = [payload[@"version"] isKindOfClass:[NSString class]] ? payload[@"version"] : @"unknown";
        info.tag = [payload[@"tag"] isKindOfClass:[NSString class]] ? payload[@"tag"] : info.version;
        NSDictionary *gdDict = [payload[@"gd"] isKindOfClass:[NSDictionary class]] ? payload[@"gd"] : @{};
        info.gdVersion = [gdDict[@"ios"] isKindOfClass:[NSString class]] ? gdDict[@"ios"] : @"2.2091";
        info.iosDownloadURL = iosURL;
        id hashObj = iosEntry[@"hash"];
        info.sha256Hash = [hashObj isKindOfClass:[NSString class]] ? hashObj : nil;
        completion(info, nil);
    }];
    [task resume];
}

+ (void)fetchLatestReleaseWithCompletion:(void (^)(GeodeReleaseInfo * _Nullable info, NSError * _Nullable error))completion {
    [self fetchFromURL:@"https://api.geode-sdk.org/v1/loader/versions/latest"
            completion:^(GeodeReleaseInfo *info, NSError *error) {
        if (info) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(info, nil);
            });
            return;
        }
        [self fetchFromURL:@"https://api.geode-sdk.org/v1/loader/versions/latest?gd=2.2091"
                completion:^(GeodeReleaseInfo *fallbackInfo, NSError *fallbackError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(fallbackInfo, fallbackError ?: error);
            });
        }];
    }];
}

+ (void)downloadAndInstallGeode:(GeodeReleaseInfo *)info
                      targetDir:(NSString *)targetDir
                       progress:(void (^)(double))progress
                     completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    GeodeAPIClient *client = [GeodeAPIClient new];
    client.progressBlock = progress;
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg delegate:client delegateQueue:nil];

    __block GeodeAPIClient *retainedClient = client;
    client.downloadCompletion = ^(NSURL *location, NSError *dlError) {
        retainedClient = nil;
        if (dlError || !location) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, dlError ?: [self errorWithMessage:@"Ошибка скачивания архива Geode" code:10]);
            });
            return;
        }

        if (info.sha256Hash.length > 0) {
            NSString *actual = [self sha256ForFileAtPath:location.path];
            if (![actual.lowercaseString isEqualToString:info.sha256Hash.lowercaseString]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, [self errorWithMessage:[NSString stringWithFormat:@"Не совпал SHA-256 (%@ vs %@)", actual, info.sha256Hash] code:11]);
                });
                return;
            }
        }

        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:targetDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSError *zipErr = nil;
        if (![ZipArchiveTool extractZipAtPath:location.path toDirectory:targetDir error:&zipErr]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, zipErr ?: [self errorWithMessage:@"Ошибка распаковки Geode ZIP" code:12]);
            });
            return;
        }

        NSString *dylibPath = [targetDir stringByAppendingPathComponent:@"Geode.ios.dylib"];
        if (![fm fileExistsAtPath:dylibPath]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, [self errorWithMessage:@"В архиве не найден Geode.ios.dylib" code:13]);
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(dylibPath, nil);
        });
    };

    NSURLSessionDownloadTask *task = [session downloadTaskWithURL:[NSURL URLWithString:info.iosDownloadURL]];
    [task resume];
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (self.progressBlock && totalBytesExpectedToWrite > 0) {
        double frac = (double)totalBytesWritten / (double)totalBytesExpectedToWrite;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.progressBlock(frac);
        });
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    NSString *tmpCopy = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    [[NSFileManager defaultManager] copyItemAtURL:location toURL:[NSURL fileURLWithPath:tmpCopy] error:nil];
    if (self.downloadCompletion) {
        self.downloadCompletion([NSURL fileURLWithPath:tmpCopy], nil);
        self.downloadCompletion = nil;
    }
    [session finishTasksAndInvalidate];
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    if (error && self.downloadCompletion) {
        self.downloadCompletion(nil, error);
        self.downloadCompletion = nil;
        [session finishTasksAndInvalidate];
    }
}

@end

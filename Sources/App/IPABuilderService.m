#import "IPABuilderService.h"
#import "MachOStaticPatcher.h"
#import "ZipArchiveTool.h"
#import <objc/runtime.h>

@interface GDURLDownloader : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, copy) void (^progressBlock)(double fraction);
@property (nonatomic, copy) void (^completionBlock)(BOOL success, NSError * _Nullable error);
@property (nonatomic, copy) NSString *destPath;
@end

@implementation GDURLDownloader

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (self.progressBlock && totalBytesExpectedToWrite > 0) {
        double f = (double)totalBytesWritten / (double)totalBytesExpectedToWrite;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.progressBlock(f);
        });
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:[self.destPath stringByDeletingLastPathComponent]
  withIntermediateDirectories:YES
                   attributes:nil
                        error:nil];
    [fm removeItemAtPath:self.destPath error:nil];
    NSError *err = nil;
    BOOL ok = [fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:self.destPath] error:&err];
    if (self.completionBlock) {
        void (^cb)(BOOL, NSError *) = self.completionBlock;
        self.completionBlock = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(ok, err);
        });
    }
    [session finishTasksAndInvalidate];
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    if (error && self.completionBlock) {
        void (^cb)(BOOL, NSError *) = self.completionBlock;
        self.completionBlock = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(NO, error);
        });
        [session finishTasksAndInvalidate];
    }
}

@end

@implementation IPABuilderService

+ (NSError *)errorWithMsg:(NSString *)msg code:(NSInteger)code {
    return [NSError errorWithDomain:@"GeodeZeroJIT.Builder"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : msg ?: @"Build error"}];
}

+ (NSString *)workspaceDir {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [docs stringByAppendingPathComponent:@"GeodeZeroJIT"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSString *)gdOriginalIPAPath {
    return [[self workspaceDir] stringByAppendingPathComponent:@"gd_original.ipa"];
}

+ (NSString *)geodeDir {
    NSString *dir = [[self workspaceDir] stringByAppendingPathComponent:@"geode"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSString *)geodeDylibPath {
    return [[self geodeDir] stringByAppendingPathComponent:@"Geode.ios.dylib"];
}

+ (NSString *)modsDir {
    NSString *dir = [[self workspaceDir] stringByAppendingPathComponent:@"mods"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSString *)outputIPAPath {
    NSString *dir = [[self workspaceDir] stringByAppendingPathComponent:@"output"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"GeometryDash-2.2091-Geode-120Hz.ipa"];
}

+ (BOOL)hasImportedGDIPA {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self gdOriginalIPAPath]];
}

+ (BOOL)hasInstalledGeodeDylib {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self geodeDylibPath]];
}

+ (NSArray<NSString *> *)installedModFileNames {
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self modsDir] error:nil];
    NSMutableArray<NSString *> *res = [NSMutableArray array];
    for (NSString *name in items) {
        if ([name.pathExtension.lowercaseString isEqualToString:@"geode"]) {
            [res addObject:name];
        }
    }
    return [res sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

+ (BOOL)isAppStoreGDInstalled {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsCls) return NO;
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (![wsCls respondsToSelector:defSel]) return NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id ws = [wsCls performSelector:defSel];
    SEL chkSel = NSSelectorFromString(@"applicationIsInstalled:");
    if (ws && [ws respondsToSelector:chkSel]) {
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:[ws methodSignatureForSelector:chkSel]];
        [inv setTarget:ws];
        [inv setSelector:chkSel];
        NSString *bid = @"com.robtop.geometryjump";
        [inv setArgument:&bid atIndex:2];
        [inv invoke];
        BOOL installed = NO;
        [inv getReturnValue:&installed];
        return installed;
    }
#pragma clang diagnostic pop
    return NO;
}

+ (BOOL)openAppStoreGD {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsCls) return NO;
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (![wsCls respondsToSelector:defSel]) return NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id ws = [wsCls performSelector:defSel];
    SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (ws && [ws respondsToSelector:openSel]) {
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:[ws methodSignatureForSelector:openSel]];
        [inv setTarget:ws];
        [inv setSelector:openSel];
        NSString *bid = @"com.robtop.geometryjump";
        [inv setArgument:&bid atIndex:2];
        [inv invoke];
        BOOL opened = NO;
        [inv getReturnValue:&opened];
        return opened;
    }
#pragma clang diagnostic pop
    return NO;
}

+ (BOOL)importGDIPAFromURL:(NSURL *)url error:(NSError **)error {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dst = [self gdOriginalIPAPath];
    [fm removeItemAtPath:dst error:nil];
    BOOL ok = [fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:dst] error:error];
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }
    return ok;
}

+ (BOOL)importGeodeModFromURL:(NSURL *)url error:(NSError **)error {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dst = [[self modsDir] stringByAppendingPathComponent:url.lastPathComponent];
    [fm removeItemAtPath:dst error:nil];
    BOOL ok = [fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:dst] error:error];
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }
    return ok;
}

+ (void)clearMods {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *name in [self installedModFileNames]) {
        [fm removeItemAtPath:[[self modsDir] stringByAppendingPathComponent:name] error:nil];
    }
}

+ (void)downloadGDIPAFromURLString:(NSString *)urlString
                          progress:(void (^)(double))progress
                        completion:(void (^)(BOOL, NSError * _Nullable))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || !url.scheme) {
        completion(NO, [self errorWithMsg:@"Некорректный URL для IPA." code:1]);
        return;
    }
    GDURLDownloader *dl = [GDURLDownloader new];
    dl.destPath = [self gdOriginalIPAPath];
    dl.progressBlock = progress;
    __block GDURLDownloader *retained = dl;
    dl.completionBlock = ^(BOOL success, NSError *err) {
        retained = nil;
        completion(success, err);
    };
    NSURLSession *session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]
                                                          delegate:dl
                                                     delegateQueue:nil];
    [[session downloadTaskWithURL:url] resume];
}

+ (void)buildPatchedIPAWithHandlerOffset:(uint64_t)handlerOffset
                             enable120Hz:(BOOL)enable120Hz
                                safeMode:(BOOL)safeMode
                                progress:(void (^)(double, NSString *))progress
                                     log:(void (^)(NSString *))log
                              completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    void (^report)(double, NSString *) = ^(double f, NSString *stage) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (progress) progress(f, stage);
            if (log && stage.length > 0) log(stage);
        });
    };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![self hasImportedGDIPA]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, [self errorWithMsg:@"Сначала импортируй .ipa Geometry Dash 2.2091." code:10]);
            });
            return;
        }
        if (![self hasInstalledGeodeDylib]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, [self errorWithMsg:@"Сначала скачай Geode.ios.dylib (v6.1.0+)." code:11]);
            });
            return;
        }

        NSString *workDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        NSString *payloadDir = [workDir stringByAppendingPathComponent:@"Payload"];
        NSError *err = nil;

        @try {
            report(0.10, @"Распаковка Geometry Dash .ipa...");
            if (![ZipArchiveTool extractZipAtPath:[self gdOriginalIPAPath] toDirectory:workDir error:&err]) {
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }

            NSArray<NSString *> *payloadItems = [fm contentsOfDirectoryAtPath:payloadDir error:&err];
            NSString *appBundleName = nil;
            for (NSString *item in payloadItems) {
                if ([item.pathExtension.lowercaseString isEqualToString:@"app"]) {
                    appBundleName = item;
                    break;
                }
            }
            if (!appBundleName) {
                err = [self errorWithMsg:@"Внутри IPA не найден Payload/*.app." code:12];
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }

            NSString *gdAppDir = [payloadDir stringByAppendingPathComponent:appBundleName];
            NSString *infoPlistPath = [gdAppDir stringByAppendingPathComponent:@"Info.plist"];
            NSMutableDictionary *infoDict = [[NSMutableDictionary alloc] initWithContentsOfFile:infoPlistPath];
            if (!infoDict) {
                err = [self errorWithMsg:@"Не найден Info.plist внутри Geometry Dash." code:13];
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }

            NSString *execName = infoDict[@"CFBundleExecutable"] ?: @"GeometryJump";
            NSString *gdVer = infoDict[@"CFBundleShortVersionString"] ?: @"?";
            NSString *execPath = [gdAppDir stringByAppendingPathComponent:execName];
            report(0.22, [NSString stringWithFormat:@"Обнаружен %@ (версия GD: %@)", execName, gdVer]);

            if (![MachOStaticPatcher isBinaryDecryptedAtPath:execPath error:&err]) {
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }

            // Prepare Frameworks, mods, and geode_mods directories inside app bundle
            NSString *frameworksDir = [gdAppDir stringByAppendingPathComponent:@"Frameworks"];
            NSString *appModsDir = [gdAppDir stringByAppendingPathComponent:@"mods"];
            NSString *appGeodeModsDir = [gdAppDir stringByAppendingPathComponent:@"geode_mods"];
            [fm createDirectoryAtPath:frameworksDir withIntermediateDirectories:YES attributes:nil error:nil];
            [fm createDirectoryAtPath:appModsDir withIntermediateDirectories:YES attributes:nil error:nil];
            [fm createDirectoryAtPath:appGeodeModsDir withIntermediateDirectories:YES attributes:nil error:nil];

            // Copy Geode.ios.dylib into Frameworks/
            report(0.35, @"Копирование Geode.ios.dylib и модов...");
            NSString *bundledGeodeDylib = [frameworksDir stringByAppendingPathComponent:@"Geode.ios.dylib"];
            [fm removeItemAtPath:bundledGeodeDylib error:nil];
            if (![fm copyItemAtPath:[self geodeDylibPath] toPath:bundledGeodeDylib error:&err]) {
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }
            if (enable120Hz) {
                [MachOStaticPatcher patchDylibOpenGLESToANGLEAtPath:bundledGeodeDylib error:nil];
            }

            // Extract .geode mods for JIT-less static hooks
            NSMutableArray<NSString *> *modDylibsInApp = [NSMutableArray array];
            NSString *modsUnzipTmp = [workDir stringByAppendingPathComponent:@"mods_unzip"];
            for (NSString *modFile in [self installedModFileNames]) {
                NSString *modSrc = [[self modsDir] stringByAppendingPathComponent:modFile];
                NSString *modDst = [appGeodeModsDir stringByAppendingPathComponent:modFile];
                [fm copyItemAtPath:modSrc toPath:modDst error:nil];

                NSString *oneModDir = [modsUnzipTmp stringByAppendingPathComponent:[modFile stringByDeletingPathExtension]];
                if ([ZipArchiveTool extractZipAtPath:modSrc toDirectory:oneModDir error:nil]) {
                    NSData *jsonData = [NSData dataWithContentsOfFile:[oneModDir stringByAppendingPathComponent:@"mod.json"]];
                    NSDictionary *modJson = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
                    if ([modJson isKindOfClass:[NSDictionary class]] && [modJson[@"requires-patching"] boolValue]) {
                        report(0.42, [NSString stringWithFormat:@"Пропущен мод %@ (требует JIT).", modFile]);
                        [fm removeItemAtPath:modDst error:nil];
                        continue;
                    }
                    for (NSString *entry in [fm contentsOfDirectoryAtPath:oneModDir error:nil]) {
                        if ([entry hasSuffix:@"ios.dylib"]) {
                            NSString *srcDylib = [oneModDir stringByAppendingPathComponent:entry];
                            NSString *dstDylib = [appModsDir stringByAppendingPathComponent:entry];
                            [fm removeItemAtPath:dstDylib error:nil];
                            if ([fm copyItemAtPath:srcDylib toPath:dstDylib error:nil]) {
                                if (enable120Hz) {
                                    [MachOStaticPatcher patchDylibOpenGLESToANGLEAtPath:dstDylib error:nil];
                                }
                                [modDylibsInApp addObject:dstDylib];
                            }
                        }
                    }
                }
            }

            report(0.58, @"Статический JIT-Less патч бинарника (TulipHook)...");
            if (![MachOStaticPatcher patchGeometryDashBinaryAtPath:execPath
                                                   geodeDylibPath:bundledGeodeDylib
                                                    modDylibPaths:modDylibsInApp
                                                   handlerAddress:handlerOffset
                                                      enable120Hz:enable120Hz
                                                         logBlock:^(NSString *m) { report(0.70, m); }
                                                            error:&err]) {
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }

            report(0.80, @"Встраивание GeodeBoot, CAHighFPS и ANGLEGLKit...");
            NSString *bundledRoot = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"BundledFrameworks"];
            NSMutableArray<NSString *> *itemsToCopy = [NSMutableArray arrayWithObject:@"GeodeBoot.dylib"];
            if (enable120Hz) {
                [itemsToCopy addObjectsFromArray:@[
                    @"CAHighFPS.dylib",
                    @"ANGLEGLKit.framework",
                    @"libEGL.framework",
                    @"libGLESv2.framework"
                ]];
            }
            for (NSString *itemName in itemsToCopy) {
                NSString *src = [bundledRoot stringByAppendingPathComponent:itemName];
                NSString *dst = [frameworksDir stringByAppendingPathComponent:itemName];
                if (![fm fileExistsAtPath:src]) {
                    err = [self errorWithMsg:[NSString stringWithFormat:@"Отсутствует встроенный компонент: %@", itemName] code:14];
                    @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
                }
                [fm removeItemAtPath:dst error:nil];
                if (![fm copyItemAtPath:src toPath:dst error:&err]) {
                    @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
                }
            }

            report(0.88, @"Обновление Info.plist (120 Гц + Game Mode)...");
            infoDict[@"CADisableMinimumFrameDurationOnPhone"] = @YES;
            infoDict[@"CADisableMinimumFrameDuration"] = @YES;
            infoDict[@"GCSupportsGameMode"] = @YES;
            infoDict[@"GeodeZeroJIT120Hz"] = @(enable120Hz);
            infoDict[@"GeodeZeroJITHandlerOffset"] = [NSString stringWithFormat:@"%llx", handlerOffset];
            infoDict[@"GeodeZeroJITSafeMode"] = @(safeMode);
            [infoDict writeToFile:infoPlistPath atomically:YES];

            // Remove stale App Store / old CodeSignature so LiveContainer signs cleanly
            [fm removeItemAtPath:[gdAppDir stringByAppendingPathComponent:@"_CodeSignature"] error:nil];

            report(0.92, @"Упаковка готового .ipa...");
            NSString *outPath = [self outputIPAPath];
            [fm removeItemAtPath:outPath error:nil];
            if (![ZipArchiveTool createZipAtPath:outPath fromDirectory:payloadDir rootFolderName:@"Payload" error:&err]) {
                @throw [NSException exceptionWithName:@"BuildErr" reason:err.localizedDescription userInfo:nil];
            }

            report(1.0, @"Готово! Пропатченный 120 Гц IPA создан.");
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(outPath, nil);
            });
        } @catch (NSException *ex) {
            NSError *finalErr = err ?: [self errorWithMsg:ex.reason code:99];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, finalErr);
            });
        } @finally {
            [fm removeItemAtPath:workDir error:nil];
        }
    });
}

@end

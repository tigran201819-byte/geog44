#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface IPABuilderService : NSObject

+ (NSString *)workspaceDir;
+ (NSString *)gdOriginalIPAPath;
+ (NSString *)geodeDir;
+ (NSString *)geodeDylibPath;
+ (NSString *)modsDir;
+ (NSString *)outputIPAPath;

+ (BOOL)hasImportedGDIPA;
+ (BOOL)hasInstalledGeodeDylib;
+ (NSArray<NSString *> *)installedModFileNames;

+ (BOOL)isAppStoreGDInstalled;
+ (BOOL)openAppStoreGD;

+ (BOOL)importGDIPAFromURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)importGeodeModFromURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error;
+ (void)clearMods;

+ (void)downloadGDIPAFromURLString:(NSString *)urlString
                          progress:(void (^ _Nullable)(double fraction))progress
                        completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

+ (void)buildPatchedIPAWithHandlerOffset:(uint64_t)handlerOffset
                             enable120Hz:(BOOL)enable120Hz
                                safeMode:(BOOL)safeMode
                                progress:(void (^ _Nullable)(double fraction, NSString *stage))progress
                                     log:(void (^ _Nullable)(NSString *line))log
                              completion:(void (^)(NSString * _Nullable outputIPAPath, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END

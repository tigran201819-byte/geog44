#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZipArchiveTool : NSObject

+ (BOOL)extractZipAtPath:(NSString *)zipPath
             toDirectory:(NSString *)destDir
                   error:(NSError * _Nullable * _Nullable)error;

+ (BOOL)createZipAtPath:(NSString *)zipPath
          fromDirectory:(NSString *)srcDir
         rootFolderName:(nullable NSString *)rootFolderName
                  error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END

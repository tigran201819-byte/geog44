#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MachOStaticPatcher : NSObject

+ (BOOL)isBinaryDecryptedAtPath:(NSString *)execPath error:(NSError * _Nullable * _Nullable)error;

+ (BOOL)patchGeometryDashBinaryAtPath:(NSString *)execPath
                       geodeDylibPath:(NSString *)geodeDylibPath
                        modDylibPaths:(NSArray<NSString *> *)modDylibPaths
                       handlerAddress:(uint64_t)handlerAddress
                          enable120Hz:(BOOL)enable120Hz
                             logBlock:(void (^ _Nullable)(NSString *message))logBlock
                                error:(NSError * _Nullable * _Nullable)error;

+ (BOOL)patchDylibOpenGLESToANGLEAtPath:(NSString *)dylibPath
                                  error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END

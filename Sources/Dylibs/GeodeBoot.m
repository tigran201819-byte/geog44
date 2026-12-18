#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <stdlib.h>

static IMP gOrig_didFinishLaunching = NULL;
static BOOL gGeodeLoaded = NO;

static void syncBundledGeodeMods(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *bundledMods = [[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"geode_mods"];
    if (![fm fileExistsAtPath:bundledMods]) {
        return;
    }

    NSArray<NSString *> *appSupportDirs = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *appSupport = appSupportDirs.firstObject;
    if (!appSupport) {
        return;
    }

    NSString *targetModsDir = [appSupport stringByAppendingPathComponent:@"GeometryDash/game/geode/mods"];
    [fm createDirectoryAtPath:targetModsDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:bundledMods error:nil];
    for (NSString *name in items) {
        if (![name.pathExtension.lowercaseString isEqualToString:@"geode"]) {
            continue;
        }
        NSString *src = [bundledMods stringByAppendingPathComponent:name];
        NSString *dst = [targetModsDir stringByAppendingPathComponent:name];
        if (![fm fileExistsAtPath:dst]) {
            [fm copyItemAtPath:src toPath:dst error:nil];
        }
    }
}

static void showBootErrorAlert(NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        window.rootViewController = [UIViewController new];
        window.windowLevel = UIWindowLevelAlert + 100.0f;
        UIWindowScene *scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            window.windowScene = scene;
        }
        [window makeKeyAndVisible];

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Geode ZeroJIT"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
                                                    window.hidden = YES;
                                                }]];
        [window.rootViewController presentViewController:alert animated:YES completion:nil];
        objc_setAssociatedObject(alert, @"GeodeBootWindow", window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

static BOOL hook_applicationDidFinishLaunching(id self, SEL _cmd, UIApplication *application, NSDictionary *launchOptions) {
    if (!gGeodeLoaded) {
        gGeodeLoaded = YES;
        @autoreleasepool {
            syncBundledGeodeMods();

            NSDictionary *info = [NSBundle mainBundle].infoDictionary;
            NSNumber *fpsFlag = info[@"GeodeZeroJIT120Hz"];
            BOOL enable120Hz = (fpsFlag != nil) ? fpsFlag.boolValue : YES;

            NSNumber *safeFlag = info[@"GeodeZeroJITSafeMode"];
            BOOL safeMode = (safeFlag != nil) ? safeFlag.boolValue : NO;

            NSString *handlerOffset = info[@"GeodeZeroJITHandlerOffset"];
            if (![handlerOffset isKindOfClass:[NSString class]] || handlerOffset.length == 0) {
                handlerOffset = @"a4c000";
            }
            if ([handlerOffset hasPrefix:@"0x"] || [handlerOffset hasPrefix:@"0X"]) {
                handlerOffset = [handlerOffset substringFromIndex:2];
            }

            if (enable120Hz) {
                setenv("ANGLEGLKit", "1", 1);
            }

            NSString *modsDir = [[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"mods"];
            NSMutableString *launchArgs = [NSMutableString stringWithFormat:@"--geode:use-common-handler-offset=%@ --geode:binary-dir=\"%@\"",
                                           handlerOffset,
                                           modsDir];
            if (safeMode) {
                [launchArgs appendString:@" --geode:safe-mode"];
            }
            setenv("LAUNCHARGS", launchArgs.UTF8String, 1);
            NSLog(@"[GeodeBoot] LAUNCHARGS=%s", getenv("LAUNCHARGS"));

            if (enable120Hz) {
                void *fpsHandle = dlopen("@loader_path/CAHighFPS.dylib", RTLD_LAZY | RTLD_GLOBAL);
                if (!fpsHandle) {
                    const char *err = dlerror();
                    NSLog(@"[GeodeBoot] CAHighFPS.dylib load warning: %s", err ? err : "unknown");
                }
            }

            void *geodeHandle = dlopen("@loader_path/Geode.ios.dylib", RTLD_LAZY | RTLD_GLOBAL);
            if (!geodeHandle) {
                const char *err = dlerror();
                NSString *msg = [NSString stringWithFormat:@"Не удалось загрузить Geode.ios.dylib:\n%s",
                                 err ? err : "Unknown dlopen error"];
                NSLog(@"[GeodeBoot] %@", msg);
                showBootErrorAlert(msg);
            } else {
                NSLog(@"[GeodeBoot] Loaded Geode.ios.dylib (JIT-Less)");
            }
        }
    }

    typedef BOOL (*OrigFn)(id, SEL, UIApplication *, NSDictionary *);
    if (gOrig_didFinishLaunching) {
        return ((OrigFn)gOrig_didFinishLaunching)(self, _cmd, application, launchOptions);
    }
    return YES;
}

__attribute__((constructor))
static void GeodeBootInit(void) {
    @autoreleasepool {
        Class appCtrl = NSClassFromString(@"AppController");
        if (!appCtrl) {
            NSLog(@"[GeodeBoot] AppController class not found");
            return;
        }
        SEL sel = @selector(application:didFinishLaunchingWithOptions:);
        Method m = class_getInstanceMethod(appCtrl, sel);
        if (!m) {
            NSLog(@"[GeodeBoot] application:didFinishLaunchingWithOptions: not found");
            return;
        }
        gOrig_didFinishLaunching = method_setImplementation(m, (IMP)hook_applicationDidFinishLaunching);
        NSLog(@"[GeodeBoot] Swizzled AppController launch for JIT-Less Geode");
    }
}

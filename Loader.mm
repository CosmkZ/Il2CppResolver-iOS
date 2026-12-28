//
//  Loader.mm
//  Il2CppDumper injected-dylib / Theos entry point.
//
//  Injection flow (PlayCover UserPlugins / TrollFools / ESign / Sideloadly):
//    1. dylib loads with the game process, constructor schedules a background
//       thread.
//    2. Wait for UnityFramework.framework (or the main executable in older
//       main-binary Unity builds) to appear in dyld.
//    3. Resolve il2cpp_* exports and wait until il2cpp_domain_get() is non-null
//       (i.e. il2cpp_init has finished), then attach the worker thread.
//    4. Run the full SDK dump into <App>/Documents/Il2CppSDK (or
//       $IL2CPP_SDK_DUMP_DIR when set).
//
//  Environment variables:
//      IL2CPP_SDK_DEBUG=1      verbose os_log output
//      IL2CPP_SDK_DUMP_DIR=... custom output directory
//      IL2CPP_SDK_FORCE_WAIT=1 force waiting even if no UnityFramework is seen
//      IL2CPP_SDK_SETTLE_SECONDS=N  wait N seconds after IL2CPP init before
//                                   dumping (default 15, range 0..300)
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>
#import <mach-o/dyld.h>

#include "Resolver.h"
#include "Utils/Logger.hpp"

#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <unistd.h>

namespace
{
    bool EnvFlag(const char* Name)
    {
        const char* Value = getenv(Name);
        return Value && *Value && strcmp(Value, "0") != 0;
    }

    // Standard Unity iOS layout: <App>.app/Frameworks/UnityFramework.framework/UnityFramework.
    // Returns an absolute path inside the app bundle, or nil for old builds
    // where IL2CPP is linked into the main executable.
    NSString* FindUnityFrameworkPath()
    {
        NSString* BundlePath = [NSBundle mainBundle].bundlePath;
        if (BundlePath.length == 0)
            return nil;

        NSArray<NSString*>* Candidates = @[
            [BundlePath stringByAppendingPathComponent:@"Frameworks/UnityFramework.framework/UnityFramework"],
            [BundlePath stringByAppendingPathComponent:@"UnityFramework.framework/UnityFramework"],
        ];
        NSFileManager* FileManager = [NSFileManager defaultManager];
        for (NSString* Candidate in Candidates)
        {
            if ([FileManager fileExistsAtPath:Candidate])
                return Candidate;
        }
        return nil;
    }

    // Only used to decide whether this process hosts a Unity/IL2CPP runtime;
    // lets non-Unity apps exit quietly instead of spamming Init() errors.
    bool RuntimeImageLikelyPresent()
    {
        if (EnvFlag("IL2CPP_SDK_FORCE_WAIT"))
            return true;
        if (FindUnityFrameworkPath() != nil)
            return true;
        if (dlsym(RTLD_DEFAULT, "il2cpp_domain_get") || dlsym(RTLD_DEFAULT, "il2cpp_init"))
            return true;

        const uint32_t Count = _dyld_image_count();
        for (uint32_t i = 0; i < Count; ++i)
        {
            const char* Name = _dyld_get_image_name(i);
            if (Name && strstr(Name, "UnityFramework"))
                return true;
        }
        return false;
    }

    // Output directory. On iOS this is the app sandbox's Documents directory
    // (visible through Filza / the Files app when the game exposes file sharing).
    NSString* ResolveOutputDirectory()
    {
        const char* Env = getenv("IL2CPP_SDK_DUMP_DIR");
        if (Env && *Env)
            return [NSString stringWithUTF8String:Env];

        NSArray<NSString*>* Dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString* Documents = Dirs.firstObject;
        if (Documents.length == 0)
            Documents = NSTemporaryDirectory();
        return [Documents stringByAppendingPathComponent:@"Il2CppSDK"];
    }

    void RunDumper()
    {
        @autoreleasepool
        {
            const bool bDebug = EnvFlag("IL2CPP_SDK_DEBUG");
            NSString* BundleId = [NSBundle mainBundle].bundleIdentifier ?: @"?";
            NSLog(@"[Il2CppResolver] loader started (bundle=%@, home=%@)", BundleId, NSHomeDirectory());

            // 1) Wait up to ~30 s for the Unity image to be mapped.
            bool bPresent = false;
            for (int i = 0; i < 60; ++i)
            {
                if (RuntimeImageLikelyPresent())
                {
                    bPresent = true;
                    break;
                }
                usleep(500 * 1000);
            }
            if (!bPresent)
            {
                if (bDebug)
                    NSLog(@"[Il2CppResolver] no Unity/IL2CPP image in %@; skipping dump", BundleId);
                return;
            }

            NSString* FrameworkPath = FindUnityFrameworkPath();
            if (bPresent)
            {
                NSLog(@"[Il2CppResolver] UnityFramework=%@",
                      FrameworkPath ?: @"(not found, using auto-detect)");
            }
            if (bDebug)
            {
                NSLog(@"[Il2CppResolver] bundle=%@ UnityFramework=%@",
                      BundleId, FrameworkPath ?: @"(not found, will auto-detect)");
            }

            // 2) Init() attaches the thread and resolves exports. It returns
            //    false while il2cpp_init has not completed (domain == nullptr),
            //    so retry until the runtime is ready.
            bool bInitialized = false;
            for (int attempt = 0; attempt < 120 && !bInitialized; ++attempt)
            {
                if (FrameworkPath != nil)
                {
                    // "UnityFramework" is matched against _dyld_get_image_name()
                    // (avoids /var vs /private/var path differences). The
                    // framework is linked by the app and already mapped by the
                    // time dylib initializers run.
                    bInitialized = Il2CppResolver::Init("UnityFramework", bDebug);
                    if (!bInitialized && IMemoryUtils::GetDyldInfo("UnityFramework").Header == nullptr)
                        bInitialized = Il2CppResolver::Init("auto", bDebug);
                }
                else
                {
                    bInitialized = Il2CppResolver::Init("auto", bDebug);
                }

                if (!bInitialized)
                    usleep(500 * 1000);
            }

            if (!bInitialized)
            {
                NSLog(@"[Il2CppResolver] IL2CPP did not become ready for %@; nothing dumped. "
                      @"Set IL2CPP_SDK_DEBUG=1 and check Console/os_log, or IL2CPP_SDK_FORCE_WAIT=1 for obfuscated main-binary builds.",
                      BundleId);
                return;
            }

            // 3) Dump.
            NSString* OutputDir = ResolveOutputDirectory();
            NSLog(@"[Il2CppResolver] IL2CPP ready (module=%@), dumping SDK to %@",
                  [NSString stringWithUTF8String:UnityFramework.Path ? UnityFramework.Path : "?"],
                  OutputDir);

            // Give the game's main thread time to finish its startup
            // (UnityFrameworkLoad / CrashSight / first scene). Dumping while
            // the engine is still initializing was observed to crash some
            // games that are unstable under concurrent metadata access.
            // Configurable with IL2CPP_SDK_SETTLE_SECONDS (default 15).
            int SettleSeconds = 15;
            if (const char* SettleEnv = getenv("IL2CPP_SDK_SETTLE_SECONDS"))
            {
                const int Parsed = atoi(SettleEnv);
                if (Parsed >= 0 && Parsed <= 300)
                    SettleSeconds = Parsed;
            }
            if (bDebug)
                NSLog(@"[Il2CppResolver] waiting %d s for game startup to settle...", SettleSeconds);
            for (int i = 0; i < SettleSeconds; ++i)
                usleep(1000 * 1000);

            SdkDump::Options Options;
            Options.outputDir = OutputDir.UTF8String;
            // Defaults already cover every artifact; keep per-assembly files on.
            SdkDump::Stats Stats{};
            bool bOk = false;
            for (int dumpAttempt = 0; dumpAttempt < 20 && !bOk; ++dumpAttempt)
            {
                Stats = SdkDump::Stats{};
                bOk = SdkDump::Run(Options, &Stats) && Stats.classes > 0 && Stats.images > 0;
                if (!bOk)
                {
                    if (bDebug)
                        NSLog(@"[Il2CppResolver] dump attempt %d incomplete (images=%zu classes=%zu); retrying...",
                              dumpAttempt + 1, Stats.images, Stats.classes);
                    usleep(500 * 1000);
                }
            }

            if (bOk)
            {
                NSLog(@"[Il2CppResolver] SDK dump finished: %@ (images=%zu classes=%zu fields=%zu "
                      @"methods=%zu properties=%zu events=%zu scriptMethods=%zu typeInfos=%zu errors=%zu)",
                      OutputDir,
                      Stats.images, Stats.classes, Stats.fields, Stats.methods,
                      Stats.properties, Stats.events, Stats.scriptMethods,
                      Stats.typeInfos, Stats.errors);
            }
            else
            {
                NSLog(@"[Il2CppResolver] SDK dump FAILED; see %@/dump.log", OutputDir);
            }
        }
    }
}

__attribute__((constructor)) static void Il2CppDumperEntry(void)
{
    @autoreleasepool
    {
        NSString* BundleId = [NSBundle mainBundle].bundleIdentifier ?: @"";
        if (BundleId.length == 0 ||
            [BundleId isEqualToString:@"com.apple.Preferences"] ||
            [BundleId isEqualToString:@"com.apple.springboard"])
        {
            return;
        }

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            RunDumper();
        });
    }
}

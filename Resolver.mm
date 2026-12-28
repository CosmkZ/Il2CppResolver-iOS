//
//  Resolver.mm
//  Asura
//
//  Created by Eux on 1/21/26.
//

#include "Utils/Logger.hpp"
#include "Resolver.h"
#include <dlfcn.h>
#include <array>
#include <cstring>
#include <cstdlib>
#include <string>
#import <Foundation/Foundation.h>

namespace
{
    // Obfuscation handling
    enum class ExportObfuscationType
    {
        None = 0,
        ROT,
        MAX
    };

    ExportObfuscationType g_ExportObfuscation = ExportObfuscationType::None;
    int g_ROTValue = -1;
    bool g_bLegacyROT = false;
    bool g_bFunctionsResolved = false;
    bool g_bUnityWrappersInitialized = false;

    // Rotates ASCII letters forward by iValue, leaving other characters
    // untouched. This mirrors Unity/Obfuscators.hpp from the original
    // IL2CPP_Resolver base. The previous implementation never rotated the
    // symbol name at all, so the ROT branch could never resolve anything.
    std::string RotString(const char* pString, int iValue)
    {
        if (!pString)
            return std::string();

        std::string sRet;
        sRet.reserve(strlen(pString));
        for (size_t i = 0; pString[i] != '\0'; ++i)
        {
            const char c = pString[i];
            const bool bIsUppercase = c >= 'A' && c <= 'Z';
            const bool bIsLowercase = c >= 'a' && c <= 'z';
            if (!bIsUppercase && !bIsLowercase)
            {
                sRet += c;
                continue;
            }

            int iNewValue = static_cast<int>(c) + iValue;
            if (bIsUppercase)
            {
                const int iMaxValue = static_cast<int>('Z');
                while (iNewValue > iMaxValue)
                    iNewValue = static_cast<int>('A') + (iNewValue - iMaxValue - 1);
            }
            else
            {
                const int iMaxValue = static_cast<int>('z');
                while (iNewValue > iMaxValue)
                    iNewValue = static_cast<int>('a') + (iNewValue - iMaxValue - 1);
            }
            sRet += static_cast<char>(iNewValue);
        }
        return sRet;
    }

    // The historical IL2CPP_Resolver base (sneakyevil / Batchhh) contains an
    // off-by-one in the wrap-around ('Z' + 1 -> 'B' instead of 'A'). Some
    // obfuscators copied that behaviour, so during brute-force detection we
    // try both the standard Caesar rotation and the legacy variant.
    std::string RotStringLegacy(const char* pString, int iValue)
    {
        if (!pString)
            return std::string();

        std::string sRet;
        sRet.reserve(strlen(pString));
        for (size_t i = 0; pString[i] != '\0'; ++i)
        {
            const char c = pString[i];
            const bool bIsUppercase = c >= 'A' && c <= 'Z';
            const bool bIsLowercase = c >= 'a' && c <= 'z';
            if (!bIsUppercase && !bIsLowercase)
            {
                sRet += c;
                continue;
            }

            int iNewValue = static_cast<int>(c) + iValue;
            if (bIsUppercase)
            {
                const int iMaxValue = static_cast<int>('Z');
                while (iNewValue > iMaxValue)
                    iNewValue = static_cast<int>('A') + (iNewValue - iMaxValue);
            }
            else
            {
                const int iMaxValue = static_cast<int>('z');
                while (iNewValue > iMaxValue)
                    iNewValue = static_cast<int>('a') + (iNewValue - iMaxValue);
            }
            sRet += static_cast<char>(iNewValue);
        }
        return sRet;
    }

    std::string RotateForCurrentMode(const char* Name, int iValue)
    {
        return g_bLegacyROT ? RotStringLegacy(Name, iValue) : RotString(Name, iValue);
    }

    void* ResolveExportImpl(const char* Name)
    {
        if (!Name || !*Name)
            return nullptr;

        void* handle = Globals.GameBase ? Globals.GameBase : reinterpret_cast<void*>(RTLD_DEFAULT);

        if (g_ExportObfuscation == ExportObfuscationType::ROT)
        {
            if (g_ROTValue == -1) // Bruteforce detect
            {
                for (int i = 1; i < 26; ++i)
                {
                    for (int legacy = 0; legacy < 2; ++legacy)
                    {
                        g_bLegacyROT = (legacy == 1);
                        const std::string Rotated = RotateForCurrentMode(Name, i);
                        void* Symbol = dlsym(handle, Rotated.c_str());
                        if (Symbol)
                        {
                            g_ROTValue = i;
                            return Symbol;
                        }
                    }
                }
                g_bLegacyROT = false;
                return nullptr;
            }
            const std::string Rotated = RotateForCurrentMode(Name, g_ROTValue);
            return dlsym(handle, Rotated.c_str());
        }

        // Default / None
        return dlsym(handle, Name);
    }

    // Tries to open an already loaded image and check whether it exports the
    // il2cpp entry points (plain or ROT-obfuscated).
    bool ProbeImageForIl2Cpp(const char* Path, bool* bRot, int* pRotValue)
    {
        if (!Path || !*Path)
            return false;

        void* handle = dlopen(Path, RTLD_NOLOAD | RTLD_LAZY);
        if (!handle)
            handle = dlopen(Path, RTLD_LAZY);
        if (!handle)
            return false;

        if (dlsym(handle, IL2CPP_DOMAIN_GET_EXPORT) || dlsym(handle, IL2CPP_INIT_EXPORT))
        {
            if (bRot) *bRot = false;
            if (pRotValue) *pRotValue = -1;
            return true;
        }

        for (int rot = 1; rot < 26; ++rot)
        {
            for (int legacy = 0; legacy < 2; ++legacy)
            {
                const std::string Rotated = legacy ? RotStringLegacy(IL2CPP_INIT_EXPORT, rot)
                                                   : RotString(IL2CPP_INIT_EXPORT, rot);
                if (dlsym(handle, Rotated.c_str()))
                {
                    if (bRot) *bRot = true;
                    if (pRotValue) *pRotValue = rot;
                    g_bLegacyROT = (legacy == 1);
                    return true;
                }
            }
        }
        return false;
    }

    bool IsSystemImagePath(const char* Path)
    {
        if (!Path)
            return true;
        return strncmp(Path, "/usr/lib/", 9) == 0 ||
               strncmp(Path, "/System/Library/", 16) == 0 ||
               strncmp(Path, "/Developer/", 11) == 0;
    }

    // Locates the image that hosts the IL2CPP runtime. Handles:
    //   * UnityFramework.framework (Unity 2019.3+ iOS layout)
    //   * older builds that link IL2CPP into the main executable
    //   * plain and ROT-obfuscated exports
    bool AutoDetectModule(IMemoryUtils::DyldInfo& Out)
    {
        // Fast path: the process already exports the il2cpp entry points.
        for (const char* candidate : { IL2CPP_DOMAIN_GET_EXPORT, IL2CPP_INIT_EXPORT })
        {
            void* sym = dlsym(RTLD_DEFAULT, candidate);
            if (!sym)
                continue;

            Dl_info info{};
            if (dladdr(sym, &info) && info.dli_fname)
            {
                IMemoryUtils::DyldInfo found = IMemoryUtils::GetDyldInfo(info.dli_fname);
                if (found.Header)
                {
                    Out = found;
                    return true;
                }
            }
        }

        // Prefer UnityFramework, then scan every non-system image.
        for (int pass = 0; pass < 2; ++pass)
        {
            const uint32_t count = _dyld_image_count();
            for (uint32_t i = 0; i < count; ++i)
            {
                const char* name = _dyld_get_image_name(i);
                if (!name || IsSystemImagePath(name))
                    continue;

                const bool isUnityFramework = strstr(name, "UnityFramework") != nullptr;
                if (pass == 0 && !isUnityFramework)
                    continue;
                if (pass == 1 && isUnityFramework)
                    continue;

                bool bRot = false;
                int rotValue = -1;
                if (!ProbeImageForIl2Cpp(name, &bRot, &rotValue))
                    continue;

                IMemoryUtils::DyldInfo found = IMemoryUtils::GetDyldInfo(name);
                if (!found.Header)
                    continue;

                Out = found;
                if (bRot)
                {
                    g_ExportObfuscation = ExportObfuscationType::ROT;
                    g_ROTValue = rotValue;
                }
                return true;
            }
        }
        return false;
    }

    // Shared tail of Init(): waits for il2cpp_init, attaches the caller thread,
    // initializes the Unity wrappers once and optionally auto-dumps.
    bool FinishInit(bool DebugMode)
    {
        if (Functions.DomainGet)
        {
            void* domain = Functions.DomainGet();
            if (!domain)
            {
                // Expected while the app is still starting up; callers such as
                // Loader.mm retry until il2cpp_init has completed.
                LOG_DEBUG("IL2CPP domain is not initialized yet; retry Init() after il2cpp_init.");
                return false;
            }
            if (Functions.ThreadAttach)
                Functions.ThreadAttach(domain);
        }

        if (!g_bUnityWrappersInitialized)
        {
            g_bUnityWrappersInitialized = true;
            LOG_INFO("Exports resolved successfully. Initializing Unity Wrappers...");
            Camera::Initialize();
            UnityComponent::Initialize();
            GameObject::Initialize();
            Object::Initialize();
            Transform::Initialize();
        }

        LOG_INFO("Il2CppResolver Initialization Complete.");

        const char* autoDump = getenv("IL2CPP_SDK_AUTODUMP");
        if (autoDump && *autoDump && strcmp(autoDump, "0") != 0)
        {
            const char* outDir = getenv("IL2CPP_SDK_DUMP_DIR");
            Il2CppResolver::DumpSDK(outDir);
        }
        return true;
    }
}

// Public: used by the SDK dumper to resolve additional (optional) il2cpp_*
// exports with the same obfuscation handling.
void* Il2CppResolver::ResolveExport(const char* Name)
{
    return ResolveExportImpl(Name);
}

bool Il2CppResolver::Init(const char *dir, bool DebugMode)
{
    Globals.bDebugMode = DebugMode;

    // Fast retry path: exports are already resolved and the module is mapped.
    // Only wait for il2cpp_init (domain != nullptr) and attach the thread.
    // Avoids repeating 25+ dlsym lookups every 500 ms while the game starts;
    // this matters under PlayCover where dlsym on a huge UnityFramework is slow.
    if (g_bFunctionsResolved && Globals.GameBase && UnityFramework.Header)
        return FinishInit(DebugMode);

    g_bFunctionsResolved = false;
    Globals.GameBase = nullptr;
    Globals.ModuleBase = 0;
    g_ExportObfuscation = ExportObfuscationType::None;
    g_ROTValue = -1;
    g_bLegacyROT = false;

    const bool bAutoDetect = (!dir || !*dir || strcmp(dir, "auto") == 0);
    if (bAutoDetect)
    {
        UnityFramework = IMemoryUtils::DyldInfo();
        if (!AutoDetectModule(UnityFramework))
        {
            LOG_ERROR("Failed to locate an image exporting il2cpp_* symbols.");
            return false;
        }
        LOG_INFO("Auto-detected IL2CPP module: %{public}s", UnityFramework.Path ? UnityFramework.Path : "?");
    }
    else
    {
        UnityFramework = IMemoryUtils::GetDyldInfo(dir);
        if (UnityFramework.Header)
        {
            LOG_INFO("Found module via Dyld iteration: %{public}s", UnityFramework.Path);
        }
        else
        {
            LOG_FAULT("Module %s not found via Dyld iteration. Attempting direct dlopen...", dir);
            UnityFramework = IMemoryUtils::DyldInfo();
        }
    }

    LOG_INFO("Initializing Il2CppResolver with DebugMode: %{public}d", DebugMode);

    if (UnityFramework.Header)
    {
        Globals.ModuleBase = reinterpret_cast<uintptr_t>(UnityFramework.Header);
        // Use the actual image path; dlopen("UnityFramework") alone only works
        // if the loader search paths happen to contain it.
        Globals.GameBase = dlopen(UnityFramework.Path, RTLD_NOLOAD | RTLD_LAZY);
        if (!Globals.GameBase)
            Globals.GameBase = dlopen(UnityFramework.Path, RTLD_LAZY);
        if (!Globals.GameBase)
        {
            // Main-executable IL2CPP builds cannot be dlopen()ed by path, but
            // their exported symbols are reachable through RTLD_DEFAULT.
            Globals.GameBase = reinterpret_cast<void*>(RTLD_DEFAULT);
            LOG_INFO("dlopen by path failed; using RTLD_DEFAULT for export lookup.");
        }
    }
    else
    {
        Globals.GameBase = dlopen(dir, RTLD_LAZY);
    }

    if (!Globals.GameBase)
    {
        LOG_ERROR("Failed to dlopen module: %{public}s", dir ? dir : "(auto)");
        return false;
    }

    LOG_INFO("Module loaded at: %{public}p", Globals.GameBase);
    if (!UnityFramework.Header)
    {
        // Last resort for explicit names: locate the image by the handle path.
        // dladdr() expects an address inside the image, not a dlopen handle, so
        // resolve a known export first and use that address.
        void* Probe = nullptr;
        if (Globals.GameBase)
        {
            Probe = dlsym(Globals.GameBase, IL2CPP_DOMAIN_GET_EXPORT);
            if (!Probe)
                Probe = dlsym(Globals.GameBase, IL2CPP_INIT_EXPORT);
        }
        Dl_info info{};
        if (Probe && dladdr(Probe, &info) && info.dli_fname)
        {
            IMemoryUtils::DyldInfo found = IMemoryUtils::GetDyldInfo(info.dli_fname);
            if (found.Header)
                UnityFramework = found;
        }
    }

    bool bInitResolved = false;
    LOG_INFO("Resolving exports for binary: %{public}s", dir ? dir : "(auto)");

    for (int i = 0; i < (int)ExportObfuscationType::MAX; ++i)
    {
        g_ExportObfuscation = static_cast<ExportObfuscationType>(i);
        g_ROTValue = -1;
        g_bLegacyROT = false;
        if (ResolveExportImpl(IL2CPP_INIT_EXPORT))
        {
            bInitResolved = true;
            LOG_INFO("Export obfuscation resolved. Type index: %{public}d", i);
            break;
        }
    }

    if (!bInitResolved)
    {
        LOG_ERROR("Failed to resolve %s. Obfuscation check failed.", IL2CPP_INIT_EXPORT);
        return false;
    }

    struct ExportEntry { const char* Name; void** FuncPtr; };
    const std::array<ExportEntry, 25> Exports = {{
        { IL2CPP_CLASS_FROM_NAME_EXPORT,             (void**)&Functions.ClassFromName },
        { IL2CPP_CLASS_IS_SUBCLASS_OF_EXPORT,        (void**)&Functions.ClassIsSubclassOf },
        { IL2CPP_CLASS_GET_FIELDS,                   (void**)&Functions.ClassGetFields },
        { IL2CPP_CLASS_GET_FIELD_FROM_NAME_EXPORT,   (void**)&Functions.ClassGetFieldFromName },
        { IL2CPP_CLASS_GET_METHODS,                  (void**)&Functions.ClassGetMethods },
        { IL2CPP_CLASS_GET_METHOD_FROM_NAME_EXPORT,  (void**)&Functions.ClassGetMethodFromName },
        { IL2CPP_CLASS_GET_PROPERTY_FROM_NAME_EXPORT,(void**)&Functions.ClassGetPropertyFromName },
        { IL2CPP_CLASS_GET_TYPE_EXPORT,              (void**)&Functions.ClassGetType },
        { IL2CPP_DOMAIN_GET_EXPORT,                  (void**)&Functions.DomainGet },
        { IL2CPP_DOMAIN_GET_ASSEMBLIES_EXPORT,       (void**)&Functions.DomainGetAssemblies },
        { IL2CPP_IMAGE_GET_CLASS_EXPORT,             (void**)&Functions.ImageGetClass },
        { IL2CPP_IMAGE_GET_CLASS_COUNT_EXPORT,       (void**)&Functions.ImageGetClassCount },
        { IL2CPP_RESOLVE_FUNC_EXPORT,                (void**)&Functions.ResolveFunction },
        { IL2CPP_STRING_NEW_EXPORT,                  (void**)&Functions.StringNew },
        { IL2CPP_THREAD_ATTACH_EXPORT,               (void**)&Functions.ThreadAttach },
        { IL2CPP_THREAD_DETACH_EXPORT,               (void**)&Functions.ThreadDetach },
        { IL2CPP_TYPE_GET_OBJECT_EXPORT,             (void**)&Functions.TypeGetObject },
        { IL2CPP_OBJECT_NEW,                         (void**)&Functions.ObjectNew },
        { IL2CPP_METHOD_GET_PARAM_NAME,              (void**)&Functions.MethodGetParamName },
        { IL2CPP_METHOD_GET_PARAM,                   (void**)&Functions.MethodGetParam },
        { IL2CPP_CLASS_FROM_IL2CPP_TYPE,             (void**)&Functions.ClassFromIl2cppType },
        { IL2CPP_FIELD_STATIC_GET_VALUE,             (void**)&Functions.FieldStaticGetValue },
        { IL2CPP_FIELD_STATIC_SET_VALUE,             (void**)&Functions.FieldStaticSetValue },
        { IL2CPP_ASSEMBLY_GET_IMAGE,                 (void**)&Functions.AssembliesGetImage },
        { IL2CPP_IMAGE_GET_NAME,                     (void**)&Functions.ImageGetName }
    }};

    for (const auto& Entry : Exports)
    {
        LOG_DEBUG("Resolving export: %{public}s", Entry.Name);
        void* Addr = ResolveExportImpl(Entry.Name);
        if (!Addr) {
            LOG_ERROR("Failed to resolve export: %{public}s", Entry.Name);
            return false;
        }
        *Entry.FuncPtr = Addr;
        LOG_DEBUG("Resolved %{public}s -> %{public}p", Entry.Name, Addr);
    }

    // Exports are cached from here on; later Init() calls take the fast path.
    g_bFunctionsResolved = true;
    return FinishInit(DebugMode);
}

bool Il2CppResolver::DumpSDK(const char* outputDir)
{
    SdkDump::Options opts;
    if (outputDir && *outputDir)
        opts.outputDir = outputDir;

    SdkDump::Stats stats{};
    const bool ok = SdkDump::Run(opts, &stats);

    char summary[512];
    snprintf(summary, sizeof(summary),
             "SDK dump %s: images=%zu classes=%zu fields=%zu methods=%zu properties=%zu events=%zu "
             "scriptMethods=%zu typeInfos=%zu errors=%zu output=%s",
             ok ? "OK" : "FAILED",
             stats.images, stats.classes, stats.fields, stats.methods,
             stats.properties, stats.events, stats.scriptMethods,
             stats.typeInfos, stats.errors, opts.outputDir.c_str());
    if (ok)
        LOG_INFO("%{public}s", summary);
    else
        LOG_ERROR("%{public}s", summary);
    return ok;
}

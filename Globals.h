//
//  Globals.h
//  Asura
//
//  Created by Eux on 1/21/26.
//

#ifndef ASURA_GLOBALS_H
#define ASURA_GLOBALS_H

#include "Utils/Memory.h"

// Forward Declarations
struct Il2CppAssembly;
struct Il2CppClass;
struct Il2CppObject;
struct Il2CppType;
struct Il2CppFieldInfo;
struct Il2CppMethodInfo;
struct Il2CppPropertyInfo;
struct Il2CppString;

// NOTE: `inline` is required here. A `static` variable in a header gives every
// translation unit its own copy; Resolver.mm assigned its copy while the other
// TUs kept a default-constructed (Header == nullptr) copy, which broke
// GetMethodPointerRVA() and the TypeInfo scanner outside Resolver.mm.
inline IMemoryUtils::DyldInfo UnityFramework;
struct Globals_t
{
    void* GameBase = nullptr;
    bool bDebugMode = false;
    uintptr_t ModuleBase = 0; // runtime address of the IL2CPP image header (RVA base)
};

struct Functions_t
{
    // IL2CPP Exported Function Pointers
    Il2CppClass* (*ClassFromName)(void*, const char*, const char*) = nullptr;
    bool (*ClassIsSubclassOf)(void*, void*, bool) = nullptr;
    
    Il2CppFieldInfo* (*ClassGetFields)(void*, void**) = nullptr;
    Il2CppFieldInfo* (*ClassGetFieldFromName)(void*, const char*) = nullptr;
    
    Il2CppMethodInfo* (*ClassGetMethods)(void*, void**) = nullptr;
    Il2CppMethodInfo* (*ClassGetMethodFromName)(void*, const char*, int) = nullptr;

    Il2CppPropertyInfo* (*ClassGetPropertyFromName)(void*, const char*) = nullptr;
    
    Il2CppType* (*ClassGetType)(void*) = nullptr;

    Il2CppAssembly** (*DomainGetAssemblies)(void*, size_t*) = nullptr;
    void* (*DomainGet)() = nullptr;

    void* (*AssembliesGetImage)(Il2CppAssembly*) = nullptr;
    const char* (*ImageGetName)(void*) = nullptr;

//    void* Free = nullptr; // unused

    Il2CppClass* (*ImageGetClass)(void*, size_t) = nullptr;
    size_t (*ImageGetClassCount)(void*) = nullptr;

    void* (*ResolveFunction)(const char*) = nullptr;

    Il2CppString* (*StringNew)(const char*) = nullptr;

    void* (*ThreadAttach)(void*) = nullptr;
    void (*ThreadDetach)(void*) = nullptr;

    Il2CppObject* (*TypeGetObject)(void*) = nullptr;
    Il2CppObject* (*ObjectNew)(void*) = nullptr;
    const char* (*MethodGetParamName)(void*, uint32_t) = nullptr;
    Il2CppType* (*MethodGetParam)(void*, uint32_t) = nullptr;
    Il2CppClass* (*ClassFromIl2cppType)(void*) = nullptr;

    void (*FieldStaticGetValue)(Il2CppFieldInfo*, void*) = nullptr;
    void (*FieldStaticSetValue)(Il2CppFieldInfo*, void*) = nullptr;
};

inline Globals_t Globals;
inline Functions_t Functions;

// Defined in Resolver.mm. Resolves an `il2cpp_*` symbol using the export
// obfuscation mode detected by Il2CppResolver::Init (plain or ROT-n).
namespace Il2CppResolver
{
    void* ResolveExport(const char* Name);
}

#endif // ASURA_GLOBALS_H

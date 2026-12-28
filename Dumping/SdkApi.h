//
//  SdkApi.h
//  Asura
//
//  Additional il2cpp_* exports used by the full SDK dumper.
//
//  The dumper deliberately goes through the exported C API instead of reading
//  Il2CppClass / Il2CppMethodInfo / Il2CppType fields directly: their layout
//  changed between Unity 2018.3, 2019+, 2022.2+ and Unity 6, while the
//  exported accessors have stayed stable.
//

#pragma once

#include <cstddef>
#include <cstdint>

struct SdkApi_t
{
    // domain / assembly / image
    void* (*DomainGet)() = nullptr;
    void** (*DomainGetAssemblies)(void*, size_t*) = nullptr;
    void* (*AssemblyGetImage)(void*) = nullptr;
    const char* (*ImageGetName)(void*) = nullptr;
    size_t (*ImageGetClassCount)(void*) = nullptr;
    void* (*ImageGetClass)(void*, size_t) = nullptr;
    void (*ClassForEach)(void (*)(void*, void*), void*) = nullptr;

    // class
    const char* (*ClassGetName)(void*) = nullptr;
    const char* (*ClassGetNamespace)(void*) = nullptr;
    int (*ClassGetFlags)(void*) = nullptr;
    void* (*ClassGetParent)(void*) = nullptr;
    void* (*ClassGetDeclaringType)(void*) = nullptr;
    void* (*ClassGetInterfaces)(void*, void**) = nullptr;
    void* (*ClassGetFields)(void*, void**) = nullptr;
    void* (*ClassGetMethods)(void*, void**) = nullptr;
    void* (*ClassGetProperties)(void*, void**) = nullptr;
    void* (*ClassGetEvents)(void*, void**) = nullptr;
    void* (*ClassGetNestedTypes)(void*, void**) = nullptr;
    bool (*ClassIsEnum)(void*) = nullptr;
    bool (*ClassIsValueType)(void*) = nullptr;
    bool (*ClassIsInterface)(void*) = nullptr;
    const void* (*ClassEnumBaseType)(void*) = nullptr;
    void* (*ClassFromType)(const void*) = nullptr;
    void* (*ClassGetType)(void*) = nullptr;
    void* (*ClassGetImage)(void*) = nullptr;
    int32_t (*ClassInstanceSize)(void*) = nullptr;
    int32_t (*ClassValueSize)(void*, uint32_t*) = nullptr;
    uint32_t (*ClassGetTypeToken)(void*) = nullptr;

    // field
    const char* (*FieldGetName)(void*) = nullptr;
    const void* (*FieldGetType)(void*) = nullptr;
    int (*FieldGetFlags)(void*) = nullptr;
    size_t (*FieldGetOffset)(void*) = nullptr;
    void (*FieldStaticGetValue)(void*, void*) = nullptr;

    // method
    const char* (*MethodGetName)(const void*) = nullptr;
    uint32_t (*MethodGetFlags)(const void*, uint32_t*) = nullptr;
    uint32_t (*MethodGetParamCount)(const void*) = nullptr;
    const void* (*MethodGetParam)(const void*, uint32_t) = nullptr;
    const char* (*MethodGetParamName)(const void*, uint32_t) = nullptr;
    const void* (*MethodGetReturnType)(const void*) = nullptr;
    uint32_t (*MethodGetToken)(const void*) = nullptr;

    // property
    const char* (*PropertyGetName)(void*) = nullptr;
    void* (*PropertyGetGetMethod)(void*) = nullptr;
    void* (*PropertyGetSetMethod)(void*) = nullptr;

    // event
    const char* (*EventGetName)(void*) = nullptr;
    void* (*EventGetAddMethod)(void*) = nullptr;
    void* (*EventGetRemoveMethod)(void*) = nullptr;
    void* (*EventGetRaiseMethod)(void*) = nullptr;

    // type helpers
    char* (*TypeGetName)(const void*) = nullptr;
    bool (*TypeIsByref)(const void*) = nullptr;
    uint32_t (*TypeGetAttrs)(const void*) = nullptr;

    // strings
    int32_t (*StringLength)(void*) = nullptr;
    uint16_t* (*StringChars)(void*) = nullptr;

    // runtime / memory
    void (*Free)(void*) = nullptr;
    void* (*ThreadAttach)(void*) = nullptr;
    void (*ThreadDetach)(void*) = nullptr;
    bool (*IsVmThread)(void*) = nullptr;
    bool (*IsDebuggerAttached)() = nullptr;
};

// Global table defined in Dumping/DumpSDK.mm. Populated by SdkDump::ResolveApi()
// from the loaded IL2CPP image, or directly by unit tests.
extern SdkApi_t SdkApi;

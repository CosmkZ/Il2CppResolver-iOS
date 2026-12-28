#import <Foundation/Foundation.h>
#include "Globals.h"
#include "Utils/Memory.h"
#include "Dumping/SdkApi.h"
#include "StaticClasses.h"
#include "out/StaticClasses.h"
#include <cstdio>
#include <cstring>

extern "C" void MockIl2Cpp_Init();
extern "C" void* Mock_FindClass(const char* ns, const char* name);

namespace Il2CppResolver
{
    void* ResolveExport(const char* name)
    {
        if (name && strcmp(name, "il2cpp_class_get_declaring_type") == 0)
            return reinterpret_cast<void*>(SdkApi.ClassGetDeclaringType);
        if (name && strcmp(name, "il2cpp_class_get_name") == 0)
            return reinterpret_cast<void*>(SdkApi.ClassGetName);
        if (name && strcmp(name, "il2cpp_class_get_namespace") == 0)
            return reinterpret_cast<void*>(SdkApi.ClassGetNamespace);
        return nullptr;
    }
}

int main()
{
    @autoreleasepool
    {
        MockIl2Cpp_Init();
        UnityFramework = IMemoryUtils::GetDyldInfo(_dyld_get_image_name(0));
        if (!UnityFramework.Header) return 2;

        Functions.DomainGet = reinterpret_cast<void* (*)()>(SdkApi.DomainGet);
        Functions.DomainGetAssemblies = reinterpret_cast<Il2CppAssembly** (*)(void*, size_t*)>(SdkApi.DomainGetAssemblies);
        Functions.AssembliesGetImage = reinterpret_cast<void* (*)(Il2CppAssembly*)>(SdkApi.AssemblyGetImage);
        Functions.ImageGetName = reinterpret_cast<const char* (*)(void*)>(SdkApi.ImageGetName);
        Functions.ImageGetClassCount = reinterpret_cast<size_t (*)(void*)>(SdkApi.ImageGetClassCount);
        Functions.ImageGetClass = reinterpret_cast<Il2CppClass* (*)(void*, size_t)>(SdkApi.ImageGetClass);
        Functions.ClassFromName = nullptr;

        Il2CppClass* pPlayer = StaticClasses::MyGame_Player();
        Il2CppClass* pInner = StaticClasses::MyGame_Outer_Inner();
        Il2CppClass* pBox = StaticClasses::MyGame_Box_1();
        Il2CppClass* pList = StaticClasses::System_Collections_Generic_List_1();
        Il2CppClass* pMono = StaticClasses::UnityEngine_MonoBehaviour();
        Il2CppClass* pMissing = GetCachedClass<"", "NoSuch", "Class">(); // must be nullptr, no crash

        const bool lookupsOk =
            pPlayer == Mock_FindClass("MyGame", "Player") &&
            pInner == Mock_FindClass("MyGame", "Inner") &&
            pBox == Mock_FindClass("MyGame", "Box`1") &&
            pList == Mock_FindClass("System.Collections.Generic", "List`1") &&
            pMono == Mock_FindClass("UnityEngine", "MonoBehaviour") &&
            pMissing == nullptr;
        printf("StaticLookups ok=%d Player=%p Inner=%p Box=%p List=%p Mono=%p Missing=%p\n",
               lookupsOk ? 1 : 0, (void*)pPlayer, (void*)pInner, (void*)pBox, (void*)pList, (void*)pMono, (void*)pMissing);
        return lookupsOk ? 0 : 1;
    }
}

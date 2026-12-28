//
//  Resolver.h
//  Asura
//
//  Created by Eux on 1/21/26.
//

#pragma once
#include "Globals.h"

// Utils
#include "Utils/Helper.h"
#include "Utils/Speck.h"
#include "Utils/Memory.h"
#include "Dumping/Helpers.h"
#include "Dumping/DumpSDK.h"
#include "Dumping/DumpTypeInfo.h"
#include "Dumping/DumpUnityClass.h"

// Math
#include "Math/Vector2.h"
#include "Math/Vector3.h"
#include "Math/Quaternion.h"
#include "Math/Math.hpp"
#include "Math/Engine.h"

// Data
#include "Data/Il2Cpp.h"
#include "Data/Il2CppString.h"
#include "Data/Il2CppArray.h"
#include "Data/Il2CppDictionary.h"

// Unity Wrappers
#include "Unity/Object.h"
#include "Unity/GameObject.h"
#include "Unity/Component.h"
#include "Unity/Transform.h"
#include "Unity/Camera.h"

#include "Runtime/Domain.h"
#include "Runtime/Image.h"
#include "Runtime/Class.h"

#include "StaticClasses.h"
namespace Il2CppResolver
{
    // Call This
    //   dir: "UnityFramework" (default), a module name/path, or "auto" to
    //        detect the image exporting the il2cpp_* symbols.
    //   Returns false while the IL2CPP runtime is not initialized yet; callers
    //   may retry (Loader.mm does). Attaches the calling thread on success.
    bool Init(const char *dir = "UnityFramework", bool m_DebugMode = true);

    // Full SDK dump (dump.cs, Assembly/*.cs, script.json, il2cpp.h,
    // StaticClasses.h, TypeInfos.h, ida_py3.py, stringliteral.json, dump.log).
    //   outputDir: empty → $IL2CPP_SDK_DUMP_DIR or <Documents>/Il2CppSDK.
    // Call after Init() succeeded.
    bool DumpSDK(const char* outputDir = nullptr);
}

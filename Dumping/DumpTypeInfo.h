//
//  DumpTypeInfo.h
//  Asura
//
//  Created by Euclid Jan Guillermo on 2/5/26.
//
//  Legacy entry point kept for compatibility. The actual implementation lives
//  in Dumping/DumpSDK.mm: it enumerates classes through the il2cpp_* API and
//  matches the authoritative Il2CppClass* pointers against __DATA slots in
//  chunks, instead of guessing classes from arbitrary data pointers.
//

#pragma once

#include "DumpSDK.h"
#include "Helpers.h"

// Writes $HOME/Documents/TypeInfos.h (same default location as before).
static inline void DumpTypeInfos()
{
    SdkDump::DumpTypeInfos();
}

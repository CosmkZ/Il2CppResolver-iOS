//
//  DumpUnityClass.h
//  Asura
//
//  Created by Euclid Jan Guillermo on 2/5/26.
//
//  Legacy entry point kept for compatibility. The generated header is now
//  produced by Dumping/DumpSDK.mm from the runtime class list; the old
//  hand-written generator is gone.
//

#pragma once

#include "DumpSDK.h"
#include "Helpers.h"

// Writes $HOME/Documents/StaticClasses.h (same default location as before).
static inline void DumpUnityClasses()
{
    SdkDump::DumpStaticClasses();
}

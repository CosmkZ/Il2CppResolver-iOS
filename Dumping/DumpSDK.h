//
//  DumpSDK.h
//  Asura
//
//  Full runtime SDK dumper built on the exported il2cpp_* C API.
//
//  Output (default: $HOME/Documents/Il2CppSDK):
//    dump.cs              all classes / fields / properties / events / methods (RVA)
//    Assembly/<image>.cs  per-assembly split of dump.cs
//    script.json          Il2CppDumper-compatible method RVA map for IDA/Ghidra
//    il2cpp.h             runtime structs + per-class field layouts (offsets from runtime)
//    ida_py3.py           IDA importer for script.json / il2cpp.h
//    stringliteral.json   empty array (runtime API does not expose literal table)
//    StaticClasses.h      generated class getters (works with Resolver.h)
//    TypeInfos.h          generated <Class>_TypeInfo RVA constants (scanned from __DATA)
//    dump.log             per-run log + stats
//

#pragma once

#include <cstddef>
#include <string>

namespace SdkDump
{
    struct Options
    {
        // Empty → $IL2CPP_SDK_DUMP_DIR or <Documents>/Il2CppSDK.
        std::string outputDir;

        bool writeDumpCs = true;
        bool writePerAssembly = true;
        bool writeScriptJson = true;
        bool writeIl2CppHeader = true;
        bool writeStringLiteralJson = true;
        bool writeIdaScript = true;
        bool writeStaticClasses = true;
        bool writeTypeInfos = true;
    };

    struct Stats
    {
        size_t images = 0;
        size_t classes = 0;
        size_t fields = 0;
        size_t methods = 0;
        size_t properties = 0;
        size_t events = 0;
        size_t scriptMethods = 0;
        size_t typeInfos = 0;
        size_t staticClasses = 0;
        size_t errors = 0;
    };

    // <Documents>/Il2CppSDK (iOS app sandbox: visible in Filza).
    std::string DefaultOutputDir();

    // Resolves every export required by the dumper through
    // Il2CppResolver::ResolveExport(). Called automatically by Run().
    bool ResolveApi();

    // Full SDK dump. Returns false only when the runtime/API is unavailable
    // and nothing could be written; per-class failures are logged and counted
    // in Stats::errors.
    bool Run(const Options& options, Stats* statsOut = nullptr);

    // Standalone generators used by the legacy DumpTypeInfos() /
    // DumpUnityClasses() entry points and by Run().
    // outputFile empty → <Documents>/TypeInfos.h or <Documents>/StaticClasses.h.
    bool DumpTypeInfos(const std::string& outputFile = "");
    bool DumpStaticClasses(const std::string& outputFile = "");
}

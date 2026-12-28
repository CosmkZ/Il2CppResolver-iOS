//
//  DumpSDK.mm
//  Asura
//
//  Full runtime SDK dumper.
//
//  Design notes (why this replaces the old DumpTypeInfo.h / DumpUnityClass.h):
//    * Everything is read through the exported il2cpp_* C API. The previous
//      generators scraped __DATA for Il2CppClass* pointers and guessed names,
//      which missed every class not referenced from data and could not dump
//      fields, methods, RVAs or properties at all.
//    * No Il2CppClass / Il2CppMethodInfo / Il2CppType field offsets are read
//      directly (except MethodInfo::methodPointer, which is the first field in
//      every il2cpp version), so the same binary works on Unity 2018.3 → 6.
//    * Type names come from class_from_type + class_get_name/namespace.
//      il2cpp_type_get_name is NOT used: it crashed a real Unity 2022 game
//      under PlayCover (heap corruption); see TypeResolver::NameOf.
//    * The TypeInfo scanner still matches Il2CppClass* slots in __DATA
//      sections, but does so against the authoritative class list obtained
//      from the runtime and reads memory in chunks (the old per-pointer
//      vm_read_overwrite loop issued one syscall per 8-byte slot).
//

#include "DumpSDK.h"
#include "SdkApi.h"
#include "Il2CppConstants.h"
#include "Helpers.h"
#include "../Globals.h"
#include "../Utils/Memory.h"
#include "../Utils/Logger.hpp"

#include <mach/mach.h>
#include <mach-o/loader.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cinttypes>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <fstream>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

SdkApi_t SdkApi;

namespace
{
    // ---------------------------------------------------------------------
    // Logging
    // ---------------------------------------------------------------------

    std::ofstream g_LogFile;
    std::string g_LogPath;

    void LogToFile(const char* Level, const char* Message)
    {
        if (g_LogFile.is_open())
        {
            g_LogFile << "[" << Level << "] " << Message << "\n";
            g_LogFile.flush();
        }
    }

    void LogV(const char* Level, bool bAlsoOsLog, const char* Fmt, va_list Args)
    {
        char Buffer[2048];
        vsnprintf(Buffer, sizeof(Buffer), Fmt, Args);
        LogToFile(Level, Buffer);
        if (bAlsoOsLog)
        {
            if (strcmp(Level, "ERROR") == 0)
                LOG_ERROR("%{public}s", Buffer);
            else
                LOG_INFO("%{public}s", Buffer);
        }
    }

    void LogInfo(const char* Fmt, ...)
    {
        va_list Args;
        va_start(Args, Fmt);
        LogV("INFO", true, Fmt, Args);
        va_end(Args);
    }

    void LogError(const char* Fmt, ...)
    {
        va_list Args;
        va_start(Args, Fmt);
        LogV("ERROR", true, Fmt, Args);
        va_end(Args);
    }

    // ---------------------------------------------------------------------
    // Small string helpers
    // ---------------------------------------------------------------------

    std::string SafeCStr(const char* Str, const char* Fallback = "")
    {
        return (Str && Str[0] != '\0') ? std::string(Str) : std::string(Fallback);
    }

    std::string Hex(uint64_t Value)
    {
        char Buf[32];
        snprintf(Buf, sizeof(Buf), "%" PRIx64, Value);
        return std::string(Buf);
    }

    std::string Hex0x(uint64_t Value)
    {
        return "0x" + Hex(Value);
    }

    std::string Join(const std::vector<std::string>& Parts, const char* Separator)
    {
        std::string Out;
        for (size_t i = 0; i < Parts.size(); ++i)
        {
            if (i)
                Out += Separator;
            Out += Parts[i];
        }
        return Out;
    }

    bool IsIdentifierChar(char c)
    {
        return std::isalnum(static_cast<unsigned char>(c)) || c == '_' || c == '.';
    }

    // C/C++ identifier for script signatures / generated headers.
    std::string FixCName(const std::string& Name)
    {
        static const char* const kKeywords[] = {
            "auto", "break", "case", "char", "const", "continue", "default", "do",
            "double", "else", "enum", "extern", "float", "for", "goto", "if",
            "inline", "int", "long", "register", "restrict", "return", "short",
            "signed", "sizeof", "static", "struct", "switch", "typedef", "union",
            "unsigned", "void", "volatile", "while", "bool", "class", "delete",
            "new", "namespace", "operator", "private", "protected", "public",
            "template", "this", "true", "false", "virtual", "using", "friend",
            "mutable", "explicit", "export", "throw", "try", "catch", "wchar_t"
        };

        std::string Out;
        Out.reserve(Name.size() + 1);
        for (unsigned char c : Name)
        {
            if (std::isalnum(c) || c == '_')
                Out += static_cast<char>(c);
            else
                Out += '_';
        }
        if (Out.empty())
            Out = "_";
        if (std::isdigit(static_cast<unsigned char>(Out[0])))
            Out.insert(Out.begin(), '_');
        for (const char* kw : kKeywords)
        {
            if (Out == kw)
            {
                Out.insert(Out.begin(), '_');
                break;
            }
        }
        return Out;
    }

    std::string EscapeCsString(const std::string& Input)
    {
        std::string Out;
        Out.reserve(Input.size() + 8);
        for (unsigned char c : Input)
        {
            switch (c)
            {
                case '\\': Out += "\\\\"; break;
                case '"': Out += "\\\""; break;
                case '\n': Out += "\\n"; break;
                case '\r': Out += "\\r"; break;
                case '\t': Out += "\\t"; break;
                case '\0': Out += "\\0"; break;
                default:
                    if (c < 0x20)
                    {
                        char Buf[8];
                        snprintf(Buf, sizeof(Buf), "\\u%04x", static_cast<unsigned int>(c));
                        Out += Buf;
                    }
                    else
                    {
                        Out += static_cast<char>(c);
                    }
                    break;
            }
        }
        return Out;
    }

    std::string EscapeJsonString(const std::string& Input)
    {
        std::string Out;
        Out.reserve(Input.size() + 8);
        for (unsigned char c : Input)
        {
            switch (c)
            {
                case '"': Out += "\\\""; break;
                case '\\': Out += "\\\\"; break;
                case '\b': Out += "\\b"; break;
                case '\f': Out += "\\f"; break;
                case '\n': Out += "\\n"; break;
                case '\r': Out += "\\r"; break;
                case '\t': Out += "\\t"; break;
                default:
                    if (c < 0x20)
                    {
                        char Buf[8];
                        snprintf(Buf, sizeof(Buf), "\\u%04x", static_cast<unsigned int>(c));
                        Out += Buf;
                    }
                    else
                    {
                        Out += static_cast<char>(c);
                    }
                    break;
            }
        }
        return Out;
    }

    // Replaces a whole-token occurrence of `From` with `To`. Token boundaries
    // exclude identifier characters, dots and backticks so that
    // "System.Int32[]" / "List<System.Int32>" are matched while
    // "MyGame.System.Int32Thing" is not.
    void ReplaceTypeToken(std::string& Str, const std::string& From, const std::string& To)
    {
        size_t Pos = 0;
        while ((Pos = Str.find(From, Pos)) != std::string::npos)
        {
            const size_t End = Pos + From.size();
            const bool bStartOk = (Pos == 0) || !IsIdentifierChar(Str[Pos - 1]);
            const bool bEndOk = (End >= Str.size()) || !IsIdentifierChar(Str[End]);
            if (bStartOk && bEndOk)
            {
                Str.replace(Pos, From.size(), To);
                Pos += To.size();
            }
            else
            {
                Pos = End;
            }
        }
    }

    std::string ExpandGenericArity(const std::string& Raw)
    {
        if (Raw.find('<') != std::string::npos)
            return Raw;

        const size_t Backtick = Raw.rfind('`');
        if (Backtick == std::string::npos || Backtick + 1 >= Raw.size())
            return Raw;

        const char* Digits = Raw.c_str() + Backtick + 1;
        char* EndPtr = nullptr;
        const long Arity = strtol(Digits, &EndPtr, 10);
        if (!EndPtr || *EndPtr != '\0' || Arity <= 0 || Arity > 16)
            return Raw;

        std::string Out = Raw.substr(0, Backtick) + "<";
        for (long i = 0; i < Arity; ++i)
        {
            if (i)
                Out += ", ";
            Out += "T" + std::to_string(i);
        }
        Out += ">";
        return Out;
    }

    std::string NormalizeTypeName(const std::string& Raw)
    {
        static const struct { const char* From; const char* To; } kSystemMap[] = {
            { "System.Void", "void" }, { "System.Boolean", "bool" },
            { "System.Char", "char" }, { "System.SByte", "sbyte" },
            { "System.Byte", "byte" }, { "System.Int16", "short" },
            { "System.UInt16", "ushort" }, { "System.Int32", "int" },
            { "System.UInt32", "uint" }, { "System.Int64", "long" },
            { "System.UInt64", "ulong" }, { "System.Single", "float" },
            { "System.Double", "double" }, { "System.String", "string" },
            { "System.Object", "object" }, { "System.Decimal", "decimal" },
            { "System.IntPtr", "IntPtr" }, { "System.UIntPtr", "UIntPtr" },
        };

        std::string Out = Raw;
        for (const auto& Entry : kSystemMap)
            ReplaceTypeToken(Out, Entry.From, Entry.To);

        // Bare class names (class_from_type fallback returns e.g. "Int32").
        if (Out.find('.') == std::string::npos && Out.find('<') == std::string::npos)
        {
            static const struct { const char* From; const char* To; } kBareMap[] = {
                { "Void", "void" }, { "Boolean", "bool" }, { "Char", "char" },
                { "SByte", "sbyte" }, { "Byte", "byte" }, { "Int16", "short" },
                { "UInt16", "ushort" }, { "Int32", "int" }, { "UInt32", "uint" },
                { "Int64", "long" }, { "UInt64", "ulong" }, { "Single", "float" },
                { "Double", "double" }, { "String", "string" }, { "Object", "object" },
                { "Decimal", "decimal" }, { "IntPtr", "IntPtr" }, { "UIntPtr", "UIntPtr" },
            };
            for (const auto& Entry : kBareMap)
            {
                if (Out == Entry.From)
                {
                    Out = Entry.To;
                    break;
                }
            }
        }
        return Out;
    }

    // C type used by script.json signatures and il2cpp.h. Kept free of
    // stdint typedefs so il2cpp.h can be parsed by IDA/Ghidra without an
    // include path (same approach as Zygisk-Il2CppDumper).
    struct CTypeInfo
    {
        std::string Type;
        int Size = 0; // 0 = unknown / opaque
    };

    CTypeInfo CTypeFromTypeName(const std::string& Name)
    {
        if (Name == "void") return { "void", 0 };
        if (Name == "bool") return { "unsigned char", 1 };
        if (Name == "char") return { "unsigned short", 2 };
        if (Name == "sbyte") return { "signed char", 1 };
        if (Name == "byte") return { "unsigned char", 1 };
        if (Name == "short") return { "short", 2 };
        if (Name == "ushort") return { "unsigned short", 2 };
        if (Name == "int") return { "int", 4 };
        if (Name == "uint") return { "unsigned int", 4 };
        if (Name == "long") return { "long long", 8 };
        if (Name == "ulong") return { "unsigned long long", 8 };
        if (Name == "float") return { "float", 4 };
        if (Name == "double") return { "double", 8 };
        if (Name == "IntPtr") return { "long", 8 };
        if (Name == "UIntPtr") return { "unsigned long", 8 };
        if (Name == "string") return { "Il2CppString*", 8 };
        if (Name == "object") return { "Il2CppObject*", 8 };
        return { "void*", 8 };
    }

    char TypeSignatureChar(const std::string& Name, bool bByref)
    {
        if (bByref)
            return 'i';
        if (Name == "void")
            return 'v';
        if (Name == "long" || Name == "ulong")
            return 'j';
        if (Name == "float")
            return 'f';
        if (Name == "double")
            return 'd';
        return 'i';
    }

    // ---------------------------------------------------------------------
    // Memory helpers
    // ---------------------------------------------------------------------

    bool ReadProcessMemory(uintptr_t Address, void* Buffer, size_t Size)
    {
        if (!Buffer || Size == 0)
            return false;
        vm_size_t OutSize = 0;
        const kern_return_t Kr = vm_read_overwrite(mach_task_self(), (vm_address_t)Address,
                                                   Size, (vm_address_t)Buffer, &OutSize);
        return Kr == KERN_SUCCESS && OutSize == Size;
    }

    void AppendUtf8(std::string& Out, uint32_t Codepoint)
    {
        if (Codepoint < 0x80)
        {
            Out += static_cast<char>(Codepoint);
        }
        else if (Codepoint < 0x800)
        {
            Out += static_cast<char>(0xC0 | (Codepoint >> 6));
            Out += static_cast<char>(0x80 | (Codepoint & 0x3F));
        }
        else if (Codepoint < 0x10000)
        {
            Out += static_cast<char>(0xE0 | (Codepoint >> 12));
            Out += static_cast<char>(0x80 | ((Codepoint >> 6) & 0x3F));
            Out += static_cast<char>(0x80 | (Codepoint & 0x3F));
        }
        else
        {
            Out += static_cast<char>(0xF0 | (Codepoint >> 18));
            Out += static_cast<char>(0x80 | ((Codepoint >> 12) & 0x3F));
            Out += static_cast<char>(0x80 | ((Codepoint >> 6) & 0x3F));
            Out += static_cast<char>(0x80 | (Codepoint & 0x3F));
        }
    }

    bool ReadIl2CppString(void* StrPtr, std::string& Out, size_t MaxChars = 8192)
    {
        Out.clear();
        if (!StrPtr || IMemoryUtils::Get()->IsBadReadPtr(StrPtr))
            return false;

        int32_t Length = 0;
        const uint16_t* Chars = nullptr;
        if (SdkApi.StringLength && SdkApi.StringChars)
        {
            Length = SdkApi.StringLength(StrPtr);
            Chars = SdkApi.StringChars(StrPtr);
        }
        else
        {
            // Stable layout: Il2CppObject header (16 bytes on 64-bit) +
            // int32_t length + char16_t chars[].
            if (!ReadProcessMemory(reinterpret_cast<uintptr_t>(StrPtr) + 16, &Length, sizeof(Length)))
                return false;
            Chars = reinterpret_cast<const uint16_t*>(reinterpret_cast<const uint8_t*>(StrPtr) + 20);
        }

        if (Length <= 0 || static_cast<size_t>(Length) > MaxChars || !Chars)
            return false;
        if (IMemoryUtils::Get()->IsBadReadPtr(Chars))
            return false;

        std::string Result;
        Result.reserve(static_cast<size_t>(Length) * 2);
        for (int32_t i = 0; i < Length; ++i)
        {
            uint32_t Cp = Chars[i];
            if (Cp >= 0xD800 && Cp <= 0xDBFF && i + 1 < Length)
            {
                const uint32_t Low = Chars[i + 1];
                if (Low >= 0xDC00 && Low <= 0xDFFF)
                {
                    Cp = 0x10000 + ((Cp - 0xD800) << 10) + (Low - 0xDC00);
                    ++i;
                }
            }
            AppendUtf8(Result, Cp);
        }
        Out = std::move(Result);
        return true;
    }

    // ---------------------------------------------------------------------
    // Type name resolver (with cache)
    // ---------------------------------------------------------------------

    struct TypeResolver
    {
        std::unordered_map<const void*, std::string> Cache;

        std::string ClassFullName(void* Klass) const
        {
            if (!Klass)
                return std::string();

            // Walk the declaring-type chain so nested classes keep their
            // enclosing name (Outer.Inner, not just Inner). This mirrors
            // BuildDeclName() for class headers and is what Type::GetName()
            // returned before the class-based fallback replaced it.
            std::string Decl;
            void* Current = Klass;
            int Guard = 0;
            while (Current && Guard++ < 64)
            {
                const char* Part = SdkApi.ClassGetName ? SdkApi.ClassGetName(Current) : nullptr;
                const std::string Piece = ExpandGenericArity(SafeCStr(Part));
                Decl = Decl.empty() ? Piece : (Piece + "." + Decl);
                if (!SdkApi.ClassGetDeclaringType)
                    break;
                void* Declaring = SdkApi.ClassGetDeclaringType(Current);
                if (!Declaring || Declaring == Current)
                    break;
                Current = Declaring;
            }

            const std::string Ns = SdkApi.ClassGetNamespace ? SafeCStr(SdkApi.ClassGetNamespace(Klass)) : std::string();
            std::string Out;
            if (!Ns.empty())
                Out = Ns + ".";
            Out += Decl;
            return Out;
        }

        std::string NameOf(const void* Type)
        {
            if (!Type)
                return "void";

            auto It = Cache.find(Type);
            if (It != Cache.end())
                return It->second;

            std::string Name;

            // Resolve through class_from_type + class_get_name/namespace.
            //
            // IMPORTANT: do NOT call il2cpp_type_get_name here. On a real
            // Unity 2022 iOS game (CF Mobile under PlayCover) enabling it made
            // the game process crash with heap corruption after ~5 s of
            // dumping. With only this class-based path the same dump completed
            // (85 images / 49,309 classes / 446,589 methods, errors=0) and the
            // process stayed alive. class_get_name already yields readable
            // names for primitives, arrays ("int[]", "Finger[]"), nested types
            // and generic definitions ("List`1" -> "List<T0>").
            if (SdkApi.ClassFromType)
            {
                void* Klass = SdkApi.ClassFromType(Type);
                if (Klass)
                    Name = ClassFullName(Klass);
            }

            if (Name.empty())
                Name = "object";

            while (!Name.empty() && (Name.back() == '&' || Name.back() == ' '))
                Name.pop_back();
            Name = NormalizeTypeName(Name);
            Name = ExpandGenericArity(Name);

            Cache.emplace(Type, Name);
            return Name;
        }

        bool IsByref(const void* Type) const
        {
            return Type && SdkApi.TypeIsByref && SdkApi.TypeIsByref(Type);
        }

        uint32_t Attrs(const void* Type) const
        {
            return (Type && SdkApi.TypeGetAttrs) ? SdkApi.TypeGetAttrs(Type) : 0;
        }

        std::string CTypeOf(const void* Type, bool bSignature)
        {
            const std::string Name = NameOf(Type);
            CTypeInfo Info = CTypeFromTypeName(Name);
            if (bSignature && IsByref(Type) && Info.Type != "void")
                Info.Type += "*";
            return Info.Type;
        }
    };

    // ---------------------------------------------------------------------
    // Records collected during the single API walk
    // ---------------------------------------------------------------------

    struct FieldRecord
    {
        std::string Name;
        const void* Type = nullptr;
        std::string TypeName;
        int Attrs = 0;
        size_t Offset = 0;
        bool Byref = false;
        bool bValueType = false; // field type is a value type (for il2cpp.h sizing)
        bool bIsEnum = false;    // field belongs to an enum class
        std::string EnumUnderlyingType;
        std::string Literal;     // e.g. " = 100" / " = \"abc\""; empty when absent
    };

    struct ParamRecord
    {
        std::string Name;
        const void* Type = nullptr;
        std::string TypeName;
        bool Byref = false;
        uint32_t Attrs = 0;
    };

    struct MethodRecord
    {
        std::string Name;
        uint32_t Flags = 0;
        uint32_t ImplFlags = 0;
        const void* ReturnType = nullptr;
        std::string ReturnTypeName;
        bool ReturnByref = false;
        std::vector<ParamRecord> Params;
        uintptr_t Pointer = 0;
        uint64_t Rva = 0;
        bool bHasRva = false;
    };

    struct PropertyRecord
    {
        std::string Name;
        std::string TypeName;
        bool Byref = false;
        uint32_t GetFlags = 0;
        bool bHasGetter = false;
        bool bHasSetter = false;
    };

    struct EventRecord
    {
        std::string Name;
        std::string TypeName;
        uint32_t AddFlags = 0;
        bool bHasAdd = false;
        bool bHasRemove = false;
    };

    struct ClassRecord
    {
        void* Klass = nullptr;
        std::string ImageName;
        std::string Namespace;
        std::string RawName;     // class_get_name (may contain `N)
        std::string DeclName;    // Outer.Inner / Box<T0>
        std::string RawDeclName; // Outer.Inner / Box`1 (metadata form)
        std::string ScriptName;  // Namespace.Outer.Inner
        std::string LegacyName;  // Namespace_RawName (for TypeInfos / StaticClasses)
        uint32_t Flags = 0;
        bool bIsEnum = false;
        bool bIsValueType = false;
        bool bIsInterface = false;
        int32_t InstanceSize = 0;
        int32_t ValueSize = 0;
        std::string BaseTypes;   // pre-rendered " : Base, IFace"
        std::string EnumUnderlyingType; // e.g. "int" / "byte" when known

        std::vector<FieldRecord> Fields;
        std::vector<PropertyRecord> Properties;
        std::vector<EventRecord> Events;
        std::vector<MethodRecord> Methods;
    };

    struct ScriptMethodRecord
    {
        uint64_t Address = 0;
        std::string Name;
        std::string Signature;
        std::string TypeSignature;
    };

    struct ImageRecord
    {
        void* Image = nullptr;
        std::string Name;
        std::vector<size_t> ClassIndices;
    };

    struct DumpContext
    {
        SdkDump::Options Options;
        SdkDump::Stats Stats;
        TypeResolver Types;
        std::vector<ImageRecord> Images;
        std::vector<ClassRecord> Classes;
        std::vector<ScriptMethodRecord> ScriptMethods;
        std::unordered_set<uint64_t> ScriptAddressesSet;
        std::vector<uint64_t> ScriptAddresses;
        uintptr_t Base = 0;
        bool bHaveBase = false;
        bool bHaveClassFlags = false;
        bool bHaveTypeName = false;
    };

    // ---------------------------------------------------------------------
    // Export resolution
    // ---------------------------------------------------------------------

    template <typename Fn>
    void BindExport(Fn& Target, const char* Symbol)
    {
        if (Target)
            return;
        void* Addr = Il2CppResolver::ResolveExport(Symbol);
        if (Addr)
            Target = reinterpret_cast<Fn>(Addr);
    }

    // ---------------------------------------------------------------------
    // Enumeration
    // ---------------------------------------------------------------------

    std::string BuildDeclName(void* Klass)
    {
        std::vector<std::string> Parts;
        void* Current = Klass;
        int Guard = 0;
        while (Current && Guard++ < 64)
        {
            const char* Name = SdkApi.ClassGetName ? SdkApi.ClassGetName(Current) : nullptr;
            Parts.push_back(ExpandGenericArity(SafeCStr(Name)));
            if (!SdkApi.ClassGetDeclaringType)
                break;
            void* Next = SdkApi.ClassGetDeclaringType(Current);
            if (Next == Current)
                break;
            Current = Next;
        }
        std::reverse(Parts.begin(), Parts.end());
        return Join(Parts, ".");
    }

    std::string BuildRawDeclName(void* Klass)
    {
        std::vector<std::string> Parts;
        void* Current = Klass;
        int Guard = 0;
        while (Current && Guard++ < 64)
        {
            const char* Name = SdkApi.ClassGetName ? SdkApi.ClassGetName(Current) : nullptr;
            Parts.push_back(SafeCStr(Name));
            if (!SdkApi.ClassGetDeclaringType)
                break;
            void* Next = SdkApi.ClassGetDeclaringType(Current);
            if (!Next || Next == Current)
                break;
            Current = Next;
        }
        std::reverse(Parts.begin(), Parts.end());
        return Join(Parts, ".");
    }

    std::string BuildScriptName(void* Klass)
    {
        void* Top = Klass;
        if (SdkApi.ClassGetDeclaringType)
        {
            int Guard = 0;
            while (Top && Guard++ < 64)
            {
                void* Next = SdkApi.ClassGetDeclaringType(Top);
                if (!Next || Next == Top)
                    break;
                Top = Next;
            }
        }
        const std::string Ns = (SdkApi.ClassGetNamespace && Top) ? SafeCStr(SdkApi.ClassGetNamespace(Top)) : std::string();
        const std::string Decl = BuildDeclName(Klass);
        if (Ns.empty())
            return Decl;
        return Ns + "." + Decl;
    }

    bool EnumerateClasses(DumpContext& Ctx)
    {
        Ctx.Images.clear();
        Ctx.Classes.clear();

        if (!SdkApi.DomainGet || !SdkApi.DomainGetAssemblies || !SdkApi.AssemblyGetImage ||
            !SdkApi.ImageGetName || !SdkApi.ClassGetName)
        {
            LogError("EnumerateClasses: missing core il2cpp exports (domain/assembly/image/class).");
            return false;
        }

        void* Domain = SdkApi.DomainGet();
        if (!Domain)
        {
            LogError("EnumerateClasses: il2cpp_domain_get() returned null (runtime not initialized?).");
            return false;
        }

        size_t AssemblyCount = 0;
        void** Assemblies = SdkApi.DomainGetAssemblies(Domain, &AssemblyCount);
        if (!Assemblies || AssemblyCount == 0)
        {
            LogError("EnumerateClasses: il2cpp_domain_get_assemblies() returned no assemblies.");
            return false;
        }

        std::unordered_map<void*, size_t> ImageIndex;
        for (size_t i = 0; i < AssemblyCount; ++i)
        {
            if (!Assemblies[i])
                continue;
            void* Image = SdkApi.AssemblyGetImage(Assemblies[i]);
            if (!Image)
                continue;
            auto It = ImageIndex.find(Image);
            if (It != ImageIndex.end())
                continue;

            ImageRecord Rec;
            Rec.Image = Image;
            Rec.Name = SafeCStr(SdkApi.ImageGetName(Image), "image");
            ImageIndex.emplace(Image, Ctx.Images.size());
            Ctx.Images.push_back(std::move(Rec));
        }

        if (Ctx.Images.empty())
        {
            LogError("EnumerateClasses: no IL2CPP images found.");
            return false;
        }

        auto AddClass = [&Ctx](void* Klass, size_t ImageIdx)
        {
            if (!Klass)
                return;
            const char* RawName = SdkApi.ClassGetName(Klass);
            if (!RawName || !*RawName)
                return;

            ClassRecord Rec;
            Rec.Klass = Klass;
            Rec.ImageName = Ctx.Images[ImageIdx].Name;
            Rec.RawName = RawName;
            Rec.Namespace = SdkApi.ClassGetNamespace ? SafeCStr(SdkApi.ClassGetNamespace(Klass)) : std::string();
            Rec.DeclName = BuildDeclName(Klass);
            Rec.RawDeclName = BuildRawDeclName(Klass);
            Rec.ScriptName = BuildScriptName(Klass);
            Rec.LegacyName = Rec.Namespace.empty() ? Rec.RawName : (Rec.Namespace + "_" + Rec.RawName);

            Rec.Flags = SdkApi.ClassGetFlags ? static_cast<uint32_t>(SdkApi.ClassGetFlags(Klass)) : 0;
            Rec.bIsEnum = SdkApi.ClassIsEnum ? SdkApi.ClassIsEnum(Klass) : false;
            Rec.bIsValueType = SdkApi.ClassIsValueType ? SdkApi.ClassIsValueType(Klass) : false;
            Rec.bIsInterface = SdkApi.ClassIsInterface ? SdkApi.ClassIsInterface(Klass)
                                                       : ((Rec.Flags & TYPE_ATTRIBUTE_INTERFACE) != 0);
            if (SdkApi.ClassInstanceSize)
                Rec.InstanceSize = SdkApi.ClassInstanceSize(Klass);
            if (SdkApi.ClassValueSize)
            {
                uint32_t Align = 0;
                Rec.ValueSize = SdkApi.ClassValueSize(Klass, &Align);
            }

            Ctx.Images[ImageIdx].ClassIndices.push_back(Ctx.Classes.size());
            Ctx.Classes.push_back(std::move(Rec));
        };

        if (SdkApi.ImageGetClass && SdkApi.ImageGetClassCount)
        {
            for (size_t i = 0; i < Ctx.Images.size(); ++i)
            {
                const size_t Count = SdkApi.ImageGetClassCount(Ctx.Images[i].Image);
                for (size_t j = 0; j < Count; ++j)
                    AddClass(SdkApi.ImageGetClass(Ctx.Images[i].Image, j), i);
            }
        }
        else if (SdkApi.ClassForEach && SdkApi.ClassGetImage)
        {
            struct ForEachCtx
            {
                DumpContext* Ctx;
                std::unordered_map<void*, size_t>* ImageIndex;
                decltype(AddClass)* Add;
            };
            ForEachCtx FC{ &Ctx, &ImageIndex, &AddClass };
            SdkApi.ClassForEach([](void* Klass, void* UserData) {
                ForEachCtx* Fc = static_cast<ForEachCtx*>(UserData);
                if (!Klass || !Fc || !Fc->Ctx->Images.size())
                    return;
                void* Image = SdkApi.ClassGetImage(Klass);
                auto It = Fc->ImageIndex->find(Image);
                if (It == Fc->ImageIndex->end())
                    return;
                (*Fc->Add)(Klass, It->second);
            }, &FC);
        }
        else
        {
            LogError("EnumerateClasses: this IL2CPP runtime exports neither "
                     "il2cpp_image_get_class/il2cpp_image_get_class_count nor "
                     "il2cpp_class_for_each/il2cpp_class_get_image (Unity < 2018.3 is not supported).");
            return false;
        }

        return !Ctx.Classes.empty();
    }

    // ---------------------------------------------------------------------
    // Member collection
    // ---------------------------------------------------------------------

    std::string TryReadFieldLiteral(DumpContext& Ctx, void* Field, const FieldRecord& Rec)
    {
        if (!SdkApi.FieldStaticGetValue)
            return std::string();

        uint64_t Value[4] = { 0, 0, 0, 0 }; // 32 bytes, enough for any primitive / pointer
        SdkApi.FieldStaticGetValue(Field, Value);

        auto AsSigned = [&](int Bytes) -> long long {
            if (Bytes == 1) { int8_t v; memcpy(&v, Value, 1); return v; }
            if (Bytes == 2) { int16_t v; memcpy(&v, Value, 2); return v; }
            if (Bytes == 4) { int32_t v; memcpy(&v, Value, 4); return v; }
            int64_t v; memcpy(&v, Value, 8); return v;
        };
        auto AsUnsigned = [&](int Bytes) -> unsigned long long {
            if (Bytes == 1) { uint8_t v; memcpy(&v, Value, 1); return v; }
            if (Bytes == 2) { uint16_t v; memcpy(&v, Value, 2); return v; }
            if (Bytes == 4) { uint32_t v; memcpy(&v, Value, 4); return v; }
            uint64_t v; memcpy(&v, Value, 8); return v;
        };

        const std::string& TN = Rec.TypeName;
        if (Rec.bIsEnum)
        {
            // Enums are dumped as their underlying integral value.
            const std::string& UT = Rec.EnumUnderlyingType;
            if (UT == "sbyte") return " = " + std::to_string(AsSigned(1));
            if (UT == "byte") return " = " + std::to_string(AsUnsigned(1));
            if (UT == "short") return " = " + std::to_string(AsSigned(2));
            if (UT == "ushort") return " = " + std::to_string(AsUnsigned(2));
            if (UT == "uint") return " = " + std::to_string(AsUnsigned(4));
            if (UT == "long") return " = " + std::to_string(AsSigned(8)) + "L";
            if (UT == "ulong") return " = " + std::to_string(AsUnsigned(8)) + "UL";
            // Default / unknown: C# enums are int unless declared otherwise.
            return " = " + std::to_string(AsSigned(4));
        }
        if (TN == "bool") return (Value[0] != 0) ? " = true" : " = false";
        if (TN == "char") { char Buf[32]; snprintf(Buf, sizeof(Buf), " = '\\x%x'", static_cast<unsigned int>(Value[0] & 0xFFFF)); return Buf; }
        if (TN == "sbyte") return " = " + std::to_string(AsSigned(1));
        if (TN == "byte") return " = " + std::to_string(AsUnsigned(1));
        if (TN == "short") return " = " + std::to_string(AsSigned(2));
        if (TN == "ushort") return " = " + std::to_string(AsUnsigned(2));
        if (TN == "int") return " = " + std::to_string(AsSigned(4));
        if (TN == "uint") return " = " + std::to_string(AsUnsigned(4));
        if (TN == "long") return " = " + std::to_string(AsSigned(8)) + "L";
        if (TN == "ulong") return " = " + std::to_string(AsUnsigned(8)) + "UL";
        if (TN == "float")
        {
            float v; memcpy(&v, Value, 4);
            char Buf[64]; snprintf(Buf, sizeof(Buf), " = %.9gf", static_cast<double>(v));
            return Buf;
        }
        if (TN == "double")
        {
            double v; memcpy(&v, Value, 8);
            char Buf[64]; snprintf(Buf, sizeof(Buf), " = %.17g", v);
            return Buf;
        }
        if (TN == "string")
        {
            void* Str = reinterpret_cast<void*>(Value[0]);
            if (!Str)
                return std::string(); // runtime did not expose the literal value
            std::string Utf8;
            if (!ReadIl2CppString(Str, Utf8))
                return std::string();
            return " = \"" + EscapeCsString(Utf8) + "\"";
        }
        // Unknown/complex const type: do not print a bogus value.
        return std::string();
    }

    void CollectClassMembers(DumpContext& Ctx, ClassRecord& Rec)
    {
        void* Klass = Rec.Klass;

        if (Rec.bIsEnum && SdkApi.ClassEnumBaseType)
        {
            const void* BaseType = SdkApi.ClassEnumBaseType(Klass);
            if (BaseType)
                Rec.EnumUnderlyingType = Ctx.Types.NameOf(BaseType);
        }

        // --- base types + interfaces -------------------------------------
        {
            std::string Out;
            auto AppendBase = [&Out](const std::string& Base) {
                if (Base.empty() || Base == "object" || Base == "System.Object")
                    return;
                Out += Out.empty() ? " : " : ", ";
                Out += Base;
            };

            if (SdkApi.ClassGetParent)
            {
                void* Parent = SdkApi.ClassGetParent(Klass);
                if (Parent && !Rec.bIsValueType && !Rec.bIsEnum)
                {
                    std::string ParentName;
                    if (SdkApi.ClassGetType)
                        ParentName = Ctx.Types.NameOf(SdkApi.ClassGetType(Parent));
                    else
                        ParentName = Ctx.Types.ClassFullName(Parent);
                    AppendBase(ParentName);
                }
            }

            if (SdkApi.ClassGetInterfaces)
            {
                void* Iter = nullptr;
                int Guard = 0;
                while (void* Iface = SdkApi.ClassGetInterfaces(Klass, &Iter))
                {
                    if (++Guard > 4096)
                        break;
                    std::string IfaceName;
                    if (SdkApi.ClassGetType)
                        IfaceName = Ctx.Types.NameOf(SdkApi.ClassGetType(Iface));
                    else
                        IfaceName = Ctx.Types.ClassFullName(Iface);
                    AppendBase(IfaceName);
                }
            }
            Rec.BaseTypes = Out;
        }

        // --- fields ------------------------------------------------------
        if (SdkApi.ClassGetFields && SdkApi.FieldGetName && SdkApi.FieldGetType)
        {
            void* Iter = nullptr;
            int Guard = 0;
            while (void* Field = SdkApi.ClassGetFields(Klass, &Iter))
            {
                if (++Guard > 100000)
                {
                    LogError("Class %s: field iteration limit reached (corrupt metadata?).", Rec.ScriptName.c_str());
                    break;
                }

                const char* RawName = SdkApi.FieldGetName(Field);
                if (!RawName || !*RawName)
                    continue;

                FieldRecord F;
                F.Name = RawName;
                F.Type = SdkApi.FieldGetType(Field);
                F.TypeName = Ctx.Types.NameOf(F.Type);
                F.Byref = Ctx.Types.IsByref(F.Type);
                F.Attrs = SdkApi.FieldGetFlags ? SdkApi.FieldGetFlags(Field) : 0;
                F.Offset = SdkApi.FieldGetOffset ? SdkApi.FieldGetOffset(Field) : 0;
                F.bIsEnum = Rec.bIsEnum;
                F.EnumUnderlyingType = Rec.EnumUnderlyingType;

                if (SdkApi.ClassFromType)
                {
                    void* FieldClass = SdkApi.ClassFromType(F.Type);
                    if (FieldClass && SdkApi.ClassIsValueType)
                        F.bValueType = SdkApi.ClassIsValueType(FieldClass);
                }

                if (F.Attrs & FIELD_ATTRIBUTE_LITERAL)
                    F.Literal = TryReadFieldLiteral(Ctx, Field, F);

                Ctx.Stats.fields++;
                Rec.Fields.push_back(std::move(F));
            }
        }

        // --- properties --------------------------------------------------
        if (SdkApi.ClassGetProperties && SdkApi.PropertyGetName)
        {
            void* Iter = nullptr;
            int Guard = 0;
            while (void* Prop = SdkApi.ClassGetProperties(Klass, &Iter))
            {
                if (++Guard > 100000)
                    break;

                const char* RawName = SdkApi.PropertyGetName(Prop);
                if (!RawName || !*RawName)
                    continue;

                void* Getter = SdkApi.PropertyGetGetMethod ? SdkApi.PropertyGetGetMethod(Prop) : nullptr;
                void* Setter = SdkApi.PropertyGetSetMethod ? SdkApi.PropertyGetSetMethod(Prop) : nullptr;
                if (!Getter && !Setter)
                    continue;

                PropertyRecord P;
                P.Name = RawName;
                P.bHasGetter = Getter != nullptr;
                P.bHasSetter = Setter != nullptr;

                uint32_t ImplFlags = 0;
                if (Getter)
                {
                    P.GetFlags = SdkApi.MethodGetFlags ? SdkApi.MethodGetFlags(Getter, &ImplFlags) : 0;
                    const void* PropType = SdkApi.MethodGetReturnType ? SdkApi.MethodGetReturnType(Getter) : nullptr;
                    P.TypeName = Ctx.Types.NameOf(PropType);
                    P.Byref = Ctx.Types.IsByref(PropType);
                }
                else
                {
                    P.GetFlags = SdkApi.MethodGetFlags ? SdkApi.MethodGetFlags(Setter, &ImplFlags) : 0;
                    const void* PropType = SdkApi.MethodGetParam ? SdkApi.MethodGetParam(Setter, 0) : nullptr;
                    P.TypeName = Ctx.Types.NameOf(PropType);
                    P.Byref = Ctx.Types.IsByref(PropType);
                }

                Ctx.Stats.properties++;
                Rec.Properties.push_back(std::move(P));
            }
        }

        // --- events ------------------------------------------------------
        if (SdkApi.ClassGetEvents && SdkApi.EventGetName)
        {
            void* Iter = nullptr;
            int Guard = 0;
            while (void* Ev = SdkApi.ClassGetEvents(Klass, &Iter))
            {
                if (++Guard > 100000)
                    break;

                const char* RawName = SdkApi.EventGetName(Ev);
                if (!RawName || !*RawName)
                    continue;

                void* Add = SdkApi.EventGetAddMethod ? SdkApi.EventGetAddMethod(Ev) : nullptr;
                void* Remove = SdkApi.EventGetRemoveMethod ? SdkApi.EventGetRemoveMethod(Ev) : nullptr;
                void* Raise = SdkApi.EventGetRaiseMethod ? SdkApi.EventGetRaiseMethod(Ev) : nullptr;
                if (!Add && !Remove && !Raise)
                    continue;

                EventRecord E;
                E.Name = RawName;
                E.bHasAdd = Add != nullptr;
                E.bHasRemove = Remove != nullptr;

                uint32_t ImplFlags = 0;
                const void* EvType = nullptr;
                if (Add)
                {
                    E.AddFlags = SdkApi.MethodGetFlags ? SdkApi.MethodGetFlags(Add, &ImplFlags) : 0;
                    EvType = SdkApi.MethodGetParam ? SdkApi.MethodGetParam(Add, 0) : nullptr;
                }
                else if (Remove)
                {
                    E.AddFlags = SdkApi.MethodGetFlags ? SdkApi.MethodGetFlags(Remove, &ImplFlags) : 0;
                    EvType = SdkApi.MethodGetParam ? SdkApi.MethodGetParam(Remove, 0) : nullptr;
                }
                else if (Raise)
                {
                    E.AddFlags = SdkApi.MethodGetFlags ? SdkApi.MethodGetFlags(Raise, &ImplFlags) : 0;
                    EvType = SdkApi.MethodGetReturnType ? SdkApi.MethodGetReturnType(Raise) : nullptr;
                }
                E.TypeName = Ctx.Types.NameOf(EvType);

                Ctx.Stats.events++;
                Rec.Events.push_back(std::move(E));
            }
        }

        // --- methods -----------------------------------------------------
        if (SdkApi.ClassGetMethods && SdkApi.MethodGetName)
        {
            void* Iter = nullptr;
            int Guard = 0;
            while (void* Method = SdkApi.ClassGetMethods(Klass, &Iter))
            {
                if (++Guard > 200000)
                {
                    LogError("Class %s: method iteration limit reached (corrupt metadata?).", Rec.ScriptName.c_str());
                    break;
                }

                const char* RawName = SdkApi.MethodGetName(Method);
                if (!RawName || !*RawName)
                    continue;

                MethodRecord M;
                M.Name = RawName;
                M.ImplFlags = 0;
                M.Flags = SdkApi.MethodGetFlags ? SdkApi.MethodGetFlags(Method, &M.ImplFlags) : 0;
                M.ReturnType = SdkApi.MethodGetReturnType ? SdkApi.MethodGetReturnType(Method) : nullptr;
                M.ReturnTypeName = Ctx.Types.NameOf(M.ReturnType);
                M.ReturnByref = Ctx.Types.IsByref(M.ReturnType);

                const uint32_t ParamCount = SdkApi.MethodGetParamCount ? SdkApi.MethodGetParamCount(Method) : 0;
                const uint32_t SafeParamCount = ParamCount > 512 ? 0 : ParamCount;
                for (uint32_t j = 0; j < SafeParamCount; ++j)
                {
                    ParamRecord P;
                    P.Type = SdkApi.MethodGetParam ? SdkApi.MethodGetParam(Method, j) : nullptr;
                    P.TypeName = Ctx.Types.NameOf(P.Type);
                    P.Byref = Ctx.Types.IsByref(P.Type);
                    P.Attrs = Ctx.Types.Attrs(P.Type);
                    const char* PName = SdkApi.MethodGetParamName ? SdkApi.MethodGetParamName(Method, j) : nullptr;
                    P.Name = (PName && *PName) ? PName : ("param_" + std::to_string(j));
                    M.Params.push_back(std::move(P));
                }

                // MethodInfo::methodPointer is the first field in every il2cpp
                // version (virtualMethodPointer was appended after it in 2022.2).
                M.Pointer = Method ? *reinterpret_cast<const uintptr_t*>(Method) : 0;
                if (M.Pointer != 0 && !IMemoryUtils::Get()->IsBadReadPtr(reinterpret_cast<const void*>(M.Pointer)))
                {
                    if (Ctx.bHaveBase && M.Pointer >= Ctx.Base)
                    {
                        M.Rva = static_cast<uint64_t>(M.Pointer - Ctx.Base);
                        M.bHasRva = true;
                    }
                }
                else
                {
                    M.Pointer = 0;
                }

                Ctx.Stats.methods++;
                Rec.Methods.push_back(std::move(M));
            }
        }
    }

    // ---------------------------------------------------------------------
    // dump.cs rendering
    // ---------------------------------------------------------------------

    std::string MethodModifiers(uint32_t Flags)
    {
        std::string Out;
        switch (Flags & METHOD_ATTRIBUTE_MEMBER_ACCESS_MASK)
        {
            case METHOD_ATTRIBUTE_PRIVATE: Out += "private "; break;
            case METHOD_ATTRIBUTE_PUBLIC: Out += "public "; break;
            case METHOD_ATTRIBUTE_FAMILY: Out += "protected "; break;
            case METHOD_ATTRIBUTE_ASSEM:
            case METHOD_ATTRIBUTE_FAM_AND_ASSEM: Out += "internal "; break;
            case METHOD_ATTRIBUTE_FAM_OR_ASSEM: Out += "protected internal "; break;
            default: break;
        }
        if (Flags & METHOD_ATTRIBUTE_STATIC) Out += "static ";
        if (Flags & METHOD_ATTRIBUTE_ABSTRACT)
        {
            Out += "abstract ";
            if ((Flags & METHOD_ATTRIBUTE_VTABLE_LAYOUT_MASK) == METHOD_ATTRIBUTE_REUSE_SLOT)
                Out += "override ";
        }
        else if (Flags & METHOD_ATTRIBUTE_FINAL)
        {
            if ((Flags & METHOD_ATTRIBUTE_VTABLE_LAYOUT_MASK) == METHOD_ATTRIBUTE_REUSE_SLOT)
                Out += "sealed override ";
        }
        else if (Flags & METHOD_ATTRIBUTE_VIRTUAL)
        {
            if ((Flags & METHOD_ATTRIBUTE_VTABLE_LAYOUT_MASK) == METHOD_ATTRIBUTE_NEW_SLOT)
                Out += "virtual ";
            else
                Out += "override ";
        }
        if (Flags & METHOD_ATTRIBUTE_PINVOKE_IMPL) Out += "extern ";
        return Out;
    }

    std::string FieldModifiers(int Attrs)
    {
        std::string Out;
        switch (Attrs & FIELD_ATTRIBUTE_FIELD_ACCESS_MASK)
        {
            case FIELD_ATTRIBUTE_PRIVATE: Out += "private "; break;
            case FIELD_ATTRIBUTE_PUBLIC: Out += "public "; break;
            case FIELD_ATTRIBUTE_FAMILY: Out += "protected "; break;
            case FIELD_ATTRIBUTE_ASSEMBLY:
            case FIELD_ATTRIBUTE_FAM_AND_ASSEM: Out += "internal "; break;
            case FIELD_ATTRIBUTE_FAM_OR_ASSEM: Out += "protected internal "; break;
            default: break;
        }
        if (Attrs & FIELD_ATTRIBUTE_LITERAL)
        {
            Out += "const ";
        }
        else
        {
            if (Attrs & FIELD_ATTRIBUTE_STATIC) Out += "static ";
            if (Attrs & FIELD_ATTRIBUTE_INIT_ONLY) Out += "readonly ";
        }
        return Out;
    }

    std::string ClassModifiers(const DumpContext& Ctx, const ClassRecord& Rec)
    {
        std::string Out;
        if (Ctx.bHaveClassFlags)
        {
            switch (Rec.Flags & TYPE_ATTRIBUTE_VISIBILITY_MASK)
            {
                case TYPE_ATTRIBUTE_PUBLIC:
                case TYPE_ATTRIBUTE_NESTED_PUBLIC: Out += "public "; break;
                case TYPE_ATTRIBUTE_NOT_PUBLIC:
                case TYPE_ATTRIBUTE_NESTED_FAM_AND_ASSEM:
                case TYPE_ATTRIBUTE_NESTED_ASSEMBLY: Out += "internal "; break;
                case TYPE_ATTRIBUTE_NESTED_PRIVATE: Out += "private "; break;
                case TYPE_ATTRIBUTE_NESTED_FAMILY: Out += "protected "; break;
                case TYPE_ATTRIBUTE_NESTED_FAM_OR_ASSEM: Out += "protected internal "; break;
                default: break;
            }
        }

        if (Ctx.bHaveClassFlags)
        {
            if ((Rec.Flags & TYPE_ATTRIBUTE_ABSTRACT) && (Rec.Flags & TYPE_ATTRIBUTE_SEALED))
                Out += "static ";
            else if (!(Rec.Flags & TYPE_ATTRIBUTE_INTERFACE) && (Rec.Flags & TYPE_ATTRIBUTE_ABSTRACT))
                Out += "abstract ";
            else if (!Rec.bIsValueType && !Rec.bIsEnum && (Rec.Flags & TYPE_ATTRIBUTE_SEALED))
                Out += "sealed ";
        }

        if (Rec.bIsInterface)
            Out += "interface ";
        else if (Rec.bIsEnum)
            Out += "enum ";
        else if (Rec.bIsValueType)
            Out += "struct ";
        else
            Out += "class ";
        return Out;
    }

    std::string BuildClassText(DumpContext& Ctx, const ClassRecord& Rec)
    {
        std::string Out;
        Out.reserve(1024 + Rec.Fields.size() * 96 + Rec.Methods.size() * 192);

        Out += "\n// Namespace: " + Rec.Namespace + "\n";
        if ((Rec.Flags & TYPE_ATTRIBUTE_SERIALIZABLE) && Ctx.bHaveClassFlags)
            Out += "[Serializable]\n";
        Out += ClassModifiers(Ctx, Rec);
        Out += Rec.DeclName;
        Out += Rec.BaseTypes;
        Out += "\n{\n";

        // Fields
        {
            std::string Section;
            for (const FieldRecord& F : Rec.Fields)
            {
                std::string Line = "\t" + FieldModifiers(F.Attrs) + F.TypeName + " " + F.Name;
                Line += F.Literal;
                const bool bConst = (F.Attrs & FIELD_ATTRIBUTE_LITERAL) != 0;
                if (!bConst)
                    Line += "; // " + Hex0x(F.Offset);
                else
                    Line += ";";
                Section += Line + "\n";
            }
            if (!Section.empty())
                Out += "\n\t// Fields\n" + Section;
        }

        // Properties
        {
            std::string Section;
            for (const PropertyRecord& P : Rec.Properties)
            {
                std::string Line = "\t" + MethodModifiers(P.GetFlags);
                if (P.Byref)
                    Line += "ref ";
                Line += P.TypeName + " " + P.Name + " { ";
                if (P.bHasGetter) Line += "get; ";
                if (P.bHasSetter) Line += "set; ";
                Line += "}\n";
                Section += Line;
            }
            if (!Section.empty())
                Out += "\n\t// Properties\n" + Section;
        }

        // Events
        {
            std::string Section;
            for (const EventRecord& E : Rec.Events)
            {
                std::string Line = "\t" + MethodModifiers(E.AddFlags) + "event " + E.TypeName + " " + E.Name + ";";
                if (E.bHasAdd || E.bHasRemove)
                {
                    Line += " //";
                    if (E.bHasAdd) Line += " add;";
                    if (E.bHasRemove) Line += " remove;";
                }
                Section += Line + "\n";
            }
            if (!Section.empty())
                Out += "\n\t// Events\n" + Section;
        }

        // Methods
        {
            std::string Section;
            for (const MethodRecord& M : Rec.Methods)
            {
                if (M.bHasRva)
                    Section += "\t// RVA: " + Hex0x(M.Rva) + " VA: " + Hex0x(static_cast<uint64_t>(M.Pointer)) + "\n";
                else if (M.Pointer != 0)
                    Section += "\t// RVA: -1 Offset: -1 VA: " + Hex0x(static_cast<uint64_t>(M.Pointer)) + "\n";
                else
                    Section += "\t// RVA: -1 Offset: -1\n";

                std::string Line = "\t" + MethodModifiers(M.Flags);
                if (M.ReturnByref)
                    Line += "ref ";
                Line += M.ReturnTypeName + " " + M.Name + "(";

                std::vector<std::string> Params;
                Params.reserve(M.Params.size());
                for (const ParamRecord& P : M.Params)
                {
                    std::string ParamStr;
                    if (P.Byref)
                    {
                        if ((P.Attrs & PARAM_ATTRIBUTE_OUT) && !(P.Attrs & PARAM_ATTRIBUTE_IN))
                            ParamStr += "out ";
                        else if ((P.Attrs & PARAM_ATTRIBUTE_IN) && !(P.Attrs & PARAM_ATTRIBUTE_OUT))
                            ParamStr += "in ";
                        else
                            ParamStr += "ref ";
                    }
                    else
                    {
                        if (P.Attrs & PARAM_ATTRIBUTE_IN) ParamStr += "[In] ";
                        if (P.Attrs & PARAM_ATTRIBUTE_OUT) ParamStr += "[Out] ";
                    }
                    ParamStr += P.TypeName + " " + P.Name;
                    Params.push_back(std::move(ParamStr));
                }
                Line += Join(Params, ", ");
                Line += ") { }\n";
                Section += Line + "\n";
            }
            if (!Section.empty())
                Out += "\n\t// Methods\n\n" + Section;
        }

        Out += "}\n";
        return Out;
    }

    // Registers a method in script.json. Called after the class text is built
    // so both stay in sync.
    void CollectScriptMethods(DumpContext& Ctx, const ClassRecord& Rec)
    {
        for (const MethodRecord& M : Rec.Methods)
        {
            if (!M.bHasRva)
                continue;

            ScriptMethodRecord S;
            S.Address = M.Rva;
            S.Name = Rec.ScriptName + "$$" + M.Name;

            const bool bStatic = (M.Flags & METHOD_ATTRIBUTE_STATIC) != 0;
            const std::string ReturnCType = Ctx.Types.CTypeOf(M.ReturnType, true);

            S.Signature = ReturnCType + " " + FixCName(S.Name) + " (";
            std::vector<std::string> SignatureParams;
            std::string TypeSig;
            TypeSig += TypeSignatureChar(M.ReturnTypeName, M.ReturnByref);

            if (!bStatic)
            {
                SignatureParams.push_back("void* __this");
                TypeSig += 'i';
            }

            for (const ParamRecord& P : M.Params)
            {
                const std::string ParamCType = Ctx.Types.CTypeOf(P.Type, true);
                SignatureParams.push_back(ParamCType + " " + FixCName(P.Name));
                TypeSig += TypeSignatureChar(P.TypeName, P.Byref);
            }

            SignatureParams.push_back("const MethodInfo* method");
            TypeSig += 'i';

            S.Signature += Join(SignatureParams, ", ") + ");";
            S.TypeSignature = TypeSig;

            if (Ctx.ScriptAddressesSet.insert(M.Rva).second)
                Ctx.ScriptAddresses.push_back(M.Rva);
            Ctx.ScriptMethods.push_back(std::move(S));
            Ctx.Stats.scriptMethods = Ctx.ScriptMethods.size();
        }
    }

    // ---------------------------------------------------------------------
    // script.json / stringliteral.json / ida_py3.py
    // ---------------------------------------------------------------------

    bool WriteScriptJson(const std::string& Path, DumpContext& Ctx)
    {
        std::ofstream Out(Path, std::ios::binary | std::ios::trunc);
        if (!Out.is_open())
            return false;

        std::vector<uint64_t> Addresses = Ctx.ScriptAddresses;
        std::sort(Addresses.begin(), Addresses.end());
        Addresses.erase(std::unique(Addresses.begin(), Addresses.end()), Addresses.end());

        Out << "{\n";
        Out << "  \"ScriptMethod\": [\n";
        for (size_t i = 0; i < Ctx.ScriptMethods.size(); ++i)
        {
            const ScriptMethodRecord& M = Ctx.ScriptMethods[i];
            Out << "    {\n";
            Out << "      \"Address\": " << M.Address << ",\n";
            Out << "      \"Name\": \"" << EscapeJsonString(M.Name) << "\",\n";
            Out << "      \"Signature\": \"" << EscapeJsonString(M.Signature) << "\",\n";
            Out << "      \"TypeSignature\": \"" << EscapeJsonString(M.TypeSignature) << "\"\n";
            Out << "    }" << (i + 1 < Ctx.ScriptMethods.size() ? "," : "") << "\n";
        }
        Out << "  ],\n";
        Out << "  \"ScriptString\": [],\n";
        Out << "  \"ScriptMetadata\": [],\n";
        Out << "  \"ScriptMetadataMethod\": [],\n";
        Out << "  \"Addresses\": [\n";
        for (size_t i = 0; i < Addresses.size(); ++i)
        {
            Out << "    " << Addresses[i] << (i + 1 < Addresses.size() ? "," : "") << "\n";
        }
        Out << "  ]\n";
        Out << "}\n";
        return Out.good();
    }

    bool WriteTextFile(const std::string& Path, const std::string& Content)
    {
        std::ofstream Out(Path, std::ios::binary | std::ios::trunc);
        if (!Out.is_open())
            return false;
        Out.write(Content.data(), static_cast<std::streamsize>(Content.size()));
        return Out.good();
    }

    const char* kIdaScript =
        "# -*- coding: utf-8 -*-\n"
        "# IDA Pro helper for the Il2CppResolver SDK dump.\n"
        "# Loads il2cpp.h (if present) and applies script.json names/signatures.\n"
        "import json\n"
        "import os\n"
        "\n"
        "processFields = [\"ScriptMethod\", \"ScriptString\", \"ScriptMetadata\", \"ScriptMetadataMethod\", \"Addresses\"]\n"
        "imageBase = idaapi.get_imagebase()\n"
        "\n"
        "def get_addr(addr):\n"
        "    return imageBase + addr\n"
        "\n"
        "def set_name(addr, name):\n"
        "    # IDA identifiers cannot contain '.', '<', '>' or '`'; keep names parseable.\n"
        "    safe = ''.join(c if (c.isalnum() or c == '_') else '_' for c in name)\n"
        "    if not safe or safe[0].isdigit():\n"
        "        safe = '_' + safe\n"
        "    ret = idc.set_name(addr, safe, SN_NOWARN | SN_NOCHECK)\n"
        "    if ret == 0:\n"
        "        ret = idc.set_name(addr, safe + '_' + str(addr), SN_NOWARN | SN_NOCHECK)\n"
        "\n"
        "def make_function(start, end):\n"
        "    next_func = idc.get_next_func(start)\n"
        "    if next_func < end:\n"
        "        end = next_func\n"
        "    if idc.get_func_attr(start, FUNCATTR_START) == start:\n"
        "        ida_funcs.del_func(start)\n"
        "    ida_funcs.add_func(start, end)\n"
        "\n"
        "path = idaapi.ask_file(False, '*.json', 'script.json from Il2CppResolver')\n"
        "if not path:\n"
        "    raise SystemExit('no script.json selected')\n"
        "header_path = os.path.join(os.path.dirname(path), 'il2cpp.h')\n"
        "has_header = os.path.exists(header_path)\n"
        "if has_header:\n"
        "    try:\n"
        "        parse_decls(open(header_path, 'r').read(), 0)\n"
        "    except Exception as e:\n"
        "        print('parse_decls failed:', e)\n"
        "\n"
        "data = json.loads(open(path, 'rb').read().decode('utf-8'))\n"
        "addresses = data.get('Addresses', [])\n"
        "for index in range(len(addresses) - 1):\n"
        "    make_function(get_addr(addresses[index]), get_addr(addresses[index + 1]))\n"
        "\n"
        "for scriptMethod in data.get('ScriptMethod', []):\n"
        "    addr = get_addr(scriptMethod['Address'])\n"
        "    set_name(addr, scriptMethod['Name'])\n"
        "    signature = scriptMethod.get('Signature')\n"
        "    if has_header and signature:\n"
        "        try:\n"
        "            apply_type(addr, parse_decl(signature, 0), 1)\n"
        "        except Exception as e:\n"
        "            print('apply_type failed:', hex(addr), signature, e)\n"
        "\n"
        "for scriptString in data.get('ScriptString', []):\n"
        "    addr = get_addr(scriptString['Address'])\n"
        "    idc.set_name(addr, 'StringLiteral_' + str(scriptString['Address']), SN_NOWARN)\n"
        "    idc.set_cmt(addr, scriptString['Value'], 1)\n"
        "\n"
        "print('Script finished!')\n";

    // ---------------------------------------------------------------------
    // il2cpp.h
    // ---------------------------------------------------------------------

    struct CppFieldLine
    {
        std::string Code; // without tabs/comments
        std::string Comment;
    };

    std::string BuildStructName(const ClassRecord& Rec, std::unordered_map<std::string, int>& Used)
    {
        std::string Base = Rec.Namespace.empty() ? Rec.RawDeclName : (Rec.Namespace + "_" + Rec.RawDeclName);
        std::string Name = FixCName(Base) + "_Fields";
        auto It = Used.find(Name);
        if (It == Used.end())
        {
            Used.emplace(Name, 1);
            return Name;
        }
        const int Suffix = ++It->second;
        return Name + "_" + std::to_string(Suffix);
    }

    std::string BuildStaticStructName(const ClassRecord& Rec, std::unordered_map<std::string, int>& Used)
    {
        std::string Base = Rec.Namespace.empty() ? Rec.RawDeclName : (Rec.Namespace + "_" + Rec.RawDeclName);
        std::string Name = FixCName(Base) + "_StaticFields";
        auto It = Used.find(Name);
        if (It == Used.end())
        {
            Used.emplace(Name, 1);
            return Name;
        }
        const int Suffix = ++It->second;
        return Name + "_" + std::to_string(Suffix);
    }

    // Emits an exact-layout struct from field records using runtime offsets.
    // Field sizes are derived from the next field offset (or the class size for
    // the last field); primitives whose natural size matches are typed, other
    // fields become exact-size byte blobs so the layout is never wrong.
    void EmitFieldsStruct(std::ostream& Out, DumpContext& Ctx, const ClassRecord& Rec,
                          const std::string& StructName, bool bStatic)
    {
        std::vector<FieldRecord> Fields;
        for (const FieldRecord& F : Rec.Fields)
        {
            const bool IsStatic = (F.Attrs & FIELD_ATTRIBUTE_STATIC) != 0;
            const bool IsLiteral = (F.Attrs & FIELD_ATTRIBUTE_LITERAL) != 0;
            if (bStatic)
            {
                if (IsStatic && !IsLiteral)
                    Fields.push_back(F);
            }
            else
            {
                if (!IsStatic && !IsLiteral)
                    Fields.push_back(F);
            }
        }
        if (Fields.empty())
            return;

        std::sort(Fields.begin(), Fields.end(), [](const FieldRecord& A, const FieldRecord& B) {
            return A.Offset < B.Offset;
        });

        const int32_t TotalSize = !bStatic ? (Rec.bIsValueType || Rec.bIsEnum ? Rec.ValueSize : Rec.InstanceSize) : 0;

        Out << "// " << Rec.ScriptName;
        if (bStatic)
            Out << " (static fields; offsets relative to static field data)\n";
        else
            Out << (Rec.bIsValueType || Rec.bIsEnum ? " (value type" : " (class")
                << ", size 0x" << Hex(static_cast<uint64_t>(TotalSize > 0 ? TotalSize : 0)) << ")\n";
        Out << "struct " << StructName << " {\n";

        size_t Cursor = 0;
        if (!bStatic && !Rec.bIsValueType && !Rec.bIsEnum && Rec.InstanceSize != 0)
        {
            Out << "    Il2CppObject _base; // 0x0 (object header: klass + monitor)\n";
            Cursor = sizeof(void*) * 2;
        }

        for (size_t i = 0; i < Fields.size(); ++i)
        {
            const FieldRecord& F = Fields[i];
            size_t Size = 0;
            bool bSizeKnown = false;
            if (i + 1 < Fields.size() && Fields[i + 1].Offset >= F.Offset)
            {
                Size = Fields[i + 1].Offset - F.Offset;
                bSizeKnown = true;
            }
            else if (!bStatic && TotalSize > 0 && static_cast<size_t>(TotalSize) >= F.Offset)
            {
                Size = static_cast<size_t>(TotalSize) - F.Offset;
                bSizeKnown = true;
            }

            if (F.Offset > Cursor)
            {
                const size_t Pad = F.Offset - Cursor;
                Out << "    unsigned char _pad_0x" << Hex(Cursor) << "[" << Pad << "];\n";
                Cursor = F.Offset;
            }
            else if (F.Offset < Cursor)
            {
                Out << "    // [overlap/explicit layout] 0x" << Hex(F.Offset) << ": "
                    << F.TypeName << " " << FixCName(F.Name) << "\n";
                continue;
            }

            CTypeInfo Info = CTypeFromTypeName(F.TypeName);
            const bool bPrimitive = Info.Size > 0 && (F.TypeName == "bool" || F.TypeName == "char" ||
                F.TypeName == "sbyte" || F.TypeName == "byte" || F.TypeName == "short" || F.TypeName == "ushort" ||
                F.TypeName == "int" || F.TypeName == "uint" || F.TypeName == "long" || F.TypeName == "ulong" ||
                F.TypeName == "float" || F.TypeName == "double" || F.TypeName == "IntPtr" || F.TypeName == "UIntPtr");

            if (bPrimitive && (!bSizeKnown || Size >= static_cast<size_t>(Info.Size)))
            {
                Out << "    " << Info.Type << " " << FixCName(F.Name) << "; // 0x" << Hex(F.Offset) << "\n";
                Cursor = F.Offset + static_cast<size_t>(Info.Size);
            }
            else if (!bPrimitive && Info.Size == 8 && !F.bValueType && (!bSizeKnown || Size >= 8))
            {
                Out << "    " << Info.Type << " " << FixCName(F.Name) << "; // 0x" << Hex(F.Offset) << "\n";
                Cursor = F.Offset + 8;
            }
            else if (bSizeKnown && Size > 0)
            {
                Out << "    unsigned char " << FixCName(F.Name) << "[" << Size << "]; // 0x"
                    << Hex(F.Offset) << " (" << F.TypeName << ")\n";
                Cursor = F.Offset + Size;
            }
            else
            {
                Out << "    unsigned char " << FixCName(F.Name) << "[1]; // 0x" << Hex(F.Offset)
                    << " (" << F.TypeName << ", size unknown)\n";
                Cursor = F.Offset + 1;
            }
        }

        if (!bStatic && TotalSize > 0 && static_cast<size_t>(TotalSize) > Cursor)
        {
            const size_t Tail = static_cast<size_t>(TotalSize) - Cursor;
            Out << "    unsigned char _pad_tail_0x" << Hex(Cursor) << "[" << Tail << "];\n";
        }
        Out << "};\n\n";
    }

    bool WriteIl2CppHeader(const std::string& Path, DumpContext& Ctx)
    {
        std::ofstream Out(Path, std::ios::binary | std::ios::trunc);
        if (!Out.is_open())
            return false;

        Out << "/*\n"
            << " * il2cpp.h - generated by Il2CppResolver SDK dumper (runtime API).\n"
            << " *\n"
            << " * - Parseable by IDA Pro (ida_py3.py calls parse_decls) and Ghidra.\n"
            << " * - Field structs use the real offsets reported by il2cpp_field_get_offset().\n"
            << " *   Primitives with a matching size are typed; other fields are emitted as\n"
            << " *   exact-size byte arrays (or pointer-width slots for reference types) so the\n"
            << " *   layout is byte accurate even when the API does not expose value-type sizes.\n"
            << " * - Shared primitive type names are plain C (no includes needed for IDA).\n"
            << " *\n"
            << " * Runtime API base: 0x" << Hex(static_cast<uint64_t>(Ctx.Base)) << "\n"
            << " */\n\n";

        Out << "typedef void(*Il2CppMethodPointer)();\n"
            << "struct Il2CppClass;\n"
            << "typedef struct Il2CppObject { void* klass; void* monitor; } Il2CppObject;\n"
            << "typedef struct Il2CppString { void* klass; void* monitor; int length; unsigned short chars[1]; } Il2CppString;\n"
            << "typedef struct MethodInfo { Il2CppMethodPointer methodPointer; } MethodInfo;\n\n";

        std::unordered_map<std::string, int> UsedNames;
        for (const ClassRecord& Rec : Ctx.Classes)
        {
            const std::string FieldStruct = BuildStructName(Rec, UsedNames);
            EmitFieldsStruct(Out, Ctx, Rec, FieldStruct, false);
            const std::string StaticStruct = BuildStaticStructName(Rec, UsedNames);
            EmitFieldsStruct(Out, Ctx, Rec, StaticStruct, true);
        }
        return Out.good();
    }

    // ---------------------------------------------------------------------
    // StaticClasses.h
    // ---------------------------------------------------------------------

    std::string BuildStaticClassesText(DumpContext& Ctx, size_t* OutCount)
    {
        std::string Out;
        Out += "#pragma once\n";
        Out += "// Auto-generated by Il2CppResolver SDK dumper.\n";
        Out += "// Drop this file over StaticClasses.h in the resolver tree (or include it\n";
        Out += "// after Resolver.h) and call StaticClasses::<Namespace>_<Class>().\n";
        Out += "#include \"Resolver.h\"\n\n";
        Out += "#ifndef ASURA_GET_CACHED_CLASS_TEMPLATE_DEFINED\n";
        Out += "#define ASURA_GET_CACHED_CLASS_TEMPLATE_DEFINED\n";
        Out += "template<StringLiteral Assembly, StringLiteral Namespace, StringLiteral Name>\n";
        Out += "inline Il2CppClass* GetCachedClass()\n";
        Out += "{\n";
        Out += "    static Il2CppClass* Cached = nullptr;\n";
        Out += "    if (!Cached)\n";
        Out += "    {\n";
        Out += "        std::string FullName;\n";
        Out += "        if (Namespace.Chars[0] != '\\0') { FullName = Namespace.Chars; FullName += '.'; }\n";
        Out += "        FullName += Name.Chars;\n";
        Out += "        Cached = UnityClass::FindByFullName(Assembly.Chars, FullName.c_str());\n";
        Out += "        if (!Cached) Cached = UnityClass::Find(Namespace.Chars, Name.Chars);\n";
        Out += "    }\n";
        Out += "    return Cached;\n";
        Out += "}\n";
        Out += "template<StringLiteral Namespace, StringLiteral Name>\n";
        Out += "inline Il2CppClass* GetCachedClass()\n";
        Out += "{\n";
        Out += "    static Il2CppClass* Cached = nullptr;\n";
        Out += "    if (!Cached)\n";
        Out += "    {\n";
        Out += "        std::string FullName;\n";
        Out += "        if (Namespace.Chars[0] != '\\0') { FullName = Namespace.Chars; FullName += '.'; }\n";
        Out += "        FullName += Name.Chars;\n";
        Out += "        Cached = UnityClass::FindByFullName(\"Assembly-CSharp.dll\", FullName.c_str());\n";
        Out += "        if (!Cached) Cached = UnityClass::Find(Namespace.Chars, Name.Chars);\n";
        Out += "    }\n";
        Out += "    return Cached;\n";
        Out += "}\n";
        Out += "#endif\n\n";
        Out += "namespace StaticClasses\n{\n";

        std::unordered_map<std::string, int> UsedFunctions;
        size_t Count = 0;
        for (const ClassRecord& Rec : Ctx.Classes)
        {
            std::string FuncName = SanitizeClass(Rec.Namespace.empty() ? Rec.RawDeclName
                                                                      : (Rec.Namespace + "_" + Rec.RawDeclName));
            auto It = UsedFunctions.find(FuncName);
            if (It != UsedFunctions.end())
            {
                const int Suffix = ++It->second;
                FuncName += "_" + std::to_string(Suffix);
            }
            else
            {
                UsedFunctions.emplace(FuncName, 1);
            }

            Out += "    inline Il2CppClass* " + FuncName + "() { return GetCachedClass<\""
                + Rec.ImageName + "\", \"" + Rec.Namespace + "\", \"" + Rec.RawDeclName + "\">(); }\n";
            ++Count;
        }

        Out += "}\n";
        if (OutCount)
            *OutCount = Count;
        return Out;
    }

    // ---------------------------------------------------------------------
    // TypeInfos.h: scan __DATA sections for Il2CppClass* slots
    // ---------------------------------------------------------------------

    struct DataSectionRange
    {
        uintptr_t Start = 0;
        uintptr_t End = 0;
    };

    bool CollectDataRanges(const IMemoryUtils::DyldInfo& Info, std::vector<DataSectionRange>& Ranges)
    {
        Ranges.clear();
        if (!Info.Header)
            return false;

        const mach_header_64* Header = Info.Header;
        const uint8_t* LcPtr = reinterpret_cast<const uint8_t*>(Header + 1);
        uint64_t TextVMAddr = 0;

        for (uint32_t i = 0; i < Header->ncmds; ++i)
        {
            const load_command* Lc = reinterpret_cast<const load_command*>(LcPtr);
            if (Lc->cmdsize == 0)
                break;

            if (Lc->cmd == LC_SEGMENT_64)
            {
                const segment_command_64* Seg = reinterpret_cast<const segment_command_64*>(Lc);
                const bool bIsText = SegNameEquals("__TEXT", Seg->segname);
                if (bIsText)
                {
                    TextVMAddr = Seg->vmaddr;
                }

                const bool bIsData = SegNameEquals("__DATA", Seg->segname) ||
                                     SegNameEquals("__DATA_CONST", Seg->segname) ||
                                     SegNameEquals("__DATA_DIRTY", Seg->segname);
                if (bIsData)
                {
                    const section_64* Sects = reinterpret_cast<const section_64*>(Seg + 1);
                    for (uint32_t j = 0; j < Seg->nsects; ++j)
                    {
                        const char* SectName = Sects[j].sectname;
                        if (!SegNameEquals("__data", SectName) &&
                            !SegNameEquals("__bss", SectName) &&
                            !SegNameEquals("__common", SectName))
                            continue;
                        if (Sects[j].size == 0)
                            continue;

                        // Runtime address = header + (vmaddr - __TEXT.vmaddr).
                        const uintptr_t Slide = reinterpret_cast<uintptr_t>(Header) - static_cast<uintptr_t>(TextVMAddr);
                        DataSectionRange Range;
                        Range.Start = static_cast<uintptr_t>(Sects[j].addr) + Slide;
                        Range.End = Range.Start + static_cast<size_t>(Sects[j].size);
                        if (Range.End > Range.Start)
                            Ranges.push_back(Range);
                    }
                }
            }
            LcPtr += Lc->cmdsize;
        }

        std::sort(Ranges.begin(), Ranges.end(), [](const DataSectionRange& A, const DataSectionRange& B) {
            return A.Start < B.Start;
        });
        return !Ranges.empty();
    }

    struct TypeInfoScanResult
    {
        std::vector<std::pair<std::string, uintptr_t>> Entries; // (name, RVA)
        size_t ClassesScanned = 0;
        size_t ClassesFound = 0;
    };

    TypeInfoScanResult ScanTypeInfos(DumpContext& Ctx)
    {
        TypeInfoScanResult Result;

        // Authoritative class list → pointer → legacy name.
        std::unordered_map<uintptr_t, std::string> ClassByPointer;
        std::unordered_map<std::string, int> UsedNames;
        for (const ClassRecord& Rec : Ctx.Classes)
        {
            std::string Name = SanitizeTypeInfo(Rec.LegacyName);
            auto It = UsedNames.find(Name);
            if (It != UsedNames.end())
            {
                const int Suffix = ++It->second;
                Name += "_" + std::to_string(Suffix);
            }
            else
            {
                UsedNames.emplace(Name, 1);
            }
            ClassByPointer.emplace(reinterpret_cast<uintptr_t>(Rec.Klass), Name);
        }
        Result.ClassesScanned = ClassByPointer.size();

        IMemoryUtils::DyldInfo Info = UnityFramework;
        if (!Info.Header)
            Info = IMemoryUtils::GetDyldInfo("UnityFramework");
        if (!Info.Header)
        {
            LogError("TypeInfo scan: UnityFramework image not found in dyld list.");
            return Result;
        }

        std::vector<DataSectionRange> Ranges;
        if (!CollectDataRanges(Info, Ranges))
        {
            LogError("TypeInfo scan: no __DATA/__data/__bss ranges found in UnityFramework Mach-O.");
            return Result;
        }

        std::unordered_set<uintptr_t> SeenClasses;
        std::map<std::string, uintptr_t> Found;

        const size_t ChunkSize = 1 << 20; // 1 MiB
        std::vector<uint8_t> Buffer(ChunkSize);

        for (const DataSectionRange& Range : Ranges)
        {
            uintptr_t Addr = (Range.Start + sizeof(uintptr_t) - 1) & ~(sizeof(uintptr_t) - 1);
            const uintptr_t AlignedEnd = Range.End & ~(sizeof(uintptr_t) - 1);
            while (Addr + sizeof(uintptr_t) <= AlignedEnd)
            {
                size_t Size = std::min<size_t>(ChunkSize, static_cast<size_t>(AlignedEnd - Addr));
                Size &= ~(sizeof(uintptr_t) - 1);
                if (!ReadProcessMemory(Addr, Buffer.data(), Size))
                {
                    // Skip unreadable pages instead of abandoning the whole range.
                    Addr += 0x4000; // arm64 page size
                    continue;
                }

                for (size_t Off = 0; Off + sizeof(uintptr_t) <= Size; Off += sizeof(uintptr_t))
                {
                    uintptr_t Value = 0;
                    memcpy(&Value, Buffer.data() + Off, sizeof(Value));
                    if (Value == 0)
                        continue;

                    auto It = ClassByPointer.find(Value);
                    if (It == ClassByPointer.end())
                        continue;
                    if (!SeenClasses.insert(Value).second)
                        continue;

                    const uintptr_t SlotAddr = Addr + Off;
                    const uint64_t Rva = static_cast<uint64_t>(SlotAddr) -
                                         static_cast<uint64_t>(reinterpret_cast<uintptr_t>(Info.Header));
                    Found.emplace(It->second, Rva);
                }
                Addr += Size;
            }
        }

        for (const auto& Entry : Found)
            Result.Entries.emplace_back(Entry.first, Entry.second);
        Result.ClassesFound = Result.Entries.size();
        return Result;
    }

    std::string BuildTypeInfosText(const TypeInfoScanResult& Scan, size_t* OutCount)
    {
        std::string Out;
        Out += "#pragma once\n";
        Out += "#include <cstdint>\n\n";
        Out += "// Auto-generated by Il2CppResolver SDK dumper.\n";
        Out += "// RVA of each Il2CppClass* slot found in UnityFramework __DATA sections,\n";
        Out += "// relative to the image header (use with IMemoryUtils / UnityFramework).\n";
        char Summary[160];
        snprintf(Summary, sizeof(Summary), "// Matched %zu of %zu dumped classes.\n\n",
                 Scan.ClassesFound, Scan.ClassesScanned);
        Out += Summary;
        Out += "namespace TypeInfos\n{\n";
        for (const auto& Entry : Scan.Entries)
        {
            Out += "    constexpr uintptr_t " + Entry.first + "_TypeInfo = 0x" + Hex(Entry.second) + ";\n";
        }
        Out += "}\n";
        if (OutCount)
            *OutCount = Scan.Entries.size();
        return Out;
    }

    // ---------------------------------------------------------------------
    // API setup / reset helpers
    // ---------------------------------------------------------------------

    void ResetGlobalState()
    {
        if (g_LogFile.is_open())
            g_LogFile.close();
        g_LogPath.clear();
    }

    bool EnsureThreadAttached()
    {
        if (!SdkApi.DomainGet || !SdkApi.ThreadAttach)
            return true;
        void* Domain = SdkApi.DomainGet();
        if (!Domain)
            return false;
        SdkApi.ThreadAttach(Domain);
        return true;
    }

    void FillImageListPlaceholder(std::ofstream& Out, const std::vector<ImageRecord>& Images)
    {
        for (size_t i = 0; i < Images.size(); ++i)
            Out << "// Image " << i << ": " << Images[i].Name << "\n";
    }
}

// =========================================================================
// Public API
// =========================================================================

namespace SdkDump
{
    std::string DefaultOutputDir()
    {
        const char* Env = getenv("IL2CPP_SDK_DUMP_DIR");
        if (Env && *Env)
            return Env;
        return GetDocumentsPath() + "/Il2CppSDK";
    }

    bool ResolveApi()
    {
        if (SdkApi.DomainGet && SdkApi.DomainGetAssemblies && SdkApi.AssemblyGetImage &&
            SdkApi.ImageGetName && SdkApi.ClassGetName && SdkApi.ClassGetNamespace &&
            SdkApi.ClassGetFields && SdkApi.ClassGetMethods && SdkApi.FieldGetName &&
            SdkApi.FieldGetType && SdkApi.FieldGetOffset && SdkApi.MethodGetName &&
            SdkApi.MethodGetReturnType &&
            ((SdkApi.ImageGetClass && SdkApi.ImageGetClassCount) || SdkApi.ClassForEach))
        {
            return true;
        }

        if (!Globals.GameBase)
        {
            LogError("ResolveApi: Globals.GameBase is null; call Il2CppResolver::Init() first.");
            return false;
        }

        // Core exports (some are already resolved by Init(), re-resolving is cheap).
        BindExport(SdkApi.DomainGet, "il2cpp_domain_get");
        BindExport(SdkApi.DomainGetAssemblies, "il2cpp_domain_get_assemblies");
        BindExport(SdkApi.AssemblyGetImage, "il2cpp_assembly_get_image");
        BindExport(SdkApi.ImageGetName, "il2cpp_image_get_name");
        BindExport(SdkApi.ImageGetClassCount, "il2cpp_image_get_class_count");
        BindExport(SdkApi.ImageGetClass, "il2cpp_image_get_class");
        BindExport(SdkApi.ClassForEach, "il2cpp_class_for_each");

        BindExport(SdkApi.ClassGetName, "il2cpp_class_get_name");
        BindExport(SdkApi.ClassGetNamespace, "il2cpp_class_get_namespace");
        BindExport(SdkApi.ClassGetFlags, "il2cpp_class_get_flags");
        BindExport(SdkApi.ClassGetParent, "il2cpp_class_get_parent");
        BindExport(SdkApi.ClassGetDeclaringType, "il2cpp_class_get_declaring_type");
        BindExport(SdkApi.ClassGetInterfaces, "il2cpp_class_get_interfaces");
        BindExport(SdkApi.ClassGetFields, "il2cpp_class_get_fields");
        BindExport(SdkApi.ClassGetMethods, "il2cpp_class_get_methods");
        BindExport(SdkApi.ClassGetProperties, "il2cpp_class_get_properties");
        BindExport(SdkApi.ClassGetEvents, "il2cpp_class_get_events");
        BindExport(SdkApi.ClassGetNestedTypes, "il2cpp_class_get_nested_types");
        BindExport(SdkApi.ClassIsEnum, "il2cpp_class_is_enum");
        BindExport(SdkApi.ClassIsValueType, "il2cpp_class_is_valuetype");
        BindExport(SdkApi.ClassIsInterface, "il2cpp_class_is_interface");
        BindExport(SdkApi.ClassEnumBaseType, "il2cpp_class_enum_basetype");
        BindExport(SdkApi.ClassFromType, "il2cpp_class_from_il2cpp_type");
        BindExport(SdkApi.ClassGetType, "il2cpp_class_get_type");
        BindExport(SdkApi.ClassGetImage, "il2cpp_class_get_image");
        BindExport(SdkApi.ClassInstanceSize, "il2cpp_class_instance_size");
        BindExport(SdkApi.ClassValueSize, "il2cpp_class_value_size");
        BindExport(SdkApi.ClassGetTypeToken, "il2cpp_class_get_type_token");

        BindExport(SdkApi.FieldGetName, "il2cpp_field_get_name");
        BindExport(SdkApi.FieldGetType, "il2cpp_field_get_type");
        BindExport(SdkApi.FieldGetFlags, "il2cpp_field_get_flags");
        BindExport(SdkApi.FieldGetOffset, "il2cpp_field_get_offset");
        BindExport(SdkApi.FieldStaticGetValue, "il2cpp_field_static_get_value");

        BindExport(SdkApi.MethodGetName, "il2cpp_method_get_name");
        BindExport(SdkApi.MethodGetFlags, "il2cpp_method_get_flags");
        BindExport(SdkApi.MethodGetParamCount, "il2cpp_method_get_param_count");
        BindExport(SdkApi.MethodGetParam, "il2cpp_method_get_param");
        BindExport(SdkApi.MethodGetParamName, "il2cpp_method_get_param_name");
        BindExport(SdkApi.MethodGetReturnType, "il2cpp_method_get_return_type");
        BindExport(SdkApi.MethodGetToken, "il2cpp_method_get_token");

        BindExport(SdkApi.PropertyGetName, "il2cpp_property_get_name");
        BindExport(SdkApi.PropertyGetGetMethod, "il2cpp_property_get_get_method");
        BindExport(SdkApi.PropertyGetSetMethod, "il2cpp_property_get_set_method");

        BindExport(SdkApi.EventGetName, "il2cpp_event_get_name");
        BindExport(SdkApi.EventGetAddMethod, "il2cpp_event_get_add_method");
        BindExport(SdkApi.EventGetRemoveMethod, "il2cpp_event_get_remove_method");
        BindExport(SdkApi.EventGetRaiseMethod, "il2cpp_event_get_raise_method");

        // NOTE: il2cpp_type_get_name is deliberately not resolved/used (see TypeResolver::NameOf).
        BindExport(SdkApi.TypeIsByref, "il2cpp_type_is_byref");
        BindExport(SdkApi.TypeGetAttrs, "il2cpp_type_get_attrs");

        BindExport(SdkApi.StringLength, "il2cpp_string_length");
        BindExport(SdkApi.StringChars, "il2cpp_string_chars");
        BindExport(SdkApi.Free, "il2cpp_free");
        BindExport(SdkApi.ThreadAttach, "il2cpp_thread_attach");
        BindExport(SdkApi.ThreadDetach, "il2cpp_thread_detach");
        BindExport(SdkApi.IsVmThread, "il2cpp_is_vm_thread");
        BindExport(SdkApi.IsDebuggerAttached, "il2cpp_is_debugger_attached");

        struct RequiredEntry { const void* Ptr; const char* Name; bool bCore; };
        const RequiredEntry Required[] = {
            { reinterpret_cast<const void*>(SdkApi.DomainGet), "il2cpp_domain_get", true },
            { reinterpret_cast<const void*>(SdkApi.DomainGetAssemblies), "il2cpp_domain_get_assemblies", true },
            { reinterpret_cast<const void*>(SdkApi.AssemblyGetImage), "il2cpp_assembly_get_image", true },
            { reinterpret_cast<const void*>(SdkApi.ImageGetName), "il2cpp_image_get_name", true },
            { reinterpret_cast<const void*>(SdkApi.ClassGetName), "il2cpp_class_get_name", true },
            { reinterpret_cast<const void*>(SdkApi.ClassGetNamespace), "il2cpp_class_get_namespace", true },
            { reinterpret_cast<const void*>(SdkApi.ClassGetFields), "il2cpp_class_get_fields", true },
            { reinterpret_cast<const void*>(SdkApi.ClassGetMethods), "il2cpp_class_get_methods", true },
            { reinterpret_cast<const void*>(SdkApi.FieldGetName), "il2cpp_field_get_name", true },
            { reinterpret_cast<const void*>(SdkApi.FieldGetType), "il2cpp_field_get_type", true },
            { reinterpret_cast<const void*>(SdkApi.FieldGetOffset), "il2cpp_field_get_offset", true },
            { reinterpret_cast<const void*>(SdkApi.MethodGetName), "il2cpp_method_get_name", true },
            { reinterpret_cast<const void*>(SdkApi.MethodGetParamCount), "il2cpp_method_get_param_count", true },
            { reinterpret_cast<const void*>(SdkApi.MethodGetParam), "il2cpp_method_get_param", true },
            { reinterpret_cast<const void*>(SdkApi.MethodGetReturnType), "il2cpp_method_get_return_type", true },
        };

        bool bOk = true;
        for (const RequiredEntry& Entry : Required)
        {
            if (!Entry.Ptr)
            {
                LogError("ResolveApi: missing required export %s", Entry.Name);
                bOk = false;
            }
        }

        if (!(SdkApi.ImageGetClass && SdkApi.ImageGetClassCount) &&
            !(SdkApi.ClassForEach && SdkApi.ClassGetImage))
        {
            LogError("ResolveApi: missing class enumeration exports "
                     "(need il2cpp_image_get_class + il2cpp_image_get_class_count, "
                     "or il2cpp_class_for_each + il2cpp_class_get_image).");
            bOk = false;
        }
        return bOk;
    }

    bool Run(const Options& InOptions, Stats* StatsOut)
    {
        Options Options = InOptions;
        if (Options.outputDir.empty())
            Options.outputDir = DefaultOutputDir();

        ResetGlobalState();
        g_LogPath = Options.outputDir + "/dump.log";

        if (!EnsureDirectory(Options.outputDir))
        {
            LOG_ERROR("SDK dump: cannot create output directory: %{public}s", Options.outputDir.c_str());
            return false;
        }
        if (Options.writePerAssembly && !EnsureDirectory(Options.outputDir + "/Assembly"))
        {
            LOG_ERROR("SDK dump: cannot create Assembly directory under %{public}s", Options.outputDir.c_str());
            return false;
        }

        g_LogFile.open(g_LogPath, std::ios::binary | std::ios::trunc);
        LogInfo("Il2CppResolver SDK dump starting. output=%s", Options.outputDir.c_str());

        if (!ResolveApi())
        {
            LogError("SDK dump aborted: required IL2CPP exports are missing.");
            if (StatsOut)
                *StatsOut = Stats{};
            return false;
        }

        DumpContext Ctx;
        Ctx.Options = Options;
        Ctx.bHaveClassFlags = SdkApi.ClassGetFlags != nullptr;
        Ctx.bHaveTypeName = false; // class-based names only (see TypeResolver::NameOf)

        // Image base for RVA computation.
        if (UnityFramework.Header)
        {
            Ctx.Base = reinterpret_cast<uintptr_t>(UnityFramework.Header);
            Ctx.bHaveBase = true;
        }
        else if (SdkApi.DomainGet)
        {
            Dl_info Info{};
            if (dladdr(reinterpret_cast<void*>(SdkApi.DomainGet), &Info) && Info.dli_fbase)
            {
                Ctx.Base = reinterpret_cast<uintptr_t>(Info.dli_fbase);
                Ctx.bHaveBase = true;
            }
        }
        LogInfo("Module base: 0x%s (haveBase=%d), type_names=class_from_type fallback",
                Hex(static_cast<uint64_t>(Ctx.Base)).c_str(),
                Ctx.bHaveBase ? 1 : 0);

        if (!EnsureThreadAttached())
        {
            LogError("SDK dump aborted: IL2CPP domain is not available.");
            if (StatsOut)
                *StatsOut = Ctx.Stats;
            return false;
        }

        LogInfo("Enumerating assemblies/classes via il2cpp_* API...");
        if (!EnumerateClasses(Ctx))
        {
            LogError("SDK dump aborted: class enumeration failed.");
            if (StatsOut)
                *StatsOut = Ctx.Stats;
            return false;
        }
        Ctx.Stats.images = Ctx.Images.size();
        Ctx.Stats.classes = Ctx.Classes.size();
        LogInfo("Found %zu images, %zu classes.", Ctx.Images.size(), Ctx.Classes.size());

        // ---- dump.cs + per-assembly .cs ---------------------------------
        std::ofstream DumpCs;
        if (Options.writeDumpCs)
        {
            DumpCs.open(Options.outputDir + "/dump.cs", std::ios::binary | std::ios::trunc);
            if (!DumpCs.is_open())
            {
                LogError("Cannot open %s/dump.cs for writing.", Options.outputDir.c_str());
                if (StatsOut)
                    *StatsOut = Ctx.Stats;
                return false;
            }
            DumpCs << "// Generated by Il2CppResolver SDK dumper (runtime il2cpp_* API)\n";
            DumpCs << "// Module base: 0x" << Hex(static_cast<uint64_t>(Ctx.Base))
                   << "  Images: " << Ctx.Images.size()
                   << "  Classes: " << Ctx.Classes.size() << "\n\n";
            FillImageListPlaceholder(DumpCs, Ctx.Images);
        }

        for (size_t ImageIdx = 0; ImageIdx < Ctx.Images.size(); ++ImageIdx)
        {
            const ImageRecord& Image = Ctx.Images[ImageIdx];
            std::ofstream AsmOut;
            if (Options.writePerAssembly)
            {
                std::string SafeImageName = Image.Name;
                std::replace(SafeImageName.begin(), SafeImageName.end(), '/', '_');
                std::replace(SafeImageName.begin(), SafeImageName.end(), '\\', '_');
                AsmOut.open(Options.outputDir + "/Assembly/" + SafeImageName + ".cs",
                            std::ios::binary | std::ios::trunc);
                if (AsmOut.is_open())
                {
                    AsmOut << "// Generated by Il2CppResolver SDK dumper (runtime il2cpp_* API)\n";
                    AsmOut << "// Image: " << Image.Name << "\n";
                }
            }

            const std::string ImageHeader = "\n// Dll : " + Image.Name + "\n";
            if (DumpCs.is_open())
                DumpCs << ImageHeader;
            if (AsmOut.is_open())
                AsmOut << ImageHeader;

            LogInfo("Dumping image %zu/%zu: %s (%zu classes)", ImageIdx + 1, Ctx.Images.size(),
                    Image.Name.c_str(), Image.ClassIndices.size());

            auto DumpOneClass = [&](size_t ClassIdx)
            {
                ClassRecord& Rec = Ctx.Classes[ClassIdx];
                CollectClassMembers(Ctx, Rec);
                const std::string ClassText = BuildClassText(Ctx, Rec);
                CollectScriptMethods(Ctx, Rec);
                if (DumpCs.is_open())
                    DumpCs << ClassText;
                if (AsmOut.is_open())
                    AsmOut << ClassText;

                // il2cpp.h only needs the field list (names/offsets/types).
                // Releasing method/property/event records per class keeps
                // peak memory low for huge games (30k+ classes in one image).
                Rec.Methods.clear();
                Rec.Methods.shrink_to_fit();
                Rec.Properties.clear();
                Rec.Properties.shrink_to_fit();
                Rec.Events.clear();
                Rec.Events.shrink_to_fit();
            };

            for (size_t ClassIdx : Image.ClassIndices)
            {
#if defined(__cpp_exceptions)
                try
                {
                    DumpOneClass(ClassIdx);
                }
                catch (...)
                {
                    Ctx.Stats.errors++;
                    LogError("Exception while dumping class %s", Ctx.Classes[ClassIdx].ScriptName.c_str());
                }
#else
                // Builds compiled with -fno-exceptions (common for tweaks)
                // cannot catch C++ exceptions; every API pointer is validated
                // before use so a dump continues without this guard.
                DumpOneClass(ClassIdx);
#endif
            }

            if (AsmOut.is_open())
                AsmOut.close();
        }
        if (DumpCs.is_open())
            DumpCs.close();

        // ---- script.json ------------------------------------------------
        if (Options.writeScriptJson)
        {
            if (WriteScriptJson(Options.outputDir + "/script.json", Ctx))
                LogInfo("script.json: %zu methods, %zu unique addresses.", Ctx.ScriptMethods.size(),
                        Ctx.ScriptAddressesSet.size());
            else
            {
                Ctx.Stats.errors++;
                LogError("Failed to write script.json");
            }
        }

        if (Options.writeStringLiteralJson)
        {
            // The runtime API has no accessor for the string-literal table.
            if (!WriteTextFile(Options.outputDir + "/stringliteral.json", "[]\n"))
            {
                Ctx.Stats.errors++;
                LogError("Failed to write stringliteral.json");
            }
        }

        if (Options.writeIl2CppHeader)
        {
            if (WriteIl2CppHeader(Options.outputDir + "/il2cpp.h", Ctx))
                LogInfo("il2cpp.h written.");
            else
            {
                Ctx.Stats.errors++;
                LogError("Failed to write il2cpp.h");
            }
        }

        if (Options.writeIdaScript)
            WriteTextFile(Options.outputDir + "/ida_py3.py", kIdaScript);

        // ---- StaticClasses.h -------------------------------------------
        if (Options.writeStaticClasses)
        {
            size_t Count = 0;
            const std::string Text = BuildStaticClassesText(Ctx, &Count);
            if (WriteTextFile(Options.outputDir + "/StaticClasses.h", Text))
            {
                Ctx.Stats.staticClasses = Count;
                LogInfo("StaticClasses.h: %zu class getters.", Count);
            }
            else
            {
                Ctx.Stats.errors++;
                LogError("Failed to write StaticClasses.h");
            }
        }

        // ---- TypeInfos.h -------------------------------------------------
        if (Options.writeTypeInfos)
        {
            const TypeInfoScanResult Scan = ScanTypeInfos(Ctx);
            size_t Count = 0;
            const std::string Text = BuildTypeInfosText(Scan, &Count);
            if (WriteTextFile(Options.outputDir + "/TypeInfos.h", Text))
            {
                Ctx.Stats.typeInfos = Count;
                LogInfo("TypeInfos.h: matched %zu / %zu classes in __DATA.", Scan.ClassesFound, Scan.ClassesScanned);
            }
            else
            {
                Ctx.Stats.errors++;
                LogError("Failed to write TypeInfos.h");
            }
        }

        // ---- summary -----------------------------------------------------
        {
            std::string Summary;
            Summary.reserve(512);
            char Buf[256];
            snprintf(Buf, sizeof(Buf),
                     "images=%zu classes=%zu fields=%zu methods=%zu properties=%zu events=%zu "
                     "scriptMethods=%zu typeInfos=%zu staticClasses=%zu errors=%zu",
                     Ctx.Stats.images, Ctx.Stats.classes, Ctx.Stats.fields, Ctx.Stats.methods,
                     Ctx.Stats.properties, Ctx.Stats.events, Ctx.Stats.scriptMethods,
                     Ctx.Stats.typeInfos, Ctx.Stats.staticClasses, Ctx.Stats.errors);
            Summary = Buf;
            LogInfo("SDK dump finished: %s", Summary.c_str());
            LogInfo("Output directory: %s", Options.outputDir.c_str());
        }

        if (StatsOut)
            *StatsOut = Ctx.Stats;
        g_LogFile.close();
        return true;
    }

    bool DumpTypeInfos(const std::string& OutputFile)
    {
        const std::string Path = OutputFile.empty() ? (GetDocumentsPath() + "/TypeInfos.h") : OutputFile;
        DumpContext Ctx;
        if (!ResolveApi() || !EnsureThreadAttached() || !EnumerateClasses(Ctx))
            return false;
        const TypeInfoScanResult Scan = ScanTypeInfos(Ctx);
        size_t Count = 0;
        const std::string Text = BuildTypeInfosText(Scan, &Count);
        return WriteTextFile(Path, Text);
    }

    bool DumpStaticClasses(const std::string& OutputFile)
    {
        const std::string Path = OutputFile.empty() ? (GetDocumentsPath() + "/StaticClasses.h") : OutputFile;
        DumpContext Ctx;
        if (!ResolveApi() || !EnsureThreadAttached() || !EnumerateClasses(Ctx))
            return false;
        size_t Count = 0;
        const std::string Text = BuildStaticClassesText(Ctx, &Count);
        return WriteTextFile(Path, Text);
    }
}

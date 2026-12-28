//
//  Helpers.h
//  Asura
//
//  Created by Euclid Jan Guillermo on 2/5/26.
//
//  Shared helpers for the SDK dumper. Kept dependency-light (no Foundation) so
//  the same code can be compiled and unit-tested on the host.
//

#pragma once

#include "../Utils/Memory.h"

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <set>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <sys/types.h>
#include <vector>

struct MemRange
{
    uintptr_t start = 0;
    uintptr_t end = 0;
    uintptr_t headerOffset = 0;
};

// <container>/Documents. On iOS the app sandbox HOME is the container root, so
// this resolves to the app's Documents directory (visible in Filza).
inline std::string GetDocumentsPath()
{
    const char* home = getenv("HOME");
    if (!home || !*home)
        home = "/tmp";
    return std::string(home) + "/Documents";
}

inline bool EnsureDirectory(const std::string& path)
{
    if (path.empty())
        return false;

    std::string current;
    current.reserve(path.size());
    for (size_t i = 0; i < path.size(); ++i)
    {
        const char c = path[i];
        current.push_back(c);
        if (c != '/' || current.size() <= 1)
            continue;

        // Skip the trailing slash while creating intermediate directories.
        std::string dir = current.substr(0, current.size() - 1);
        if (dir.empty())
            continue;
        if (mkdir(dir.c_str(), 0755) != 0 && errno != EEXIST)
        {
            // A component may already exist as a file; report failure below.
            struct stat st{};
            if (stat(dir.c_str(), &st) != 0 || !S_ISDIR(st.st_mode))
                return false;
        }
    }

    if (mkdir(path.c_str(), 0755) != 0 && errno != EEXIST)
    {
        struct stat st{};
        if (stat(path.c_str(), &st) != 0 || !S_ISDIR(st.st_mode))
            return false;
    }
    return true;
}

inline bool DumpToFile(const char* FileName, const std::vector<std::string>& Data)
{
    if (!FileName || !*FileName)
        return false;

    const std::string Path = GetDocumentsPath() + "/" + FileName;
    std::ofstream File(Path, std::ios::binary | std::ios::trunc);
    if (!File.is_open())
        return false;

    for (const std::string& Line : Data)
        File << Line;
    return File.good();
}

inline std::string ToHex(uintptr_t value)
{
    std::stringstream ss;
    ss << std::hex << value;
    return ss.str();
}

inline bool SegNameEquals(const char* target, const char* source)
{
    return strncmp(target, source, 16) == 0;
}

// Replaces characters that cannot appear in a C++ identifier.
inline std::string SanitizeTypeInfo(std::string name)
{
    // 1. Explicitly handle arrays so they don't look like duplicates.
    //    "Camera[]" -> "Camera_Array"
    size_t pos = 0;
    while ((pos = name.find("[]", pos)) != std::string::npos)
    {
        name.replace(pos, 2, "_Array");
        pos += 6; // Move past replacement
    }

    // 2. Replace bad chars
    std::replace(name.begin(), name.end(), '.', '_');
    std::replace(name.begin(), name.end(), '/', '_');
    std::replace(name.begin(), name.end(), '`', '_');
    std::replace(name.begin(), name.end(), ' ', '_');
    std::replace(name.begin(), name.end(), '<', '_');
    std::replace(name.begin(), name.end(), '>', '_');
    std::replace(name.begin(), name.end(), ',', '_');

    // Remove pointer stars if any
    name.erase(std::remove(name.begin(), name.end(), '*'), name.end());

    return name;
}

inline bool IsCppKeyword(const std::string& word)
{
    static const char* const kKeywords[] = {
        "alignas", "alignof", "and", "and_eq", "asm", "auto", "bitand", "bitor",
        "bool", "break", "case", "catch", "char", "char8_t", "char16_t", "char32_t",
        "class", "compl", "concept", "const", "consteval", "constexpr", "constinit",
        "const_cast", "continue", "co_await", "co_return", "co_yield", "decltype",
        "default", "delete", "do", "double", "dynamic_cast", "else", "enum",
        "explicit", "export", "extern", "false", "float", "for", "friend", "goto",
        "if", "inline", "int", "long", "mutable", "namespace", "new", "noexcept",
        "not", "not_eq", "nullptr", "operator", "or", "or_eq", "private",
        "protected", "public", "register", "reinterpret_cast", "requires", "return",
        "short", "signed", "sizeof", "static", "static_assert", "static_cast",
        "struct", "switch", "template", "this", "thread_local", "throw", "true",
        "try", "typedef", "typeid", "typename", "union", "unsigned", "using",
        "virtual", "void", "volatile", "wchar_t", "while", "xor", "xor_eq"
    };
    for (const char* kw : kKeywords)
    {
        if (word == kw)
            return true;
    }
    return false;
}

inline std::string SanitizeClass(std::string name)
{
    std::string result;
    result.reserve(name.size() + 1);
    for (unsigned char c : name)
    {
        if (std::isalnum(c) || c == '_')
            result += static_cast<char>(c);
        else
            result += '_';
    }
    if (result.empty())
        result = "_Class";
    if (std::isdigit(static_cast<unsigned char>(result[0])) || IsCppKeyword(result))
        result = "_" + result;
    return result;
}

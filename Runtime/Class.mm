//
//  Class.mm
//  Asura
//
//  Created by Eux on 1/21/26.
//

#include "Class.h"
#include "Image.h"

namespace
{
    // Name/declaring-type accessors resolved lazily through ResolveExport(), so
    // FindByFullName() does not depend on the Il2CppClass struct layout (and
    // ROT-obfuscated builds are handled as well).
    struct ClassNameApis
    {
        const char* (*GetName)(void*) = nullptr;
        const char* (*GetNamespace)(void*) = nullptr;
        void* (*GetDeclaringType)(void*) = nullptr;
    };

    const ClassNameApis& GetClassNameApis()
    {
        static ClassNameApis s_Apis;
        static bool s_Tried = false;
        if (!s_Tried)
        {
            s_Tried = true;
            s_Apis.GetName = reinterpret_cast<const char* (*)(void*)>(
                Il2CppResolver::ResolveExport("il2cpp_class_get_name"));
            s_Apis.GetNamespace = reinterpret_cast<const char* (*)(void*)>(
                Il2CppResolver::ResolveExport("il2cpp_class_get_namespace"));
            s_Apis.GetDeclaringType = reinterpret_cast<void* (*)(void*)>(
                Il2CppResolver::ResolveExport("il2cpp_class_get_declaring_type"));
        }
        return s_Apis;
    }

    std::string ClassMetadataFullName(Il2CppClass* klass, const ClassNameApis& Apis)
    {
        std::vector<std::string> Parts;
        Il2CppClass* Current = klass;
        Il2CppClass* Top = klass;
        int Guard = 0;
        while (Current && Guard++ < 64)
        {
            const char* RawName = Apis.GetName ? Apis.GetName(Current) : nullptr;
            Parts.push_back(RawName ? RawName : "");
            if (!Apis.GetDeclaringType)
                break;
            void* Next = Apis.GetDeclaringType(Current);
            if (!Next || Next == Current)
                break;
            Current = reinterpret_cast<Il2CppClass*>(Next);
            Top = Current;
        }
        std::reverse(Parts.begin(), Parts.end());

        std::string Full;
        const char* Namespace = (Top && Apis.GetNamespace) ? Apis.GetNamespace(Top) : nullptr;
        if (Namespace && Namespace[0] != '\0')
            Full = std::string(Namespace) + ".";
        for (size_t i = 0; i < Parts.size(); ++i)
        {
            if (i)
                Full += ".";
            Full += Parts[i];
        }
        return Full;
    }
}

void UnityClass::FetchFields(Il2CppClass* m_pClass, std::vector<Il2CppFieldInfo*>* m_pVector, void* m_pFieldIterator)
{
    m_pVector->clear();

    while (1)
    {
        Il2CppFieldInfo* m_pField = GetFields(m_pClass, &m_pFieldIterator);
        if (!m_pField)
            break;

        m_pVector->emplace_back(m_pField);
    }
}

void UnityClass::FetchMethods(Il2CppClass* m_pClass, std::vector<Il2CppMethodInfo*>* m_pVector, void* m_pMethodIterator)
{
    m_pVector->clear();

    while (1)
    {
        Il2CppMethodInfo* m_pMethod = GetMethods(m_pClass, &m_pMethodIterator);
        if (!m_pMethod)
            break;

        m_pVector->emplace_back(m_pMethod);
    }
}

Il2CppClass* UnityClass::Find(const char* m_pName)
{
    if (!m_pName || !*m_pName)
        return nullptr;

    size_t m_sAssembliesCount = 0U;
    Il2CppAssembly** m_pAssemblies = Domain::GetAssemblies(&m_sAssembliesCount);
    if (!m_pAssemblies || 0U >= m_sAssembliesCount) return nullptr;

    const char* m_pNameSpaceEnd = strrchr(m_pName, '.');
    char m_pNameSpaceBuffer[1024];

    if (m_pNameSpaceEnd)
    {
        size_t m_uNamespaceSize = (size_t)(m_pNameSpaceEnd - m_pName);
        if (m_uNamespaceSize >= sizeof(m_pNameSpaceBuffer))
            m_uNamespaceSize = sizeof(m_pNameSpaceBuffer) - 1;

        memcpy(m_pNameSpaceBuffer, m_pName, m_uNamespaceSize);
        m_pNameSpaceBuffer[m_uNamespaceSize] = '\0';

        m_pName = m_pNameSpaceEnd + 1;
    }
    else
    {
        m_pNameSpaceBuffer[0] = '\0';
    }


    Il2CppClass* m_pClassReturn = nullptr;
    for (size_t i = 0U; m_sAssembliesCount > i; ++i)
    {
        Il2CppAssembly* m_pAssembly = m_pAssemblies[i];
        if (!m_pAssembly || !m_pAssembly->m_pImage) continue;

        m_pClassReturn = GetFromName(m_pAssembly->m_pImage, m_pNameSpaceBuffer, m_pName);
        if (m_pClassReturn) break;
    }

    return m_pClassReturn;
}

Il2CppClass* UnityClass::Find(const char* m_pNamespace, const char* m_pName)
{
    if (!m_pName)
        return nullptr;

    size_t m_sAssembliesCount = 0;
    Il2CppAssembly** m_pAssemblies = Domain::GetAssemblies(&m_sAssembliesCount);
    if (!m_pAssemblies || m_sAssembliesCount == 0) return nullptr;

    for (size_t i = 0; i < m_sAssembliesCount; ++i)
    {
        Il2CppAssembly* m_pAssembly = m_pAssemblies[i];
        if (!m_pAssembly || !m_pAssembly->m_pImage) continue;

        // Try to get the class from this assembly
        Il2CppClass* m_pClass = GetFromName(m_pAssembly->m_pImage, m_pNamespace, m_pName);
        if (m_pClass)
            return m_pClass;
    }

    return nullptr;
}

Il2CppClass* UnityClass::FindByFullName(const char* m_pModuleName, const char* m_pFullName)
{
    if (!m_pFullName || !*m_pFullName)
        return nullptr;
    if (!Functions.ImageGetClass || !Functions.ImageGetClassCount)
        return nullptr;

    size_t m_sAssembliesCount = 0U;
    Il2CppAssembly** m_pAssemblies = Domain::GetAssemblies(&m_sAssembliesCount);
    if (!m_pAssemblies || m_sAssembliesCount == 0U)
        return nullptr;

    const ClassNameApis& Apis = GetClassNameApis();
    if (!Apis.GetName)
        return nullptr;
    const bool bRestrictToModule = m_pModuleName && *m_pModuleName;

    // Pass 0: matching image only. Pass 1: all images (fallback when the
    // assembly name is stale or empty).
    for (int Pass = 0; Pass < 2; ++Pass)
    {
        for (size_t i = 0; i < m_sAssembliesCount; ++i)
        {
            Il2CppAssembly* m_pAssembly = m_pAssemblies[i];
            if (!m_pAssembly || !m_pAssembly->m_pImage)
                continue;

            Il2CppImage* m_pImage = m_pAssembly->m_pImage;
            if (Pass == 0 && bRestrictToModule)
            {
                const char* ImageName = Functions.ImageGetName ? Functions.ImageGetName(m_pImage) : m_pImage->m_pName;
                if (!Image::NameMatches(ImageName, m_pModuleName))
                    continue;
            }

            const size_t m_sClassesCount = Functions.ImageGetClassCount(m_pImage);
            for (size_t j = 0; j < m_sClassesCount; ++j)
            {
                Il2CppClass* m_pClass = Functions.ImageGetClass(m_pImage, j);
                if (!m_pClass)
                    continue;
                const std::string Full = ClassMetadataFullName(m_pClass, Apis);
                if (UTF8Utils::Strcmp(Full.c_str(), m_pFullName) == 0)
                    return m_pClass;
            }
        }
        if (!bRestrictToModule)
            break;
    }
    return nullptr;
}

void* UnityClass::GetMethodPointer(const char* m_pClassName, const char* m_pMethodName, std::initializer_list<const char*> m_vNames)
{
    if (!m_pClassName || !m_pMethodName)
        return nullptr;

    Il2CppClass* m_pClass = Find(m_pClassName);
    if (!m_pClass)
        return nullptr;

    int m_iNamesCount = static_cast<int>(m_vNames.size());
    if (m_iNamesCount <= 0)
        return nullptr;
    const char** m_pNames = const_cast<const char**>(m_vNames.begin());

    void* m_pMethodIterator = nullptr;
    while (1)
    {
        Il2CppMethodInfo* m_pMethod = GetMethods(m_pClass, &m_pMethodIterator);
        if (!m_pMethod)
            break;

        if (!m_pMethod->m_pName || UTF8Utils::Strcmp(m_pMethod->m_pName, m_pMethodName) != 0)
            continue;

        // Preferred path: ask the runtime for the parameter names. This works
        // for every Unity version and avoids reading version-specific
        // Il2CppMethodInfo::parameters layouts.
        if (Functions.MethodGetParamName)
        {
            bool m_bMatch = true;
            for (int i = 0; i < m_iNamesCount; ++i)
            {
                const char* m_pParamName = Functions.MethodGetParamName(m_pMethod, static_cast<uint32_t>(i));
                if (!m_pParamName || UTF8Utils::Strcmp(m_pParamName, m_pNames[i]) != 0)
                {
                    m_bMatch = false;
                    break;
                }
            }
            if (m_bMatch)
                return m_pMethod->m_pMethodPointer;
            continue;
        }

        #ifdef UNITY_VERSION_2022_3_8F1
        Il2CppType** m_pCurrentParameterTypes = m_pMethod->m_pParameters;
        if (!m_pCurrentParameterTypes)
            continue;

        for (size_t i = 0; i < m_pMethod->m_uArgsCount && i < (size_t)m_iNamesCount; ++i)
        {
            Il2CppType* m_pCurrentParameterType = m_pCurrentParameterTypes[i];
            Il2CppClass* m_pClass = Utils::ClassFromType(m_pCurrentParameterType);

            if (!m_pClass || !m_pClass->m_pName || UTF8Utils::Strcmp(m_pClass->m_pName, m_pNames[i]) != 0)
                break;

            if ((i + 1) == (size_t)m_iNamesCount)
                return m_pMethod->m_pMethodPointer;
        }
        #else
        Il2CppParameterInfo* m_pCurrentParameters = m_pMethod->m_pParameters;
        if (!m_pCurrentParameters)
            continue;

        for (int i = 0; m_iNamesCount > i; ++i)
        {
            if (!m_pCurrentParameters->m_pName || UTF8Utils::Strcmp(m_pCurrentParameters->m_pName, m_pNames[i]) != 0)
                break;

            m_pCurrentParameters++; // m_pCurrentParameters += sizeof(Unity::il2cppParameterInfo);
            if ((i + 1) == m_iNamesCount)
                return m_pMethod->m_pMethodPointer;
        }
        #endif
    }
    return nullptr;
}

Il2CppClass* UnityClass::FilterClass(std::vector<Il2CppClass*>* m_pClasses, std::initializer_list<const char*> m_vNames, int m_iFoundCount)
{
    int m_iNamesCount = static_cast<int>(m_vNames.size());
    const char** m_pNames = const_cast<const char**>(m_vNames.begin());

    if (0 >= m_iFoundCount || m_iFoundCount > m_iNamesCount)
        m_iFoundCount = m_iNamesCount;

    Il2CppClass* m_pReturn = nullptr;
    for (size_t c = 0; m_pClasses->size() > c; ++c)
    {
        int m_iFoundCountNow = 0;

        Il2CppClass* m_pClass = m_pClasses->operator[](c);
        if (!m_pClass)
            continue;

        for (int i = 0; m_iNamesCount > i; ++i)
        {
            const char* m_pNameToFind = m_pNames[i];

            bool m_bFoundInClass = false;
            if (m_pNameToFind[0] == '~') // Field
                m_bFoundInClass = Utils::GetFieldOffset(m_pClass, &m_pNameToFind[1]) >= 0;
            else if (m_pNameToFind[0] == '-') // Method
                m_bFoundInClass = Utils::GetMethodPointer(m_pClass, &m_pNameToFind[1]) != nullptr;
            else // Both
            {
                m_bFoundInClass = Utils::GetFieldOffset(m_pClass, m_pNameToFind) >= 0;
                if (!m_bFoundInClass)
                    m_bFoundInClass = Utils::GetMethodPointer(m_pClass, m_pNameToFind) != nullptr;
            }

            if (m_bFoundInClass)
                ++m_iFoundCountNow;
        }

        if (m_iFoundCount == m_iFoundCountNow)
        {
            m_pReturn = m_pClass;
            break;
        }
    }

    return m_pReturn;
}

void* UnityClass::FilterClassToMethodPointer(std::vector<Il2CppClass*>* m_pClasses, const char* m_pMethodName, int m_iArgs)
{
    void* m_pMethodPointer = nullptr;
    for (size_t c = 0; m_pClasses->size() > c; ++c)
    {
        Il2CppClass* m_pClass = m_pClasses->operator[](c);
        if (!m_pClass)
            continue;

        m_pMethodPointer = Utils::GetMethodPointer(m_pClass, m_pMethodName, m_iArgs);
        if (m_pMethodPointer)
            break;
    }
    return m_pMethodPointer;
}

void UnityClass::FetchClasses(std::vector<Il2CppClass*>* m_pVector, const char* m_pModuleName, const char* m_pNamespace)
{
    m_pVector->clear();

    if (!Functions.ImageGetClassCount || !Functions.ImageGetClass)
        return;
    
    size_t m_sAssembliesCount = 0U;
    Il2CppAssembly** m_pAssemblies = Domain::GetAssemblies(&m_sAssembliesCount);
    if (!m_pAssemblies || 0U >= m_sAssembliesCount) return;

    Il2CppImage* m_pImage = nullptr;
    for (size_t i = 0U; m_sAssembliesCount > i; ++i)
    {
        Il2CppAssembly* m_pAssembly = m_pAssemblies[i];
        if (!m_pAssembly || !m_pAssembly->m_pImage || UTF8Utils::Strcmp(m_pAssembly->m_pImage->m_pNameNoExt, m_pModuleName) != 0)
            continue;

        m_pImage = m_pAssembly->m_pImage;
        break;
    }

    if (m_pImage)
    {
        size_t m_sClassesCount = Functions.ImageGetClassCount(m_pImage);
        for (size_t i = 0U; m_sClassesCount > i; ++i)
        {
            Il2CppClass* m_pClass = Functions.ImageGetClass(m_pImage, i);
            if (!m_pClass)
                continue;
            if (m_pNamespace)
            {
                if (m_pNamespace[0] == '\0')
                {
                    if (m_pClass->m_pNamespace && m_pClass->m_pNamespace[0] != '\0')
                        continue;
                }
                else if (!m_pClass->m_pNamespace || UTF8Utils::Strcmp(m_pClass->m_pNamespace, m_pNamespace) != 0)
                    continue;
            }
            m_pVector->emplace_back(m_pClass);
        }
    }
}

//
//  Image.h
//  Asura
//
//  Created by Eux on 1/21/26.
//
#pragma once

#include "Domain.h"
#include "../Data/Il2Cpp.h"
#include "../Utils/StringUtils.h"
#include "../Globals.h"

namespace Image
{
    // `il2cpp_image_get_name()` returns the file name including ".dll"
    // (e.g. "Assembly-CSharp.dll"), while callers commonly look up the short
    // name ("Assembly-CSharp"). Accept both forms.
    FORCEINLINE bool NameMatches(const char* m_pImageName, const char* m_pWanted)
    {
        if (!m_pImageName || !m_pWanted)
            return false;
        if (UTF8Utils::Strcmp(m_pImageName, m_pWanted) == 0)
            return true;

        const size_t uImageLen = strlen(m_pImageName);
        const size_t uWantedLen = strlen(m_pWanted);
        if (uImageLen > 4 && UTF8Utils::Strcmp(m_pImageName + uImageLen - 4, ".dll") == 0)
        {
            if (uImageLen - 4 == uWantedLen && strncmp(m_pImageName, m_pWanted, uWantedLen) == 0)
                return true;
        }
        if (uWantedLen > 4 && UTF8Utils::Strcmp(m_pWanted + uWantedLen - 4, ".dll") == 0)
        {
            if (uWantedLen - 4 == uImageLen && strncmp(m_pWanted, m_pImageName, uImageLen) == 0)
                return true;
        }
        return false;
    }

    FORCEINLINE Il2CppImage* GetByName(const char *image)
    {
        if (!Functions.AssembliesGetImage || !Functions.ImageGetName)
            return nullptr;
        if (!image)
            return nullptr;
        // Retrieve the assemblies in the current domain
        size_t assemblyCount = 0;
        Il2CppAssembly **Assemblies = Domain::GetAssemblies(&assemblyCount);
        if (!Assemblies)
            return nullptr;
        // Iterate over each assembly
        for (size_t i = 0; i < assemblyCount; ++i)
        {
            if (!Assemblies[i])
                continue;
            // Get the image from the current assembly
            void *img = Functions.AssembliesGetImage(Assemblies[i]);
            if (!img)
                continue;
            // Get the image name
            const char* imgName = Functions.ImageGetName(img);
            if (!imgName)
                continue;
            // Compare the image name with the one we are looking for
            if (NameMatches(imgName, image))
            {
                return reinterpret_cast<Il2CppImage*>(img); // Return the image cast to il2cppImage*
            }
        }
        
        // If no match is found, return nullptr
        return nullptr;
    }

    FORCEINLINE size_t GetClassCount(Il2CppImage* image)
    {
        if (!Functions.ImageGetClassCount) return 0;
        return Functions.ImageGetClassCount(image);
    }

    FORCEINLINE Il2CppClass* GetClass(Il2CppImage* image, size_t index)
    {
        if (!Functions.ImageGetClass) return nullptr;
        return Functions.ImageGetClass(image, index);
    }
}

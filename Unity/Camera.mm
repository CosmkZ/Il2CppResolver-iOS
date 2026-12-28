//
//  Camera.mm
//  Asura
//
//  Created by Eux on 1/21/26.
//

#include "Camera.h"
#include "../Runtime/Class.h"
#include "../Runtime/Domain.h"
#include "../Runtime/ResolveCall.h"
#include "../Utils/Logger.hpp"

namespace
{
    bool g_bManagedFallbacksResolved = false;
}

void Camera::TryResolveManagedFallbacks()
{
    if (g_bManagedFallbacksResolved)
        return;

    size_t uAssemblyCount = 0;
    Il2CppAssembly** pAssemblies = Domain::GetAssemblies(&uAssemblyCount);
    if (!pAssemblies || uAssemblyCount == 0)
        return;

    Il2CppClass* pCameraClass = UnityClass::Find(UNITY_CAMERA_CLASS);
    if (!pCameraClass)
        return;

    g_bManagedFallbacksResolved = true;

    if (!CameraFunctions.GetCurrent)
        ResolveFunction(CameraFunctions.GetCurrent, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_current", 0));
    if (!CameraFunctions.GetMain)
        ResolveFunction(CameraFunctions.GetMain, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_main", 0));
    if (!CameraFunctions.GetDepth)
        ResolveFunction(CameraFunctions.GetDepth, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_depth", 0));
    if (!CameraFunctions.SetDepth)
        ResolveFunction(CameraFunctions.SetDepth, UnityClass::Utils::GetMethodPointer(pCameraClass, "set_depth", 1));
    if (!CameraFunctions.GetFieldOfView)
        ResolveFunction(CameraFunctions.GetFieldOfView, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_fieldOfView", 0));
    if (!CameraFunctions.SetFieldOfView)
        ResolveFunction(CameraFunctions.SetFieldOfView, UnityClass::Utils::GetMethodPointer(pCameraClass, "set_fieldOfView", 1));
    if (!CameraFunctions.GetPixelWidth)
        ResolveFunction(CameraFunctions.GetPixelWidth, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_pixelWidth", 0));
    if (!CameraFunctions.GetPixelHeight)
        ResolveFunction(CameraFunctions.GetPixelHeight, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_pixelHeight", 0));

    if (!CameraFunctions.GetPixelRect)
        ResolveFunction(CameraFunctions.GetPixelRectManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_pixelRect", 0));

    if (!CameraFunctions.WorldToViewportPoint)
    {
        ResolveFunction(CameraFunctions.WorldToViewportPointManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "WorldToViewportPoint", 2));
        ResolveFunction(CameraFunctions.WorldToViewportPointManaged1, UnityClass::Utils::GetMethodPointer(pCameraClass, "WorldToViewportPoint", 1));
    }

    if (!CameraFunctions.WorldToScreenPoint)
    {
        ResolveFunction(CameraFunctions.WorldToScreenPointManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "WorldToScreenPoint", 2));
        ResolveFunction(CameraFunctions.WorldToScreenPointManaged1, UnityClass::Utils::GetMethodPointer(pCameraClass, "WorldToScreenPoint", 1));
    }

    if (!CameraFunctions.ScreenToWorldPoint)
    {
        ResolveFunction(CameraFunctions.ScreenToWorldPointManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "ScreenToWorldPoint", 2));
        ResolveFunction(CameraFunctions.ScreenToWorldPointManaged1, UnityClass::Utils::GetMethodPointer(pCameraClass, "ScreenToWorldPoint", 1));
    }

    if (!CameraFunctions.GetProjectionMatrix)
        ResolveFunction(CameraFunctions.GetProjectionMatrixManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_projectionMatrix", 0));
    if (!CameraFunctions.GetWorldToCameraMatrix)
        ResolveFunction(CameraFunctions.GetWorldToCameraMatrixManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_worldToCameraMatrix", 0));
    if (!CameraFunctions.GetCameraToWorldMatrix)
        ResolveFunction(CameraFunctions.GetCameraToWorldMatrixManaged, UnityClass::Utils::GetMethodPointer(pCameraClass, "get_cameraToWorldMatrix", 0));

    if (!CameraFunctions.GetScreenWidth || !CameraFunctions.GetScreenHeight)
    {
        Il2CppClass* pScreenClass = UnityClass::Find(UNITY_SCREEN_CLASS);
        if (pScreenClass)
        {
            if (!CameraFunctions.GetScreenWidth)
                ResolveFunction(CameraFunctions.GetScreenWidth, UnityClass::Utils::GetMethodPointer(pScreenClass, "get_width", 0));
            if (!CameraFunctions.GetScreenHeight)
                ResolveFunction(CameraFunctions.GetScreenHeight, UnityClass::Utils::GetMethodPointer(pScreenClass, "get_height", 0));
        }
    }
}

void Camera::Initialize()
{
    LOG_INFO("Initializing Camera...");
    g_bManagedFallbacksResolved = false;

    ResolveFunction(CameraFunctions.GetCurrent, ResolveCall(UNITY_CAMERA_GETCURRENT));
    ResolveFunction(CameraFunctions.GetMain, ResolveCall(UNITY_CAMERA_GETMAIN));
    ResolveFunction(CameraFunctions.GetDepth, ResolveCall(UNITY_CAMERA_GETDEPTH));
    ResolveFunction(CameraFunctions.SetDepth, ResolveCall(UNITY_CAMERA_SETDEPTH));
    ResolveFunction(CameraFunctions.GetFieldOfView, ResolveCall(UNITY_CAMERA_GETFIELDOFVIEW));
    ResolveFunction(CameraFunctions.SetFieldOfView, ResolveCall(UNITY_CAMERA_SETFIELDOFVIEW));
    ResolveFunction(CameraFunctions.GetPixelWidth, ResolveCall(UNITY_CAMERA_GETPIXELWIDTH));
    ResolveFunction(CameraFunctions.GetPixelHeight, ResolveCall(UNITY_CAMERA_GETPIXELHEIGHT));
    ResolveFunction(CameraFunctions.GetPixelRect, ResolveCall(UNITY_CAMERA_GETPIXELRECT));

    ResolveFunction(CameraFunctions.WorldToViewportPoint, ResolveCall(UNITY_CAMERA_WORLDTOVIEWPORT));
    ResolveFunction(CameraFunctions.WorldToScreenPoint, ResolveCall(UNITY_CAMERA_WORLDTOSCREEN));
    ResolveFunction(CameraFunctions.ScreenToWorldPoint, ResolveCall(UNITY_CAMERA_SCREENTOWORLDPOINT));

    ResolveFunction(CameraFunctions.GetProjectionMatrix, ResolveCall(UNITY_CAMERA_GETPROJECTIONMATRIX));
    ResolveFunction(CameraFunctions.GetWorldToCameraMatrix, ResolveCall(UNITY_CAMERA_WORLDTOCAMERAMATRIX));
    ResolveFunction(CameraFunctions.GetCameraToWorldMatrix, ResolveCall(UNITY_CAMERA_CAMERATOWORLDMATRIX));

    ResolveFunction(CameraFunctions.GetScreenWidth, ResolveCall(UNITY_SCREEN_GETWIDTH));
    ResolveFunction(CameraFunctions.GetScreenHeight, ResolveCall(UNITY_SCREEN_GETHEIGHT));

    TryResolveManagedFallbacks();
}
